import AppKit
import Foundation

/// Banco de pruebas de «Grabar mis operaciones» (no va en la app): graba de verdad la ventana de TradingView unos
/// segundos con el mismo código, une el vídeo, saca los fotogramas y lo sube a un Kemet y un Journal de pruebas.
/// RECORDER_BASE=http://localhost:3296 RECORDER_KEY_FILE=… RECORDER_OUT=… RECORDER_SECONDS=25 ./recorder-harness
@main
struct RecorderHarness {
    static func env(_ k: String) -> String? { ProcessInfo.processInfo.environment[k] }
    static func main() async {
        _ = NSApplication.shared   // la sesión de CoreGraphics que ScreenCaptureKit necesita fuera de una app
        guard let base = env("RECORDER_BASE").flatMap(URL.init(string:)), let keyFile = env("RECORDER_KEY_FILE"), let outPath = env("RECORDER_OUT"),
              let host = base.host, ["localhost", "127.0.0.1"].contains(host) else { print("Solo contra un Kemet local."); exit(2) }
        let key = (try? String(contentsOfFile: keyFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let out = URL(fileURLWithPath: outPath)
        let seconds = Double(env("RECORDER_SECONDS") ?? "25") ?? 25
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let positions = await MainActor.run { TradingViewPositions.read() }
        print("Posiciones en TradingView:", positions.map { "\($0)" } ?? "tabla no visible (gestor de cuentas cerrado)")
        print("Grabación de pantalla permitida:", CGPreflightScreenCaptureAccess())
        let seg = Segmenter(folder: out.appendingPathComponent("segments"))
        do { try await seg.start() } catch { print("No se pudo grabar:", error.localizedDescription); exit(1) }
        let start = Date()
        while Date().timeIntervalSince(start) < seconds {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            seg.prune(now: Date(), preroll: 30, holdFrom: start)
        }
        let open = start.addingTimeInterval(8), close = Date().addingTimeInterval(-6)
        let segments = await seg.cut(from: start.addingTimeInterval(-40), to: Date())
        seg.stop()
        print("Trozos:", segments.count, segments.map { URL(fileURLWithPath: $0.file).lastPathComponent })
        do {
            let video = out.appendingPathComponent("harness.mp4")
            let (map, rs, re) = try await Exporter.join(segments, to: video)
            let size = (try? FileManager.default.attributesOfItem(atPath: video.path)[.size] as? Int) ?? 0
            print(String(format: "Vídeo: %.1f s, %.2f MB", re.timeIntervalSince(rs), Double(size) / 1_048_576))
            let trade = Recorder.Trade(clientId: "harness-" + String(UUID().uuidString.prefix(12)).lowercased(), symbol: "MNQZ2026", side: .long, quantity: 1, maxQuantity: 1,
                                       entryPrice: 21000, exitPrice: 21004.5, pnl: 9, openedAt: open, closedAt: close)
            let moments = Recorder.keyframes(recordStart: rs, open: open, close: close, recordEnd: re, prices: [], side: .long, entry: 21000)
            let jpegs = try await Exporter.frames(of: video, at: moments.map { map.time(for: $0.at) })
            print("Fotogramas:", zip(moments, jpegs).map { "\($0.label) \($1.count / 1024) KB" })
            let item = out.appendingPathComponent("queue").appendingPathComponent(trade.clientId)
            try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
            try JSONEncoder().encode(Recorder.meta(trade, recordStart: rs, frames: moments)).write(to: item.appendingPathComponent("meta.json"))
            for (i, j) in jpegs.enumerated() { try j.write(to: item.appendingPathComponent("frame-\(i + 1).jpg")) }
            try Data(video.path.utf8).write(to: item.appendingPathComponent("video-path"))
            let ticket = try await Uploader.ticket(base: base, key: key)
            let symbol = try await Uploader.send(item: item, ticket: ticket)
            print("Subida al Journal:", symbol, "OK")
        } catch let e as Uploader.Failure {
            print("Subida:", e.message); exit(1)
        } catch {
            print("Error:", error.localizedDescription, (error as NSError).domain, (error as NSError).code, (error as NSError).userInfo); exit(1)
        }
    }
}
