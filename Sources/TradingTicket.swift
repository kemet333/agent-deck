import AppKit
import ApplicationServices

/// Orden por riesgo en TradingView (0.24, Diego 23/11/2026: «una tecla y que la ejecute a mercado sola, con el tamaño y el
/// stop según tu riesgo»). TradingView no tiene atajo para eso, pero su ticket de orden se deja leer y pulsar por
/// Accesibilidad con nombres estables (la pestaña `Market`, el campo `quantity-field`, los interruptores de Stop Loss y Take
/// profit, el botón final «Comprar 5 MNQZ6 MERCADO»). Todo se busca por nombre, nunca por posición fija en pantalla.
/// Antes de mandar se vuelve a leer el ticket: si no dice exactamente lo calculado, no se manda nada.
@MainActor
enum TradingTicket {
    struct Failure: Error { let message: String }
    struct Result { let plan: Trading.OrderPlan; let symbol: String; let sent: Bool }

    // MARK: accesibilidad
    private static func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
    private static func str(_ e: AXUIElement, _ a: String) -> String {
        if let s = attr(e, a) as? String { return s }; if let l = attr(e, a) as? [String] { return l.joined(separator: " ") }
        if let n = attr(e, a) as? NSNumber { return n.stringValue }; return ""
    }
    private static func frame(_ e: AXUIElement) -> CGRect {
        var p = CGPoint.zero, s = CGSize.zero
        if let v = attr(e, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
        if let v = attr(e, kAXSizeAttribute), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgSize, &s) }
        return CGRect(origin: p, size: s)
    }
    private struct Node { let el: AXUIElement; let role: String; let title: String; let desc: String; let value: String; let id: String; let classes: String; let frame: CGRect
        var label: String { title.isEmpty ? desc : title }
        func hasClass(_ prefix: String) -> Bool { classes.split(separator: " ").contains { $0.hasPrefix(prefix) } }
    }
    private static func nodes(_ root: AXUIElement, limit: Int = 4000) -> [Node] {
        var out: [Node] = [], stack: [(AXUIElement, Int)] = [(root, 0)]
        while let (e, d) = stack.popLast(), out.count < limit {
            out.append(Node(el: e, role: str(e, kAXRoleAttribute), title: str(e, kAXTitleAttribute), desc: str(e, kAXDescriptionAttribute), value: str(e, kAXValueAttribute),
                            id: str(e, "AXDOMIdentifier"), classes: str(e, "AXDOMClassList"), frame: frame(e)))
            if d < 60, let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] { for k in kids.reversed() { stack.append((k, d + 1)) } }
        }
        return out
    }
    private static func press(_ n: Node) { AXUIElementPerformAction(n.el, kAXPressAction as CFString) }
    private static func click(_ r: CGRect) {
        let p = CGPoint(x: r.midX, y: r.midY), src = CGEventSource(stateID: .combinedSessionState)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    private static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
    /// Escribe un número en un campo: lo enfoca, lo selecciona entero y teclea las cifras.
    private static func typeNumber(_ field: Node, _ n: Int) async {
        AXUIElementSetAttributeValue(field.el, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        click(field.frame); await pause(0.12)
        _ = Sender.tap(0, flags: CGEventFlags(rawValue: KeyText.commandBit)); await pause(0.05)          // ⌘A
        for ch in String(n) { if let code = KeyText.keyCodes[String(ch)] { _ = Sender.tap(CGKeyCode(code), flags: []) } }
        _ = Sender.tap(48, flags: []); await pause(0.25)                                                 // Tab: TradingView lo da por bueno
    }

    // MARK: la orden
    /// Prepara (y, si `send`, manda) una orden a mercado por riesgo en el ticket de TradingView que está delante.
    static func run(side: KeyText.OrderSide, settings: Trading.OrderSettings, send: Bool) async throws -> Result {
        guard let app = NSWorkspace.shared.frontmostApplication, Trading.tradingView.contains(app.bundleIdentifier ?? "") else {
            throw Failure(message: T.s("Bring TradingView to the front first", "Pon TradingView delante primero"))
        }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let w = attr(ax, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { throw Failure(message: T.s("TradingView has no window in front", "TradingView no tiene ventana delante")) }
        let window = w as! AXUIElement

        // 1. el ticket: si no está abierto, se abre con el botón Comprar/Vender del gráfico
        func ticket() -> AXUIElement? { nodes(window, limit: 6000).first { $0.hasClass("orderWidget-") }?.el }
        var t = ticket()
        if t == nil {
            if let chartButton = nodes(window, limit: 6000).first(where: { $0.hasClass(side == .buy ? "buyButton-" : "sellButton-") && $0.frame.width > 0 }) { click(chartButton.frame) }
            for _ in 0..<12 where t == nil { await pause(0.25); t = ticket() }
        }
        guard let ticketEl = t else { throw Failure(message: T.s("Open TradingView's order ticket once (Buy on the chart) and try again", "Abre una vez el ticket de orden de TradingView (Comprar en el gráfico) y repite")) }
        var all = nodes(ticketEl)

        // 2. el lado y «Mercado»
        guard let sideButton = all.first(where: { $0.role == "AXButton" && $0.hasClass(side == .buy ? "buy-" : "sell-") }) else { throw Failure(message: T.s("Can't find Buy/Sell in the ticket", "No encuentro Comprar/Vender en el ticket")) }
        press(sideButton); await pause(0.2)
        all = nodes(ticketEl)
        guard let market = all.first(where: { $0.role == "AXRadioButton" && $0.id == "Market" }) else { throw Failure(message: T.s("Can't find the Market tab", "No encuentro la pestaña Mercado")) }
        if market.value != "1" { press(market); await pause(0.25); all = nodes(ticketEl) }

        // 3. el instrumento y el plan
        guard let symbol = all.first(where: { $0.role == "AXStaticText" && Trading.instrument(ticketSymbol: $0.value) != nil })?.value,
              let inst = Trading.instrument(ticketSymbol: symbol) else { throw Failure(message: T.s("This symbol isn't in the calculator (MNQ, NQ, MES, ES…)", "Este símbolo no está en la calculadora (MNQ, NQ, MES, ES…)")) }
        guard let plan = Trading.orderPlan(risk: settings.risk, stopPoints: settings.stopPoints, rr: settings.rr, instrument: inst) else {
            throw Failure(message: T.s("The stop is too wide for your risk: 0 contracts", "El stop es demasiado amplio para tu riesgo: 0 contratos"))
        }

        // 4. la cantidad, en unidades
        guard let qty = all.first(where: { $0.role == "AXTextField" && $0.id == "quantity-field" }) else { throw Failure(message: T.s("Can't find the quantity", "No encuentro la cantidad")) }
        let unitWords = ["unidades", "units", "contracts", "contratos", "lots", "lotes"]
        guard unitWords.contains(where: qty.desc.lowercased().contains) else { throw Failure(message: T.s("Set the quantity type to Units in the ticket", "Pon el tipo de cantidad en Unidades en el ticket")) }
        await typeNumber(qty, plan.contracts)

        // 5. stop y objetivo, en ticks (se cuentan desde el precio al que entra)
        func bracket(_ names: [String], ticks: Int) async throws {
            var all = nodes(ticketEl)
            guard let header = all.first(where: { n in n.role == "AXButton" && names.contains { n.label.lowercased().hasPrefix($0) } }) else { throw Failure(message: T.s("Can't find \(names[0]) in the ticket", "No encuentro \(names[0]) en el ticket")) }
            let row = { (n: Node) in abs(n.frame.midY - header.frame.midY) < 14 }
            let below = { (n: Node) in n.frame.minY > header.frame.maxY && n.frame.minY < header.frame.maxY + 60 }
            guard let toggle = all.first(where: { $0.role == "AXCheckBox" && row($0) }) else { throw Failure(message: T.s("Can't find the \(names[0]) switch", "No encuentro el interruptor de \(names[0])")) }
            if ticks == 0 { if toggle.value == "1" { press(toggle); await pause(0.2) }; return }
            if toggle.value != "1" { press(toggle); await pause(0.25); all = nodes(ticketEl) }
            // el campo puede estar en precio o en ticks: el botón de al lado dice el equivalente («72 ticks» = el campo es el precio)
            func parts() -> (field: Node?, equiv: Node?, swap: Node?) {
                let r = all.filter(below)
                return (r.first { $0.role == "AXTextField" }, r.first { $0.role == "AXButton" && $0.id == "dropdownId" }, r.first { $0.role == "AXButton" && $0.hasClass("swapButton") })
            }
            var p = parts()
            if let e = p.equiv, Trading.ticks(e.label) != nil, let swap = p.swap { press(swap); await pause(0.25); all = nodes(ticketEl); p = parts() }
            guard let field = p.field, p.equiv.map({ Trading.ticks($0.label) == nil }) ?? false else { throw Failure(message: T.s("Couldn't put \(names[0]) in ticks", "No he podido poner \(names[0]) en ticks")) }
            await typeNumber(field, ticks)
            all = nodes(ticketEl)
            guard let check = parts().field, Int(check.value.filter(\.isNumber)) == ticks else { throw Failure(message: T.s("\(names[0]) didn't take \(ticks) ticks", "\(names[0]) no ha cogido \(ticks) ticks")) }
        }
        try await bracket(["stop loss"], ticks: plan.stopTicks)
        try await bracket(["take profit"], ticks: plan.targetTicks)

        // 6. comprobar lo que se va a mandar
        all = nodes(ticketEl)
        guard let qtyNow = all.first(where: { $0.role == "AXTextField" && $0.id == "quantity-field" }), Int(qtyNow.value.filter(\.isNumber)) == plan.contracts else {
            throw Failure(message: T.s("The quantity didn't stay at \(plan.contracts): nothing sent", "La cantidad no se ha quedado en \(plan.contracts): no se ha mandado nada"))
        }
        guard let submit = all.last(where: { $0.role == "AXButton" && Trading.submitMatches($0.label, side: side, contracts: plan.contracts) }) else {
            throw Failure(message: T.s("The ticket doesn't say what I calculated: nothing sent", "El ticket no dice lo calculado: no se ha mandado nada"))
        }
        if send { press(submit) }
        return Result(plan: plan, symbol: symbol, sent: send)
    }
}
