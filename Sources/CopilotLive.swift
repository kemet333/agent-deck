import AppKit
import ApplicationServices
import SwiftUI

/// Copiloto de Kemet en vivo (0.26): pide el feed a Kemet cada minuto con la clave del miembro, lee cada segundo el
/// símbolo y el precio de la pestaña activa de TradingView (Accesibilidad, solo lectura) y pone el riel de gamma
/// encima de su ventana, solo mientras TradingView está delante. Los avisos van a la barra como tarjetas.
@MainActor
final class CopilotLive: ObservableObject {
    static let shared = CopilotLive()

    @Published private(set) var feed: Copilot.Feed?
    @Published private(set) var tab: Copilot.Tab?
    @Published private(set) var lastFetch: Date?
    @Published private(set) var problem: String?
    @Published private(set) var connected = CopilotLive.readKey() != nil
    weak var store: DeskStore?

    private var memory = Copilot.Memory()
    private var tick: Timer?
    private var poll: Timer?
    private var rail: NSPanel?
    private var railFrame: NSRect = .zero

    static var enabled: Bool { UserDefaults.standard.object(forKey: "copilotOn") as? Bool ?? true }
    static var railOn: Bool { UserDefaults.standard.object(forKey: "copilotRail") as? Bool ?? true }
    static var railRight: Bool { UserDefaults.standard.bool(forKey: "copilotRailRight") }
    static var levelAlerts: Bool { UserDefaults.standard.object(forKey: "copilotLevelAlerts") as? Bool ?? true }
    static var newsAlerts: Bool { UserDefaults.standard.object(forKey: "copilotNewsAlerts") as? Bool ?? true }
    /// Producción por defecto; `defaults write com.kemetcapital.agentdesk copilotBaseURL http://localhost:3210` para probar.
    static var base: URL { URL(string: UserDefaults.standard.string(forKey: "copilotBaseURL") ?? "") ?? URL(string: "https://www.kemet-capital.com")! }

    /// El mapa del mercado que tienes en el gráfico, si Kemet lo tiene.
    var market: Copilot.Market? {
        guard let t = tab, let code = Copilot.marketCode(for: t.symbol) else { return nil }
        return feed?.markets[code]
    }

    /// Para las capturas del riel y las pruebas: datos sin red ni TradingView.
    func load(feed: Copilot.Feed?, tab: Copilot.Tab?) { self.feed = feed; self.tab = tab }

    // MARK: la clave (archivo privado de la app, 0600, como la de OpenAI: sin diálogos del Llavero en cada versión)
    private static var keyFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Agent Deck", isDirectory: true).appendingPathComponent("kemet-agentbar-key")
    }
    static func readKey() -> String? {
        guard let s = try? String(contentsOf: keyFile, encoding: .utf8) else { return nil }
        let k = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.range(of: #"^kab_[A-Za-z0-9_-]{40,60}$"#, options: .regularExpression) != nil ? k : nil
    }
    @discardableResult
    func connect(key raw: String) -> Bool {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard k.range(of: #"^kab_[A-Za-z0-9_-]{40,60}$"#, options: .regularExpression) != nil else { problem = T.s("That isn't a Kemet key.", "Eso no es una clave de Kemet."); return false }
        do {
            try FileManager.default.createDirectory(at: Self.keyFile.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(k.utf8).write(to: Self.keyFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.keyFile.path)
        } catch { problem = T.s("Couldn't save the key on this Mac.", "No se ha podido guardar la clave en este Mac."); return false }
        UserDefaults.standard.set(true, forKey: "copilotOn")
        connected = true; problem = nil
        start()
        Task { await fetch() }
        return true
    }
    func disconnect() {
        try? FileManager.default.removeItem(at: Self.keyFile)
        connected = false; feed = nil
        stop()
    }

    // MARK: arranque
    func start() {
        guard Self.enabled, connected else { stop(); return }
        if poll == nil {
            poll = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { await self?.fetch() } }
            Task { await fetch() }
        }
        if tick == nil {
            tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.step() } }
        }
    }
    func stop() {
        poll?.invalidate(); poll = nil
        tick?.invalidate(); tick = nil
        rail?.orderOut(nil)
    }

    func fetch() async {
        guard let key = Self.readKey() else { connected = false; return }
        var req = URLRequest(url: Self.base.appendingPathComponent("api/agentbar/feed"), timeoutInterval: 15)
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 {
                try? FileManager.default.removeItem(at: Self.keyFile)
                problem = T.s("Kemet no longer accepts this key: connect again from the app.", "Kemet ya no acepta esta clave: vuelve a conectar desde la app.")
                connected = false; feed = nil; stop(); return
            }
            guard code == 200, let f = Copilot.decode(data) else { problem = T.s("Kemet didn't answer (\(code)).", "Kemet no ha respondido (\(code))."); return }
            feed = f; lastFetch = Date(); problem = f.stale == true ? T.s("Kemet's data is a few minutes old.", "Los datos de Kemet llevan unos minutos sin actualizarse.") : nil
        } catch {
            problem = T.s("No connection with Kemet.", "Sin conexión con Kemet.")
        }
    }

    // MARK: cada segundo
    private func step() {
        let read = TradingViewTab.read()
        if read?.tab != tab { tab = read?.tab }
        let now = Date()
        if let f = feed, let store {
            if Self.levelAlerts, let t = read?.tab, let code = Copilot.marketCode(for: t.symbol), let m = f.markets[code],
               let age = Copilot.minutesAgo(m.computedAt, now: now), age < 20 * 60 {
                for n in Copilot.proximity(m, price: t.price, memory: &memory) { store.raiseCopilot(n, market: code) }
            }
            // las noticias, con TradingView abierto aunque el gráfico no sea de índices
            if Self.newsAlerts, read != nil {
                for n in Copilot.releaseNotices(f.releases, now: now, memory: &memory) { store.raiseCopilot(n, market: nil) }
            }
        }
        placeRail(read)
    }

    private func placeRail(_ read: TradingViewTab.Reading?) {
        guard Self.railOn, let read, read.frontmost, market != nil, let win = read.window, let screen = NSScreen.screens.first else { rail?.orderOut(nil); return }
        let w: CGFloat = 208, h: CGFloat = min(380, max(240, win.height - 220))
        let cocoaY = screen.frame.maxY - win.maxY                     // AX: origen arriba a la izquierda
        let x = Self.railRight ? win.maxX - w - 78 : win.minX + 60     // a la derecha, sin tapar la escala de precios
        let frame = NSRect(x: x, y: cocoaY + (win.height - h) / 2, width: w, height: h).integral
        if rail == nil {
            let p = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.level = .floating
            p.ignoresMouseEvents = true; p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            // Sin esto, NSHostingView ajusta el panel a su tamaño ideal (136×713): las etiquetas de los niveles se quedan a
            // cero de ancho y sobra medio riel. El marco lo decide placeRail, no la vista.
            let host = NSHostingView(rootView: GammaRailView(live: self))
            host.sizingOptions = []
            p.contentView = host
            rail = p
        }
        if railFrame != frame { rail?.setFrame(frame, display: true); railFrame = frame }
        if rail?.isVisible == false { rail?.orderFrontRegardless() }
    }
}

/// Lo que se ve de TradingView ahora: la pestaña activa (símbolo y último precio, el de la cabecera, que no cambia al
/// pasar el ratón por el gráfico), el marco de su ventana y si está delante.
@MainActor
enum TradingViewTab {
    struct Reading: Equatable { var tab: Copilot.Tab?; var window: CGRect?; var frontmost: Bool }
    private static func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
    private static func str(_ e: AXUIElement, _ a: String) -> String { (attr(e, a) as? String) ?? ((attr(e, a) as? [String])?.joined(separator: " ") ?? "") }

    static func read() -> Reading? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Trading.tradingView[0]).first, AXIsProcessTrusted() else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        guard let w = (attr(ax, kAXMainWindowAttribute) ?? attr(ax, kAXFocusedWindowAttribute)) else { return Reading(tab: nil, window: nil, frontmost: front) }
        let win = w as! AXUIElement
        var frame: CGRect?
        if let pv = attr(win, kAXPositionAttribute), let sv = attr(win, kAXSizeAttribute) {
            var p = CGPoint.zero, s = CGSize.zero
            AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &s)
            frame = CGRect(origin: p, size: s)
        }
        if (attr(win, kAXMinimizedAttribute) as? Bool) == true { return Reading(tab: nil, window: nil, frontmost: false) }
        // las pestañas de la cabecera: la activa (o la única)
        var tabs: [(active: Bool, texts: [String])] = []
        var seen = 0
        func texts(_ e: AXUIElement, _ d: Int, into out: inout [String]) {
            guard d < 10 else { return }
            let v = str(e, kAXValueAttribute); if !v.isEmpty { out.append(v) }
            for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { texts(k, d + 1, into: &out) }
        }
        // TradingView para Mac: header > «tab active» > tab-title > «MNQZ2026», «▲», «27.465,00», «+1.34%», «/ », «Indices Triad»
        func walk(_ e: AXUIElement, _ d: Int, inHeader: Bool) {
            guard d < 40, seen < 6000, tabs.count < 12 else { return }; seen += 1
            let tokens = str(e, "AXDOMClassList").split(separator: " ")
            if tokens.contains(where: { $0.hasPrefix("chart-container") || $0.hasPrefix("layout__area") }) { return } // el gráfico no tiene pestañas
            if inHeader, tokens.contains("tab") {
                var out: [String] = []; texts(e, 0, into: &out)
                tabs.append((tokens.contains("active"), out))
                return
            }
            let header = inHeader || tokens.contains("header")
            for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(k, d + 1, inHeader: header) }
        }
        walk(win, 0, inHeader: false)
        let pick = tabs.first(where: { $0.active }) ?? (tabs.count == 1 ? tabs.first : nil) ?? tabs.first
        return Reading(tab: pick.flatMap { Copilot.tab($0.texts) }, window: frame, frontmost: front)
    }
}

/// El riel: el mapa de gamma de tu mercado como una escalera de niveles con tu precio dentro, de un vistazo.
struct GammaRailView: View {
    @ObservedObject var live: CopilotLive
    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            content(now: ctx.date)
        }
    }
    @ViewBuilder private func content(now: Date) -> some View {
        if let m = live.market, let t = live.tab {
            let near = Copilot.near(m.code)
            let levels = Copilot.levels(m)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(m.code) · GAMMA").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).tracking(1)
                    Text(Copilot.regimeLine(m, price: t.price)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                }
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                VStack(spacing: 1.5) {
                    ForEach(rows(levels, price: t.price), id: \.id) { r in
                        if r.isPrice {
                            HStack(spacing: 5) {
                                Circle().fill(Color(hex: 0xff5b1f)).frame(width: 5, height: 5)
                                Text(T.s("Price", "Precio")).font(.system(size: 11, weight: .bold))
                                Spacer(minLength: 4)
                                Text(Copilot.points(t.price)).font(.system(size: 12, weight: .bold, design: .monospaced))
                            }
                            .foregroundStyle(.black).padding(.horizontal, 7).padding(.vertical, 3.5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white))
                            .padding(.vertical, 2)
                        } else if let l = r.level {
                            let d = l.distance(from: t.price), close = abs(d) <= near
                            HStack(spacing: 4) {
                                Text(l.label).font(.system(size: 10.5, weight: close ? .bold : .medium)).lineLimit(1).layoutPriority(-1)
                                Spacer(minLength: 2)
                                Text(Copilot.points(l.value)).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(levelColor(l.kind, close: close).opacity(close ? 0.95 : 0.78)).fixedSize()
                                Text(Copilot.gap(d)).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).fixedSize().frame(minWidth: 40, alignment: .trailing)
                            }
                            .foregroundStyle(levelColor(l.kind, close: close))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(close ? Color(hex: 0xff5b1f).opacity(0.20) : .clear))
                        }
                    }
                }
                Spacer(minLength: 0)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                VStack(alignment: .leading, spacing: 3) {
                    if let f = live.feed, let r = Copilot.next(f.releases, now: now) {
                        Text(Copilot.countdown(r, now: now)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                    }
                    Text(freshness(m, now: now)).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                ZStack {
                    VisualEffect(material: .hudWindow)
                    Color.black.opacity(0.48)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            )
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.14)))
            .environment(\.colorScheme, .dark)
        }
    }
    private func levelColor(_ kind: Copilot.Kind, close: Bool) -> Color {
        if close { return Color(hex: 0xff7a45) }
        switch kind {
        case .callWall: return Color(hex: 0x6fcf97)
        case .putWall: return Color(hex: 0xff7a7a)
        case .flip: return Color(hex: 0xf2c94c)
        case .zeroDte: return .white
        case .bandHigh, .bandLow, .strike: return .white.opacity(0.62)
        }
    }
    private func freshness(_ m: Copilot.Market, now: Date) -> String {
        if let p = live.problem { return p }
        guard let mins = Copilot.minutesAgo(m.computedAt, now: now) else { return T.s("Kemet Intelligence", "Kemet Intelligence") }
        let ago = mins < 90 ? T.s("\(mins) min ago", "hace \(mins) min") : mins < 48 * 60 ? T.s("\(mins / 60) h ago", "hace \(mins / 60) h") : T.s("\(mins / 1440) days ago", "hace \(mins / 1440) días")
        let src = m.provider == "yahoo" ? "Yahoo" : "CBOE"
        return T.s("Gamma \(ago), delayed \(src) option chains", "Gamma de \(ago), cadenas de \(src) con retraso")
    }
    struct Row { var id: String; var level: Copilot.Level?; var isPrice: Bool }
    /// Los niveles de arriba abajo con tu precio en su sitio; los strikes sueltos lejanos se quitan para que quepa.
    private func rows(_ levels: [Copilot.Level], price: Double) -> [Row] {
        var keep = levels.filter { $0.kind != .strike }
        let strikes = levels.filter { $0.kind == .strike }.sorted { abs($0.value - price) < abs($1.value - price) }.prefix(max(0, 9 - keep.count))
        keep = (keep + strikes).sorted { $0.value > $1.value }
        var out: [Row] = [], placed = false
        for l in keep {
            if !placed, l.value < price { out.append(Row(id: "price", level: nil, isPrice: true)); placed = true }
            out.append(Row(id: l.kind.rawValue + String(l.value), level: l, isPrice: false))
        }
        if !placed { out.append(Row(id: "price", level: nil, isPrice: true)) }
        return out
    }
}
