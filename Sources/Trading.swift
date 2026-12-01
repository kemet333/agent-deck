import Foundation

/// Agent Bar para traders (0.21, Diego 12/11/2026): ejecutar en TradingView con teclas y voz, para mecanizar la ejecución.
/// Fase 1: los atajos de trading de TradingView (⇧B / ⇧S a mercado, ⇧⌥B / ⇧⌥S límite) con el preset de orden activo
/// (cantidad, stop y objetivo) y una calculadora de contratos por riesgo. Nada se ejecuta sin que el trader pulse.
/// Fase 2 (0.24, Diego 18/11): TradingView no tiene atajo para cerrar, invertir ni cancelar, Tradovate sí (Ajustes → Hotkeys):
/// pack Tradovate con la misma convención (⇧B, ⇧S, ⇧R invertir, ⇧X cerrar, ⇧C cancelar) y el Freno contra el sobretrading.
enum Trading {
    static let tradingView = ["com.tradingview.tradingviewapp.desktop"]

    /// Futuros que se operan con Tradovate y las cuentas de fondeo: dólares por punto y tamaño del tick.
    struct Instrument: Equatable, Hashable, Identifiable {
        let symbol: String; let name: String; let pointValue: Double; let tick: Double
        var id: String { symbol }
        var tickValue: Double { pointValue * tick }
    }
    static let instruments: [Instrument] = [
        Instrument(symbol: "MNQ", name: "Micro Nasdaq 100", pointValue: 2, tick: 0.25),
        Instrument(symbol: "NQ", name: "Nasdaq 100", pointValue: 20, tick: 0.25),
        Instrument(symbol: "MES", name: "Micro S&P 500", pointValue: 5, tick: 0.25),
        Instrument(symbol: "ES", name: "S&P 500", pointValue: 50, tick: 0.25),
        Instrument(symbol: "M2K", name: "Micro Russell 2000", pointValue: 5, tick: 0.1),
        Instrument(symbol: "RTY", name: "Russell 2000", pointValue: 50, tick: 0.1),
        Instrument(symbol: "MYM", name: "Micro Dow", pointValue: 0.5, tick: 1),
        Instrument(symbol: "YM", name: "Dow", pointValue: 5, tick: 1),
        Instrument(symbol: "MGC", name: "Micro Gold", pointValue: 10, tick: 0.1),
        Instrument(symbol: "GC", name: "Gold", pointValue: 100, tick: 0.1),
        Instrument(symbol: "MCL", name: "Micro Crude Oil", pointValue: 100, tick: 0.01),
        Instrument(symbol: "CL", name: "Crude Oil", pointValue: 1000, tick: 0.01),
    ]

    struct Size: Equatable { let contracts: Int; let riskPerContract: Double; let realRisk: Double; let stopTicks: Int }
    /// Contratos para no pasar de `risk` dólares con un stop de `stopPoints` puntos (hacia abajo: nunca más riesgo del dicho).
    static func size(risk: Double, stopPoints: Double, instrument: Instrument) -> Size? {
        guard risk > 0, stopPoints > 0 else { return nil }
        let ticks = Int((stopPoints / instrument.tick).rounded(.up))
        let perContract = Double(ticks) * instrument.tickValue
        guard perContract > 0 else { return nil }
        let n = Int((risk / perContract).rounded(.down))
        return Size(contracts: n, riskPerContract: perContract, realRisk: Double(n) * perContract, stopTicks: ticks)
    }
    /// El riesgo en dólares a partir de un % de la cuenta.
    static func risk(percent: Double, of balance: Double) -> Double { max(0, balance * percent / 100) }

    // MARK: Freno (0.24)
    /// Dónde cuenta una entrada: TradingView y Tradovate en la web.
    static let tradovateWeb = "web:tradovate"
    static let entryApps = tradingView + [tradovateWeb]
    /// ¿Abre o da la vuelta a una posición? ⇧B / ⇧S (con ⌥, a límite) y ⇧R (invertir en Tradovate). Cerrar (⇧X) y cancelar
    /// (⇧C) nunca cuentan ni se frenan: frenar una salida podría dejar una posición abierta.
    static func isEntry(_ c: KeyText.Combo) -> Bool {
        guard c.flags & KeyText.shiftBit != 0, c.flags & (KeyText.commandBit | KeyText.controlBit) == 0 else { return false }
        if c.key == 11 || c.key == 1 { return true }                       // B, S (también con ⌥)
        return c.key == 15 && c.flags & KeyText.optionBit == 0             // ⇧R
    }
    struct GuardSettings: Equatable { var on: Bool; var maxEntries: Int; var pauseMinutes: Int }
    struct GuardState: Codable, Equatable { var day = ""; var count = 0; var last: Date? = nil; var closed = false }
    enum Verdict: Equatable { case go(GuardState), stop(String) }

    /// El día de trading de los futuros empieza a las 18:00 de Nueva York: es la fecha de NY seis horas después.
    static let newYork = TimeZone(identifier: "America/New_York")!
    static func tradingDay(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = newYork
        let c = cal.dateComponents([.year, .month, .day], from: d.addingTimeInterval(6 * 3600))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    /// La próxima apertura de sesión (18:00 de Nueva York) después de `d`.
    static func nextSession(after d: Date) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = newYork
        let six = cal.date(bySettingHour: 18, minute: 0, second: 0, of: d) ?? d
        return six > d ? six : cal.date(byAdding: .day, value: 1, to: six) ?? d
    }
    static func clock(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d) }

    /// ¿Dejar pasar esta entrada? Con el freno apagado solo se cuentan.
    static func check(_ s: GuardSettings, _ state: GuardState, now: Date) -> Verdict {
        let day = tradingDay(now)
        var st = state.day == day ? state : GuardState(day: day)
        if s.on {
            if st.closed {
                return .stop(T.s("Brake: you closed the day. Keys back at \(clock(nextSession(after: now))).", "Freno: has cerrado el día. Vuelven a las \(clock(nextSession(after: now)))."))
            }
            if s.maxEntries > 0, st.count >= s.maxEntries {
                return .stop(T.s("Brake: \(st.count) entries today, your maximum.", "Freno: ya llevas \(st.count) entradas hoy, tu máximo."))
            }
            if s.pauseMinutes > 0, let last = st.last {
                let left = Double(s.pauseMinutes * 60) - now.timeIntervalSince(last)
                if left > 0 {
                    let t = "\(Int(left) / 60):" + String(format: "%02d", Int(left) % 60)
                    return .stop(T.s("Brake: wait \(t) before the next entry.", "Freno: espera \(t) antes de la siguiente entrada."))
                }
            }
        }
        st.count += 1; st.last = now
        return .go(st)
    }
    /// «He terminado por hoy»: las entradas quedan cerradas hasta la próxima sesión.
    static func closeDay(_ state: GuardState, now: Date) -> GuardState {
        let day = tradingDay(now)
        var st = state.day == day ? state : GuardState(day: day)
        st.closed = true
        return st
    }
    /// Lo de hoy (si el estado guardado es de otro día, cero).
    static func today(_ state: GuardState, now: Date) -> GuardState { state.day == tradingDay(now) ? state : GuardState(day: tradingDay(now)) }

    static var guardSettings: GuardSettings {
        let d = UserDefaults.standard
        return GuardSettings(on: d.bool(forKey: "tradeGuardOn"), maxEntries: d.object(forKey: "tradeGuardMax") as? Int ?? 3,
                             pauseMinutes: d.object(forKey: "tradeGuardPause") as? Int ?? 5)
    }
    static var guardState: GuardState {
        get { UserDefaults.standard.data(forKey: "tradeGuardState").flatMap { try? JSONDecoder().decode(GuardState.self, from: $0) } ?? GuardState() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "tradeGuardState") }
    }

    // MARK: Orden por riesgo en TradingView (0.24)
    /// El símbolo del ticket («MNQZ6», «MNQZ2026», «MNQ1!», «CME_MINI:MNQZ2026») → el instrumento.
    static func instrument(ticketSymbol raw: String) -> Instrument? {
        var s = raw.uppercased().trimmingCharacters(in: .whitespaces)
        if let colon = s.lastIndex(of: ":") { s = String(s[s.index(after: colon)...]) }
        if s.hasSuffix("!") { s = String(s.dropLast()).replacingOccurrences(of: #"\d+$"#, with: "", options: .regularExpression) }
        else if let r = s.range(of: #"[FGHJKMNQUVXZ]\d{1,4}$"#, options: .regularExpression) { s = String(s[..<r.lowerBound]) }
        return instruments.first { $0.symbol == s }
    }
    struct OrderPlan: Equatable { let contracts: Int; let stopTicks: Int; let targetTicks: Int; let risk: Double }
    /// Contratos por riesgo y stop, y el objetivo a `rr` veces el riesgo (0 = sin objetivo).
    static func orderPlan(risk: Double, stopPoints: Double, rr: Double, instrument: Instrument) -> OrderPlan? {
        guard let s = size(risk: risk, stopPoints: stopPoints, instrument: instrument), s.contracts > 0 else { return nil }
        return OrderPlan(contracts: s.contracts, stopTicks: s.stopTicks, targetTicks: rr > 0 ? Int((Double(s.stopTicks) * rr).rounded()) : 0, risk: s.realRisk)
    }
    /// «72 ticks» / «−120 ticks» → 72 / 120.
    static func ticks(_ label: String) -> Int? {
        guard label.lowercased().contains("tick") else { return nil }
        let digits = label.filter(\.isNumber)
        return Int(digits)
    }
    /// El botón final dice lo que vamos a mandar: «Comprar 5 MNQZ6 MERCADO» / «Sell 3 MNQZ6 MARKET».
    static func submitMatches(_ title: String, side: KeyText.OrderSide, contracts: Int) -> Bool {
        let t = " " + title.lowercased().replacingOccurrences(of: "\u{00a0}", with: " ") + " "
        let sideOK = side == .buy ? (t.contains(" comprar ") || t.contains(" buy ")) : (t.contains(" vender ") || t.contains(" sell "))
        return sideOK && t.contains(" \(contracts) ") && (t.contains("mercado") || t.contains("market"))
    }
    /// Una orden dicha con TradingView delante (0.24): «compra con stop de 18», «vende stop 12 objetivo 3», «compra con
    /// riesgo de 150 y stop de 20», «buy stop 18 target 2». Solo si empieza por comprar/vender y es corta: lo demás se escribe.
    struct TradeCommand: Equatable { var side: KeyText.OrderSide; var stopPoints: Double? = nil; var rr: Double? = nil; var risk: Double? = nil }
    static func tradeCommand(_ raw: String) -> TradeCommand? {
        let words = raw.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.filter { !$0.isEmpty }
        guard let first = words.first, words.count <= 14 else { return nil }
        let side: KeyText.OrderSide
        switch first {
        case "compra", "comprar", "compro", "buy": side = .buy
        case "vende", "vender", "vendo", "sell": side = .sell
        default: return nil
        }
        let numberWords: [String: Double] = ["uno": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10,
                                             "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "veinte": 20, "treinta": 30, "cuarenta": 40, "cincuenta": 50,
                                             "cien": 100, "doscientos": 200, "trescientos": 300, "quinientos": 500, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
                                             "ten": 10, "twenty": 20, "fifty": 50, "hundred": 100]
        func num(_ w: String) -> Double? { Double(w.trimmingCharacters(in: CharacterSet(charactersIn: "."))) ?? numberWords[w] }
        let filler: Set<String> = ["con", "de", "del", "a", "el", "la", "un", "una", "y", "en", "with", "a", "of", "and", "at", "puntos", "points", "pts", "dolares", "dollars", "usd"]
        var cmd = TradeCommand(side: side)
        var i = 1, pending: Double? = nil, extra = 0
        while i < words.count {
            let w = words[i]
            /// el número que sigue a la palabra clave (saltando «de», «con»…)
            func next() -> Double? { var j = i + 1; while j < words.count, filler.contains(words[j]) { j += 1 }; if j < words.count, let n = num(words[j]) { i = j; return n }; return nil }
            switch w {
            case "stop", "stoploss", "sl": if let n = next() { cmd.stopPoints = n } else if let p = pending { cmd.stopPoints = p; pending = nil }
            case "objetivo", "target", "tp", "erre", "r": if let n = next() { cmd.rr = n } else if let p = pending { cmd.rr = p; pending = nil }
            case "riesgo", "risk", "riesgando", "risking": if let n = next() { cmd.risk = n } else if let p = pending { cmd.risk = p; pending = nil }
            default:
                if let n = num(w) { pending = n }                                   // «18 puntos de stop»: el número va antes
                else if !filler.contains(w) && !["mercado", "market", "ya", "now", "ahora", "por"].contains(w) { extra += 1 }
            }
            i += 1
        }
        // un número suelto sin palabra clave («compra 18») se toma como el stop
        if cmd.stopPoints == nil, let p = pending, cmd.risk == nil || cmd.risk != p { cmd.stopPoints = p }
        // cualquier palabra que no sea de una orden: es una frase normal («compra pan»), se escribe
        guard extra == 0 else { return nil }
        if let s = cmd.stopPoints, !(s > 0 && s < 2000) { return nil }
        if let r = cmd.rr, !(r >= 0 && r <= 10) { return nil }
        if let r = cmd.risk, !(r >= 10 && r <= 100_000) { return nil }
        return cmd
    }
    static func applying(_ c: TradeCommand, to s: OrderSettings) -> OrderSettings {
        var s = s
        if let v = c.stopPoints { s.stopPoints = v }; if let v = c.rr { s.rr = v }; if let v = c.risk { s.risk = v }
        return s
    }

    // MARK: Orden armada (0.24, Diego 24/11): «abre short arriesgando 500 si hay un SMT bajista diario y luego un CISD»
    /// Espera a que las alertas de TradingView digan cada condición, en orden; al cumplirse todas, la tarjeta de un toque.
    struct ArmedOrder: Codable, Equatable, Identifiable {
        var id = UUID()
        var side: KeyText.OrderSide
        var risk: Double?; var stopPoints: Double?; var rr: Double?
        var conditions: [String]
        var met = 0
        var created: Date
        var expires: Date
        var spoken: String
        /// La alerta de prueba del modo trader (0.25): entrar solo dice lo que habría mandado.
        var test: Bool? = nil
        var done: Bool { met >= conditions.count }
    }
    private static func words(_ raw: String) -> [String] {
        raw.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)
            .replacingOccurrences(of: "$", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.filter { !$0.isEmpty }
    }
    static func armedOrder(_ raw: String, now: Date) -> ArmedOrder? {
        let w = words(raw)
        // «si hay…» / «cuando…» / «if…» / «when…»: sin condición no es una orden armada
        guard let cut = w.firstIndex(where: { ["si", "cuando", "if", "when", "once"].contains($0) }), cut > 0, cut < w.count - 1 else { return nil }
        let head = Array(w[..<cut]), tail = Array(w[(cut + 1)...])
        let shortWords: Set<String> = ["short", "corto", "venta", "vende", "vender", "vendo", "sell", "bajista"]
        let longWords: Set<String> = ["long", "largo", "compra", "comprar", "compro", "buy", "alcista"]
        guard head.contains(where: { ["abre", "abrir", "abreme", "entra", "entrar", "open", "enter", "go", "compra", "comprar", "vende", "vender", "buy", "sell", "short", "long"].contains($0) }) else { return nil }
        let side: KeyText.OrderSide
        if head.contains(where: shortWords.contains) { side = .sell } else if head.contains(where: longWords.contains) { side = .buy } else { return nil }
        func num(after keys: Set<String>) -> Double? {
            guard let i = head.firstIndex(where: keys.contains) else { return nil }
            return head[(i + 1)...].lazy.compactMap { Double($0) }.first
        }
        var order = ArmedOrder(side: side, conditions: [], created: now, expires: nextSession(after: now), spoken: raw)
        order.risk = num(after: ["arriesgando", "riesgo", "risk", "risking"])
        order.stopPoints = num(after: ["stop", "sl"])
        order.rr = num(after: ["objetivo", "target", "tp"])
        if order.risk == nil, let n = head.lazy.compactMap({ Double($0) }).first, n >= 10 { order.risk = n }   // «abre short 500 si…»
        // las condiciones, separadas por «y luego», «luego», «después», «then»
        let joined = " " + tail.joined(separator: " ") + " "
        var parts = [joined]
        for sep in [" y luego ", " y despues ", " luego ", " despues ", " and then ", " then ", " after that "] { parts = parts.flatMap { $0.components(separatedBy: sep) } }
        let filler: Set<String> = ["hay", "haya", "un", "una", "el", "la", "los", "las", "de", "en", "a", "an", "the", "there", "is", "se", "da", "forma", "aparece", "y"]
        order.conditions = parts.map { $0.split(separator: " ").map(String.init).filter { !filler.contains($0) }.joined(separator: " ") }.filter { !$0.isEmpty }
        guard !order.conditions.isEmpty, order.conditions.count <= 4 else { return nil }
        if let r = order.risk, !(r >= 10 && r <= 100_000) { return nil }
        return order
    }
    /// ¿Dice esta alerta la condición? Todas sus palabras tienen que estar (con sinónimos: bajista = bearish = short…). Si la
    /// condición no dice dirección («un CISD»), vale la de la orden: un short espera un CISD bajista.
    static func alertMatches(_ condition: String, alert: String, side: KeyText.OrderSide) -> Bool {
        let a = Set(words(alert))
        let groups: [[String]] = [["bajista", "bearish", "short", "sell", "venta", "bajistas"], ["alcista", "bullish", "long", "buy", "compra", "alcistas"],
                                  ["diario", "diaria", "daily", "1d", "d", "dia", "day"], ["semanal", "weekly", "1w", "w"], ["cisd", "cisdot"], ["smt", "ssmt"],
                                  ["4h", "240", "4horas"], ["1h", "60", "1hora"], ["15m", "15"], ["5m", "5", "5min"], ["1m", "1min"]]
        func has(_ word: String) -> Bool {
            if a.contains(word) { return true }
            if let g = groups.first(where: { $0.contains(word) }) { return g.contains(where: a.contains) }
            return false
        }
        let cw = words(condition)
        guard !cw.isEmpty, cw.allSatisfy(has) else { return false }
        let bear = groups[0], bull = groups[1]
        if !cw.contains(where: { bear.contains($0) || bull.contains($0) }) {
            let wanted = side == .sell ? bear : bull, other = side == .sell ? bull : bear
            if other.contains(where: a.contains) && !wanted.contains(where: a.contains) { return false }
        }
        return true
    }
    /// «Desarma», «cancela las órdenes armadas», «disarm».
    static func isDisarm(_ raw: String) -> Bool {
        let w = words(raw)
        return w.count <= 6 && (w.contains("desarma") || w.contains("desarmar") || w.contains("disarm") || (w.contains { ["cancela", "cancelar", "cancel"].contains($0) } && w.contains { $0.hasPrefix("armad") || $0 == "armed" }))
    }
    static func loadArmed() -> [ArmedOrder] {
        (UserDefaults.standard.data(forKey: "tradeArmed").flatMap { try? JSONDecoder().decode([ArmedOrder].self, from: $0) } ?? []).filter { $0.expires > Date() }
    }
    static func saveArmed(_ list: [ArmedOrder]) { UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "tradeArmed") }
    /// Una alerta nueva hace avanzar la orden armada si dice su siguiente condición.
    static func advance(_ o: ArmedOrder, alert: String) -> ArmedOrder {
        guard !o.done, alertMatches(o.conditions[o.met], alert: alert, side: o.side) else { return o }
        var n = o; n.met += 1; return n
    }

    // MARK: Modo trader (0.25, Diego 01/12/2026: Agent Bar para los fundadores de Kemet Automate)
    /// Qué hace Agent Bar con cada alerta nueva de TradingView, haya o no órdenes armadas.
    /// A mano: la tarjeta con tu tamaño y el Freno; entras tú. Semi: además, «Entrar» con un toque (a mercado, con tu riesgo).
    enum AlertMode: String, CaseIterable, Identifiable {
        case off, manual, semi
        var id: String { rawValue }
        var title: String {
            switch self { case .off: return T.s("Off", "Apagado"); case .manual: return T.s("Manual", "A mano"); case .semi: return T.s("Semi", "Semi") }
        }
        var detail: String {
            switch self {
            case .off: return T.s("Alerts are only read for your armed orders.", "Las alertas solo se leen para tus órdenes armadas.")
            case .manual: return T.s("Each alert shows up on the bar with your size and how the Brake stands. You place the order.",
                                     "Cada alerta sale en la barra con tu tamaño y cómo va el Freno. La orden la pones tú.")
            case .semi: return T.s("Same card, plus «Enter»: one tap sends it at market with your risk, stop and target. Untouched for 60 s, it goes away.",
                                   "La misma tarjeta y además «Entrar»: un toque la manda a mercado con tu riesgo, tu stop y tu objetivo. Si no la tocas en 60 s, se va.")
            }
        }
    }
    static var alertMode: AlertMode { AlertMode(rawValue: UserDefaults.standard.string(forKey: "tradeAlertMode") ?? "") ?? .off }
    /// La alerta de prueba: el formato de las alertas Kemet HTF, en micro.
    static let testAlert = "Kemet · SMT bajista 1D · MNQ1!"

    /// Lo que dice una alerta: dirección, tipo (SMT, CISD…), temporalidad y símbolo. Lo que no se reconoce queda vacío.
    struct AlertInfo: Equatable {
        var side: KeyText.OrderSide? = nil
        var kind = ""
        var timeframe = ""
        var ticker = ""
        var instrument: Instrument? = nil
        var raw = ""
        /// «SMT bajista 1D · MNQ1!»; si no se entiende nada, el principio de la alerta.
        var title: String {
            let dir = side.map { $0 == .sell ? T.s("bearish", "bajista") : T.s("bullish", "alcista") } ?? ""
            let head = [kind, dir, timeframe].filter { !$0.isEmpty }.joined(separator: " ")
            // sin tipo ni dirección («NQ1! cruza 21500»): la alerta tal cual, que es lo que dice
            if kind.isEmpty && side == nil { return String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48)) }
            return [head, ticker].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
    static func alertInfo(_ raw: String) -> AlertInfo {
        var info = AlertInfo(raw: raw)
        let w = words(raw)
        let bear: Set<String> = ["bajista", "bearish", "short", "sell", "venta", "bajistas"], bull: Set<String> = ["alcista", "bullish", "long", "buy", "compra", "alcistas"]
        let isBear = w.contains(where: bear.contains), isBull = w.contains(where: bull.contains)
        if isBear != isBull { info.side = isBear ? .sell : .buy }                   // las dos a la vez: no se sabe
        if w.contains(where: { ["smt", "ssmt"].contains($0) }) { info.kind = "SMT" }
        else if w.contains(where: { $0.hasPrefix("cisd") }) { info.kind = "CISD" }
        else if w.contains(where: { ["ifvg", "fvg"].contains($0) }) { info.kind = w.contains("ifvg") ? "IFVG" : "FVG" }
        // los trozos tal cual (con mayúsculas): un símbolo va en mayúsculas («NQ1!», «MNQZ2026», «CME_MINI:ES1!»)
        let tokens = raw.components(separatedBy: CharacterSet(charactersIn: " \t\n·,;|()[]")).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".-–")) }.filter { !$0.isEmpty }
        if let t = tokens.first(where: { $0 == $0.uppercased() && $0.contains(where: \.isLetter) && instrument(ticketSymbol: $0) != nil }) {
            info.ticker = t; info.instrument = instrument(ticketSymbol: t)
        }
        if let t = tokens.first(where: { $0.range(of: #"^\d{1,3}(m|min|H|h|D|W|M)$"#, options: .regularExpression) != nil }) {
            info.timeframe = t.hasSuffix("min") ? String(t.dropLast(3)) + "m" : (t.hasSuffix("h") ? String(t.dropLast()) + "H" : t)
        }
        return info
    }
    /// La tarjeta de una alerta: lo que te tocaría con tu riesgo y cómo va el Freno hoy.
    static func alertContext(_ info: AlertInfo, settings: OrderSettings, guardSettings g: GuardSettings, guardState: GuardState, now: Date) -> String {
        var lines: [String] = []
        let risk = money(settings.risk)
        if let inst = info.instrument {
            if let p = orderPlan(risk: settings.risk, stopPoints: settings.stopPoints, rr: settings.rr, instrument: inst) {
                lines.append(T.s("Your risk \(risk): \(p.contracts) \(inst.symbol) · SL \(p.stopTicks) ticks", "Tu riesgo \(risk): \(p.contracts) \(inst.symbol) · SL \(p.stopTicks) ticks")
                             + (p.targetTicks > 0 ? " · TP \(p.targetTicks) ticks" : ""))
            } else {
                lines.append(T.s("Your risk \(risk) doesn't cover one \(inst.symbol) with a \(settings.stopPoints.formatted()) pt stop", "Tu riesgo \(risk) no cubre ni 1 \(inst.symbol) con un stop de \(settings.stopPoints.formatted()) puntos"))
            }
        } else {
            lines.append(T.s("Your risk \(risk) · stop \(settings.stopPoints.formatted()) pts", "Tu riesgo \(risk) · stop \(settings.stopPoints.formatted()) puntos"))
        }
        if case .stop(let why) = check(g, guardState, now: now) { lines.append(why) }
        else {
            let n = today(guardState, now: now).count
            let done = n == 1 ? T.s("1 entry today", "1 entrada hoy") : T.s("\(n) entries today", "\(n) entradas hoy")
            lines.append(g.on && g.maxEntries > 0 ? T.s("Brake: \(n) of \(g.maxEntries) entries today", "Freno: \(n) de \(g.maxEntries) entradas hoy") : done)
        }
        return lines.joined(separator: "\n")
    }
    /// En modo Semi, una alerta con dirección se convierte en la tarjeta de un toque (ya cumplida, caduca en 60 s).
    static func signalOrder(_ info: AlertInfo, now: Date, test: Bool = false) -> ArmedOrder? {
        guard let side = info.side else { return nil }
        return ArmedOrder(side: side, conditions: [info.title], met: 1, created: now, expires: now.addingTimeInterval(60), spoken: info.raw, test: test ? true : nil)
    }

    struct OrderSettings: Equatable { var risk: Double; var stopPoints: Double; var rr: Double; var sendAlone: Bool }
    static var orderSettings: OrderSettings {
        let d = UserDefaults.standard
        let num = { (k: String, def: Double) in d.object(forKey: k) as? Double ?? def }
        let risk = d.bool(forKey: "tradeRiskMode") ? Trading.risk(percent: num("tradePercent", 0.5), of: num("tradeBalance", 50_000)) : num("tradeRisk", 200)
        return OrderSettings(risk: risk, stopPoints: num("tradeStop", 20), rr: num("tradeRR", 2), sendAlone: d.bool(forKey: "tradeSendAlone"))
    }

    /// «12,5 $» / «$12.50».
    static func money(_ v: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = "USD"; f.maximumFractionDigits = v.rounded() == v ? 0 : 2
        f.locale = Locale(identifier: T.es ? "es_ES" : "en_US")
        return f.string(from: NSNumber(value: v)) ?? "\(v) $"
    }
}
