import AppKit
import ApplicationServices
import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Grabar las operaciones (0.27): las piezas sin la app (leer Posiciones, grabar en trozos, unir, sacar fotogramas y
/// subir), para que TradeRecorder las orqueste y el banco de pruebas las use igual.
enum RecorderError: LocalizedError {
    case nothingRecorded, noWindow, export(String)
    var errorDescription: String? {
        switch self {
        case .nothingRecorded: return T.s("nothing was recorded", "no se había grabado nada")
        case .noWindow: return T.s("TradingView's window isn't on screen", "la ventana de TradingView no está en pantalla")
        case .export(let s): return s
        }
    }
}

// MARK: - leer Posiciones

@MainActor
enum TradingViewPositions {
    private static func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
    private static func str(_ e: AXUIElement, _ a: String) -> String { (attr(e, a) as? String) ?? ((attr(e, a) as? [String])?.joined(separator: " ") ?? "") }

    /// El panel inferior (#bottom-area) de la ventana principal de TradingView.
    private static func bottomArea() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Trading.tradingView[0]).first, AXIsProcessTrusted() else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let w = attr(ax, kAXMainWindowAttribute) ?? attr(ax, kAXFocusedWindowAttribute) else { return nil }
        var seen = 0
        func find(_ e: AXUIElement, _ d: Int) -> AXUIElement? {
            guard d < 30, seen < 4000 else { return nil }; seen += 1
            if str(e, "AXDOMIdentifier") == "bottom-area" { return e }
            let classes = str(e, "AXDOMClassList")
            if classes.contains("chart-container") || classes.contains("layout__area--left") || classes.contains("layout__area--right") { return nil }
            for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { if let f = find(k, d + 1) { return f } }
            return nil
        }
        return find(w as! AXUIElement, 0)
    }

    private static func node(_ e: AXUIElement, _ d: Int, budget: inout Int) -> Recorder.Node {
        budget -= 1
        var n = Recorder.Node(role: str(e, kAXRoleAttribute), classes: str(e, "AXDOMClassList"))
        let v = str(e, kAXValueAttribute), t = str(e, kAXTitleAttribute)
        n.text = !v.isEmpty ? v : t
        if n.role == "AXButton" || n.role == "AXImage" { n.text = "" }   // los botones de cerrar/invertir no son celdas
        guard d < 24, budget > 0 else { return n }
        for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            guard budget > 0 else { break }
            n.children.append(node(k, d + 1, budget: &budget))
        }
        return n
    }

    /// Si la ventana del gráfico está a la vista en alguna pantalla. En otro Space que no se ve, macOS no la vuelve a
    /// dibujar y lo grabado se queda congelado en lo último que se vio.
    static func chartVisible() -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Trading.tradingView[0]).first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            (w[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && (w[kCGWindowLayer as String] as? Int) == 0 &&
            ((w[kCGWindowBounds as String] as? [String: Double]).map { ($0["Width"] ?? 0) > 400 && ($0["Height"] ?? 0) > 300 } ?? false)
        }
    }

    /// Las posiciones abiertas, [] si la tabla se ve vacía, nil si no se ve.
    static func read() -> [Recorder.Position]? {
        guard let area = bottomArea() else { return nil }
        var budget = 3000
        return Recorder.positions(in: node(area, 0, budget: &budget))
    }

    static func dump() -> String? {
        guard let area = bottomArea() else { return nil }
        var budget = 3000
        let root = node(area, 0, budget: &budget)
        var lines: [String] = []
        func walk(_ n: Recorder.Node, _ d: Int) {
            lines.append(String(repeating: "  ", count: d) + "\(n.role) [\(n.classes.prefix(80))] \(n.text.prefix(80))")
            for c in n.children { walk(c, d + 1) }
        }
        walk(root, 0)
        return lines.joined(separator: "\n") + "\n\nposiciones: \(String(describing: Recorder.positions(in: root)))\n"
    }
}

// MARK: - grabar (ScreenCaptureKit → trozos HEVC de 10 s)

final class Segmenter: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let folder: URL
    private let queue = DispatchQueue(label: "agentbar.recorder.capture")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var current: (file: URL, start: Date, firstPTS: CMTime)?
    private var lastPTS: CMTime = .invalid
    /// El último fotograma completo. ScreenCaptureKit solo manda uno cuando algo cambia; el reloj lo repite a 5 fps para
    /// que el vídeo dure lo que duró la operación aunque el gráfico esté quieto.
    private var latest: CVPixelBuffer?
    private var clock: DispatchSourceTimer?
    private var done: [Recorder.Segment] = []
    private var size = CGSize(width: 1920, height: 1080)
    private var counter = 0
    private(set) var failed = false
    static let segmentLength: TimeInterval = 10

    init(folder: URL) { self.folder = folder }

    func start() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // También la ventana a pantalla completa en otro Space: ScreenCaptureKit graba la ventana, no la pantalla.
        // La del gráfico es la grande cuyo título lleva «símbolo / diseño»; si hay varias, la que está a la vista.
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let windows = content.windows.filter { $0.owningApplication?.bundleIdentifier == Trading.tradingView[0] && $0.windowLayer == 0 && $0.frame.width > 400 && $0.frame.height > 300 }
        func rank(_ w: SCWindow) -> (Int, Int, CGFloat) { (w.isOnScreen ? 1 : 0, (w.title ?? "").contains(" / ") ? 1 : 0, w.frame.width * w.frame.height) }
        guard let win = windows.max(by: { rank($0) < rank($1) }) else { failed = true; throw RecorderError.noWindow }
        // en píxeles de Retina, hasta 1920 de ancho: el texto del gráfico se lee y el vídeo pesa poco
        let w = Int(min(1920, win.frame.width * 2)) / 2 * 2
        let h = Int((CGFloat(w) * win.frame.height / win.frame.width).rounded()) / 2 * 2
        size = CGSize(width: w, height: h)
        let config = SCStreamConfiguration()
        config.width = w; config.height = h
        config.minimumFrameInterval = CMTime(value: 1, timescale: 5)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = true
        config.queueDepth = 6
        let filter = SCContentFilter(desktopIndependentWindow: win)
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.2, repeating: 0.2)
        t.setEventHandler { [weak self] in self?.frame() }
        t.resume()
        clock = t
    }

    func stop() {
        clock?.cancel(); clock = nil
        let s = stream; stream = nil
        Task { try? await s?.stopCapture() }
        queue.async { self.rotate(at: nil) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        failed = true
        queue.async { self.rotate(at: nil) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        latest = pixels
    }

    /// Cada 0,2 s: el último fotograma, con la hora del reloj del sistema (la misma que usa ScreenCaptureKit).
    private func frame() {
        guard let pixels = latest else { return }
        let pts = CMClockGetTime(CMClockGetHostTimeClock())
        if let c = current, CMTimeGetSeconds(CMTimeSubtract(pts, c.firstPTS)) >= Self.segmentLength { rotate(at: nil) }
        if writer == nil { open(at: pts) }
        if let input, let adaptor, input.isReadyForMoreMediaData, adaptor.append(pixels, withPresentationTime: pts) { lastPTS = pts }
    }

    private func open(at pts: CMTime) {
        counter += 1
        let file = folder.appendingPathComponent("seg-\(Int(Date().timeIntervalSince1970))-\(counter).mp4")
        guard let w = try? AVAssetWriter(outputURL: file, fileType: .mp4) else { return }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,   // H.264 y no HEVC: lo reproduce cualquier navegador, también en Windows
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 700_000,
                AVVideoExpectedSourceFrameRateKey: 5,
                AVVideoMaxKeyFrameIntervalKey: 20,
            ],
        ]
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        i.expectsMediaDataInRealTime = true
        guard w.canAdd(i) else { return }
        w.add(i)
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil)
        guard w.startWriting() else { return }
        w.startSession(atSourceTime: pts)
        writer = w; input = i; adaptor = a
        current = (file, Date(), pts)
    }

    /// Cierra el trozo en curso (lo apunta como terminado) para que el siguiente fotograma abra otro.
    private func rotate(at _: Date?) {
        guard let w = writer, let i = input, let c = current else { return }
        writer = nil; input = nil; adaptor = nil; current = nil
        i.markAsFinished()
        // el último fotograma dura lo que el reloj (0,2 s): así un trozo de un solo fotograma tampoco dura cero
        if lastPTS.isValid { w.endSession(atSourceTime: CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 5))) }
        lastPTS = .invalid
        let end = Date()
        w.finishWriting { [weak self] in
            guard let self, w.status == .completed else { try? FileManager.default.removeItem(at: c.file); return }
            self.queue.async { self.done.append(Recorder.Segment(file: c.file.path, start: c.start, end: end)) }
        }
    }

    /// Sin operación, solo los últimos `preroll` segundos; con una abierta, todo desde antes de entrar.
    func prune(now: Date, preroll: TimeInterval, holdFrom: Date?) {
        queue.async {
            let (keep, drop) = Recorder.keep(self.done, now: now, preroll: preroll, holdFrom: holdFrom)
            for s in drop { try? FileManager.default.removeItem(atPath: s.file) }
            self.done = keep
        }
    }

    /// Los trozos que tocan el intervalo, tras cerrar el que está abierto (espera a que termine de escribirse).
    func cut(from: Date, to: Date) async -> [Recorder.Segment] {
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in queue.async { self.rotate(at: nil); k.resume() } }
        try? await Task.sleep(nanoseconds: 1_500_000_000)   // finishWriting es asíncrono
        return await withCheckedContinuation { k in
            queue.async {
                let picked = self.done.filter { $0.end >= from && $0.start <= to }.sorted { $0.start < $1.start }
                self.done.removeAll { s in picked.contains(s) }
                k.resume(returning: picked)
            }
        }
    }
}

// MARK: - unir y sacar fotogramas

enum Exporter {
    /// De la hora real al tiempo del vídeo unido.
    struct TimeMap {
        var pieces: [(wall: Date, at: Double, length: Double)] = []
        func time(for d: Date) -> Double {
            guard let first = pieces.first else { return 0 }
            for p in pieces where d >= p.wall && d <= p.wall.addingTimeInterval(p.length) { return p.at + d.timeIntervalSince(p.wall) }
            if d < first.wall { return 0 }
            let last = pieces.last!
            return min(last.at + last.length - 0.2, max(0, (pieces.last { $0.wall <= d }).map { $0.at + $0.length - 0.2 } ?? 0))
        }
    }

    static func join(_ segments: [Recorder.Segment], to out: URL) async throws -> (TimeMap, Date, Date) {
        let comp = AVMutableComposition()
        guard let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw RecorderError.export("composition") }
        var cursor = CMTime.zero
        var map = TimeMap()
        for s in segments {
            let asset = AVURLAsset(url: URL(fileURLWithPath: s.file))
            guard let src = try? await asset.loadTracks(withMediaType: .video).first,
                  let range = try? await src.load(.timeRange), CMTimeGetSeconds(range.duration) >= 0.1 else { continue }
            try track.insertTimeRange(range, of: src, at: cursor)
            map.pieces.append((s.start, CMTimeGetSeconds(cursor), CMTimeGetSeconds(range.duration)))
            cursor = CMTimeAdd(cursor, range.duration)
        }
        guard !map.pieces.isEmpty else { throw RecorderError.nothingRecorded }
        try? FileManager.default.removeItem(at: out)
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { throw RecorderError.export("export") }
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        await export.export()
        guard export.status == .completed else { throw RecorderError.export(export.error?.localizedDescription ?? "export") }
        let start = segments.first!.start
        let last = map.pieces.last!
        return (map, start, last.wall.addingTimeInterval(last.length))
    }

    static func frames(of video: URL, at seconds: [Double]) async throws -> [Data] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1600, height: 1000)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.4, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.4, preferredTimescale: 600)
        var out: [Data] = []
        for s in seconds {
            let (cg, _) = try await gen.image(at: CMTime(seconds: max(0, s), preferredTimescale: 600))
            guard let jpeg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { continue }
            out.append(jpeg)
        }
        return out
    }
}

// MARK: - subir al Journal

enum Uploader {
    struct Failure: Error { let message: String; let stop: Bool }

    static func ticket(base: URL, key: String) async throws -> Recorder.Ticket {
        var req = URLRequest(url: base.appendingPathComponent("api/agentbar/journal/ticket"), timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401: throw Failure(message: T.s("Kemet no longer accepts this key: connect again from the app.", "Kemet ya no acepta esta clave: vuelve a conectar desde la app."), stop: true)
        case 403: throw Failure(message: T.s("This Kemet account has no Journal.", "Esta cuenta de Kemet no tiene Journal."), stop: true)
        case 503: throw Failure(message: T.s("Kemet's Journal isn't available right now; it will retry.", "El Journal de Kemet no está disponible ahora; se reintentará."), stop: true)
        case let c: throw Failure(message: T.s("Kemet didn't answer (\(c)); it will retry.", "Kemet no ha respondido (\(c)); se reintentará."), stop: true)
        }
        guard let t = try? JSONDecoder().decode(Recorder.Ticket.self, from: data) else { throw Failure(message: "ticket", stop: true) }
        return t
    }

    /// Sube una operación de la cola: datos y fotogramas, y después el vídeo. Devuelve el símbolo.
    static func send(item: URL, ticket: Recorder.Ticket) async throws -> String {
        let fm = FileManager.default
        let meta = try Data(contentsOf: item.appendingPathComponent("meta.json"))
        let symbol = ((try? JSONSerialization.jsonObject(with: meta)) as? [String: Any])?["symbol"] as? String ?? "?"
        let frames = ((try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("frame-") }
            .sorted { Int($0.deletingPathExtension().lastPathComponent.dropFirst(6)) ?? 0 < Int($1.deletingPathExtension().lastPathComponent.dropFirst(6)) ?? 0 }
            .compactMap { try? Data(contentsOf: $0) }
        guard let journal = URL(string: ticket.journalUrl) else { throw Failure(message: "journal url", stop: true) }
        let boundary = "AgentBar-" + UUID().uuidString
        var req = URLRequest(url: journal.appendingPathComponent("api/agentbar/recordings"), timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("Bearer " + ticket.token, forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, resp) = try await URLSession.shared.upload(for: req, from: Recorder.multipart(meta: meta, frames: frames, boundary: boundary))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 || code == 201,
              let id = (((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["recording"] as? [String: Any])?["id"] as? String else {
            let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
            // 400: los datos no valen y no van a valer: se aparta para no reintentarla siempre
            if code == 400 { try? fm.moveItem(at: item, to: item.deletingLastPathComponent().appendingPathComponent("rejected-" + item.lastPathComponent)) }
            throw Failure(message: T.s("The Journal refused the recording", "El Journal ha rechazado la grabación") + (msg.map { ": \($0)" } ?? " (\(code))."), stop: code != 400)
        }
        // el vídeo: puede faltar (se borró del Mac); entonces van solo los fotogramas
        if let path = try? String(contentsOf: item.appendingPathComponent("video-path"), encoding: .utf8), fm.fileExists(atPath: path) {
            var put = URLRequest(url: journal.appendingPathComponent("api/agentbar/recordings/\(id)/video"), timeoutInterval: 600)
            put.httpMethod = "PUT"
            put.setValue("Bearer " + ticket.token, forHTTPHeaderField: "Authorization")
            put.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
            let (_, vr) = try await URLSession.shared.upload(for: put, fromFile: URL(fileURLWithPath: path))
            let vc = (vr as? HTTPURLResponse)?.statusCode ?? 0
            guard vc == 200 else { throw Failure(message: T.s("The video didn't upload (\(vc)); it will retry.", "El vídeo no se ha subido (\(vc)); se reintentará."), stop: true) }
        }
        return symbol
    }
}
