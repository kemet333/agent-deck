import AppKit
import ApplicationServices
import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Grabar las operaciones en vivo (0.27). Con «Grabar mis operaciones» activado:
/// - cada segundo lee la pestaña Posiciones del gestor de cuentas de TradingView (Accesibilidad, solo lectura);
/// - mientras TradingView está en pantalla graba su ventana con ScreenCaptureKit (5 fps, HEVC) en trozos de 10 s y sin
///   operación solo guarda los últimos 30 s (el búfer circular);
/// - al cerrarse la operación sigue 15 s, une los trozos en un vídeo en ~/Movies/Agent Bar/Operaciones, saca los
///   fotogramas clave y lo sube al Journal de Kemet con un ticket que Kemet da a cambio de la clave kab_ del copiloto.
/// Lo que no se puede subir se queda en una cola en el Mac y se reintenta.
@MainActor
final class TradeRecorder: ObservableObject {
    static let shared = TradeRecorder()

    @Published private(set) var status: String = ""
    @Published private(set) var recording: Recorder.Trade?
    @Published private(set) var problem: String?
    @Published private(set) var lastDone: String?
    @Published private(set) var panelVisible = false
    weak var store: DeskStore?

    static var enabled: Bool { UserDefaults.standard.bool(forKey: "recordTrades") }
    static let preroll: TimeInterval = 30
    static let postroll: TimeInterval = 15
    static var screenAllowed: Bool { CGPreflightScreenCaptureAccess() }

    private var tracker = Recorder.Tracker()
    private var prices: [String: [(Date, Double)]] = [:]
    private var tick: Timer?
    private var retry: Timer?
    private var segmenter: Segmenter?
    private var holdUntil: Date?          // una orden de Agent Bar recién enviada: se guarda el búfer aunque aún no se vea la posición
    private var holds: [String: Date] = [:] // operaciones abiertas o cerrándose: sus trozos no se borran hasta cortarlos
    private var finishing = 0
    private var uploading = false

    static var moviesFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Agent Bar", isDirectory: true).appendingPathComponent("Operaciones", isDirectory: true)
    }
    static var queueFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Agent Deck", isDirectory: true).appendingPathComponent("trade-uploads", isDirectory: true)
    }
    static var segmentsFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("agentbar-segments", isDirectory: true)
    }

    // MARK: encender y apagar
    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "recordTrades")
        if on, !Self.screenAllowed { CGRequestScreenCaptureAccess() }
        start()
    }
    func start() {
        guard Self.enabled else { stop(); status = ""; return }
        if tick == nil { tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.step() } } }
        if retry == nil {
            retry = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in await self?.uploadQueue() } }
            Task { await uploadQueue() }
        }
    }
    func stop() {
        tick?.invalidate(); tick = nil
        retry?.invalidate(); retry = nil
        if recording == nil { segmenter?.stop(); segmenter = nil }
    }

    /// Una entrada que sale de Agent Bar (ticket o atajo): guarda el búfer ya, sin esperar a que el panel la enseñe.
    func entrySent() {
        guard Self.enabled else { return }
        holdUntil = Date().addingTimeInterval(90)
        step()
    }

    // MARK: cada segundo
    private func step() {
        let now = Date()
        let read = TradingViewPositions.read()
        panelVisible = read != nil
        let tab = CopilotLive.shared.tab ?? TradingViewTab.read()?.tab
        if let t = tab, tracker.open[Recorder.Tracker.key(t.symbol)] != nil { prices[Recorder.Tracker.key(t.symbol), default: []].append((now, t.price)) }
        for e in tracker.observe(read, at: now, price: tab.map { ($0.symbol, $0.price) }) {
            switch e {
            case .opened(let t): recording = t; holds[t.clientId] = t.openedAt; prices[Recorder.Tracker.key(t.symbol)] = tab.map { [(now, $0.price)] } ?? []
            case .changed(let t): recording = t
            case .closed(let t): close(t)
            }
        }
        ensureCapture()
        var hold = holds.values.min()
        if let until = holdUntil, until > now { hold = min(hold ?? now, until.addingTimeInterval(-90)) }
        segmenter?.prune(now: now, preroll: Self.preroll, holdFrom: hold)
        status = statusLine()
    }

    private func statusLine() -> String {
        if !Self.screenAllowed { return T.s("Needs Screen Recording permission", "Falta el permiso de Grabación de pantalla") }
        if let t = recording { return T.s("Recording \(t.symbol) \(t.side.rawValue)…", "Grabando \(t.symbol) \(t.side == .long ? "largo" : "corto")…") }
        if finishing > 0 { return T.s("Saving the recording…", "Guardando la grabación…") }
        if uploading { return T.s("Sending to the Journal…", "Enviando al Journal…") }
        if NSRunningApplication.runningApplications(withBundleIdentifier: Trading.tradingView[0]).isEmpty { return T.s("Waiting for TradingView", "Esperando a TradingView") }
        if !panelVisible { return T.s("Open TradingView's account manager (Positions) so Agent Bar sees your trades", "Abre el gestor de cuentas de TradingView (Posiciones) para que Agent Bar vea tus operaciones") }
        return T.s("Watching your positions", "Vigilando tus posiciones")
    }

    private func ensureCapture() {
        guard Self.screenAllowed, !NSRunningApplication.runningApplications(withBundleIdentifier: Trading.tradingView[0]).isEmpty else {
            if recording == nil, finishing == 0 { segmenter?.stop(); segmenter = nil }
            return
        }
        if segmenter == nil {
            let s = Segmenter(folder: Self.segmentsFolder)
            segmenter = s
            Task { [weak self] in
                do { try await s.start() }
                catch { await MainActor.run { self?.problem = T.s("Couldn't record TradingView: \(error.localizedDescription)", "No se ha podido grabar TradingView: \(error.localizedDescription)"); self?.segmenter = nil } }
            }
        } else if segmenter?.failed == true {
            segmenter = nil      // se reintenta en el siguiente segundo (ventana cerrada, pantalla bloqueada…)
        }
    }

    // MARK: al cerrar
    private func close(_ trade: Recorder.Trade) {
        recording = tracker.open.values.first
        guard let seg = segmenter else { problem = T.s("The trade closed but nothing was recorded.", "La operación se ha cerrado pero no se había grabado nada."); return }
        finishing += 1
        let tradePrices = prices.removeValue(forKey: Recorder.Tracker.key(trade.symbol)) ?? []
        store?.flashNote(T.s("Trade closed: saving the recording…", "Operación cerrada: guardando la grabación…"), for: 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.postroll) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.finishing -= 1; self.holds[trade.clientId] = nil }
                do {
                    let segments = await seg.cut(from: trade.openedAt.addingTimeInterval(-Self.preroll - 10), to: (trade.closedAt ?? Date()).addingTimeInterval(Self.postroll))
                    try await self.package(trade, segments: segments, prices: tradePrices)
                    await self.uploadQueue()
                } catch {
                    self.problem = T.s("Couldn't save the recording: \(error.localizedDescription)", "No se ha podido guardar la grabación: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Une los trozos, saca los fotogramas y deja todo en la cola de subida.
    private func package(_ trade: Recorder.Trade, segments: [Recorder.Segment], prices: [(Date, Double)]) async throws {
        guard !segments.isEmpty else { throw RecorderError.nothingRecorded }
        try FileManager.default.createDirectory(at: Self.moviesFolder, withIntermediateDirectories: true)
        let video = Self.moviesFolder.appendingPathComponent(Recorder.fileName(trade) + ".mp4")
        let (map, start, end) = try await Exporter.join(segments, to: video)
        let moments = Recorder.keyframes(recordStart: start, open: trade.openedAt, close: trade.closedAt ?? end, recordEnd: end, prices: prices, side: trade.side, entry: trade.entryPrice)
        let jpegs = try await Exporter.frames(of: video, at: moments.map { map.time(for: $0.at) })
        let meta = Recorder.meta(trade, recordStart: start, frames: moments)
        let item = Self.queueFolder.appendingPathComponent(trade.clientId, isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try JSONEncoder().encode(meta).write(to: item.appendingPathComponent("meta.json"))
        for (i, j) in jpegs.enumerated() { try j.write(to: item.appendingPathComponent("frame-\(i + 1).jpg")) }
        try Data(video.path.utf8).write(to: item.appendingPathComponent("video-path"))
        for s in segments { try? FileManager.default.removeItem(atPath: s.file) }
        lastDone = T.s("\(trade.symbol) saved in Movies → Agent Bar", "\(trade.symbol) guardada en Películas → Agent Bar")
    }

    // MARK: la subida
    func uploadQueue() async {
        guard !uploading, let key = CopilotLive.readKey() else {
            if CopilotLive.readKey() == nil, Self.pendingCount > 0 { problem = T.s("Connect Agent Bar to Kemet to send your recordings to the Journal.", "Conecta Agent Bar con Kemet para enviar tus grabaciones al Journal.") }
            return
        }
        let items = ((try? FileManager.default.contentsOfDirectory(at: Self.queueFolder, includingPropertiesForKeys: nil)) ?? []).filter { $0.hasDirectoryPath }
        guard !items.isEmpty else { return }
        uploading = true; defer { uploading = false; status = statusLine() }
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            do {
                let ticket = try await Uploader.ticket(base: CopilotLive.base, key: key)
                let symbol = try await Uploader.send(item: item, ticket: ticket)
                try? FileManager.default.removeItem(at: item)
                problem = nil
                lastDone = T.s("\(symbol) is in your Journal; the review is on its way", "\(symbol) ya está en tu Journal; el análisis va de camino")
                store?.flashNote(lastDone!, for: 5)
            } catch let e as Uploader.Failure {
                problem = e.message
                if e.stop { return }
            } catch {
                problem = T.s("Couldn't reach the Journal; it will retry.", "No se ha podido llegar al Journal; se reintentará.")
                return
            }
        }
    }
    static var pendingCount: Int {
        ((try? FileManager.default.contentsOfDirectory(at: queueFolder, includingPropertiesForKeys: nil)) ?? []).filter { $0.hasDirectoryPath }.count
    }

    // MARK: pruebas
    /// agentdeck://recorder/test (solo contra un Kemet que no es producción): una operación de prueba de 20 s grabando
    /// TradingView de verdad, para ver el circuito entero sin operar.
    func test() {
        guard CopilotLive.base.host != "www.kemet-capital.com", CopilotLive.base.host != "kemet-capital.com" else {
            store?.flashNote(T.s("The test only runs against a test Kemet", "La prueba solo va contra un Kemet de pruebas"), for: 4); return
        }
        UserDefaults.standard.set(true, forKey: "recordTrades")
        start()
        let tab = CopilotLive.shared.tab ?? TradingViewTab.read()?.tab
        let symbol = tab?.symbol ?? "MNQZ2026", price = tab?.price ?? 21000
        var fake = Recorder.Tracker()
        let id = "test-" + String(UUID().uuidString.prefix(12)).lowercased()
        _ = fake.observe([Recorder.Position(symbol: symbol, side: .long, quantity: 1, avgPrice: price, pnl: 0)], at: Date(), newId: { id })
        recording = fake.open.values.first
        store?.flashNote(T.s("Test trade: recording 20 s…", "Operación de prueba: grabando 20 s…"), for: 3)
        let opened = Date()
        holds[id] = opened
        prices[Recorder.Tracker.key(symbol)] = []
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            Task { @MainActor in
                guard let self else { t.invalidate(); return }
                let p = (CopilotLive.shared.tab ?? TradingViewTab.read()?.tab)?.price ?? price
                self.prices[Recorder.Tracker.key(symbol), default: []].append((Date(), p))
                if Date().timeIntervalSince(opened) >= 20 {
                    t.invalidate()
                    var trade = fake.open.values.first!
                    trade.closedAt = Date(); trade.exitPrice = p
                    trade.pnl = (p - price) * (Trading.instrument(ticketSymbol: symbol)?.pointValue ?? 1)
                    self.recording = nil
                    self.close(trade)
                }
            }
        }
    }

    /// agentdeck://recorder/dump: el árbol de Accesibilidad del panel inferior de TradingView a un archivo, para ajustar
    /// la lectura de Posiciones a lo que enseña cada versión. Solo texto de la tabla; nada sale del Mac.
    func dump() -> URL? {
        let out = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Agent Deck/tradingview-positions.txt")
        guard let text = TradingViewPositions.dump() else { return nil }
        try? Data(text.utf8).write(to: out)
        return out
    }
}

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
    private var current: (file: URL, start: Date, firstPTS: CMTime)?
    private var done: [Recorder.Segment] = []
    private var size = CGSize(width: 1920, height: 1080)
    private var counter = 0
    private(set) var failed = false
    static let segmentLength: TimeInterval = 10

    init(folder: URL) { self.folder = folder }

    func start() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let windows = content.windows.filter { $0.owningApplication?.bundleIdentifier == Trading.tradingView[0] && $0.frame.width > 400 && $0.frame.height > 300 && $0.isOnScreen }
        guard let win = windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { failed = true; throw RecorderError.noWindow }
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
    }

    func stop() {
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
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let pts = sample.presentationTimeStamp
        if let c = current, CMTimeGetSeconds(CMTimeSubtract(pts, c.firstPTS)) >= Self.segmentLength { rotate(at: nil) }
        if writer == nil { open(at: pts) }
        if let input, input.isReadyForMoreMediaData { input.append(sample) }
    }

    private func open(at pts: CMTime) {
        counter += 1
        let file = folder.appendingPathComponent("seg-\(Int(Date().timeIntervalSince1970))-\(counter).mp4")
        guard let w = try? AVAssetWriter(outputURL: file, fileType: .mp4) else { return }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 900_000,
                AVVideoExpectedSourceFrameRateKey: 5,
                AVVideoMaxKeyFrameIntervalKey: 10,
            ],
        ]
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        i.expectsMediaDataInRealTime = true
        guard w.canAdd(i) else { return }
        w.add(i)
        guard w.startWriting() else { return }
        w.startSession(atSourceTime: pts)
        writer = w; input = i
        current = (file, Date(), pts)
    }

    /// Cierra el trozo en curso (lo apunta como terminado) para que el siguiente fotograma abra otro.
    private func rotate(at _: Date?) {
        guard let w = writer, let i = input, let c = current else { return }
        writer = nil; input = nil; current = nil
        i.markAsFinished()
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
            guard let src = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let range = try await src.load(.timeRange)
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
