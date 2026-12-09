import AppKit
import ApplicationServices
import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Grabar las operaciones en vivo (0.27). Con «Grabar mis operaciones» activado:
/// - cada segundo lee la pestaña Posiciones del gestor de cuentas de TradingView (Accesibilidad, solo lectura);
/// - mientras TradingView está en pantalla graba su ventana con ScreenCaptureKit (5 fps, H.264) en trozos de 10 s y sin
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
        if !TradingViewPositions.chartVisible() { return T.s("TradingView isn't on screen: what's recorded would freeze", "TradingView no está a la vista: lo grabado se quedaría congelado") }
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
