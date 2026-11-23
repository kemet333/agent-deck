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
