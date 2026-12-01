import Foundation

/// Agent Bar para traders (0.21): {pulsa …} en las teclas y la calculadora de contratos por riesgo.
@main
struct TradingChecks {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FALLA: \(what)") } }

    static func main() {
        // combinaciones
        let b = KeyText.combo("⇧B")
        check(b?.key == 11 && b?.flags == KeyText.shiftBit && b?.label == "⇧B", "⇧B: \(String(describing: b))")
        let ob = KeyText.combo("⇧⌥B")
        check(ob?.flags == KeyText.shiftBit | KeyText.optionBit && ob?.label == "⌥⇧B", "⇧⌥B: \(ob?.label ?? "")")
        check(KeyText.combo("shift+alt+s")?.flags == KeyText.shiftBit | KeyText.optionBit && KeyText.combo("shift+alt+s")?.key == 1, "con palabras")
        check(KeyText.combo("mayús+b")?.key == 11, "mayús en español")
        check(KeyText.combo("cmd+enter")?.key == 36 && KeyText.combo("cmd+enter")?.flags == KeyText.commandBit, "cmd+enter")
        check(KeyText.combo("hiper+b") == nil && KeyText.combo("") == nil && KeyText.combo("⇧") == nil, "lo que no se entiende, nada")

        // pasos: {pulsa …} es un paso propio, con su espera
        let s = KeyText.steps("{pulsa ⇧B}\n{espera 0,5}\n{press shift+b}")
        check(s.count == 2 && s[0].press?.label == "⇧B" && s[1].press?.label == "⇧B" && s[1].wait == 0.5, "dos pulsaciones con espera: \(s)")
        let mixed = KeyText.steps("sigue\n{pulsa ⇧S}\nhecho")
        check(mixed.map { $0.press?.label ?? $0.text } == ["sigue", "⇧S", "hecho"], "texto y pulsación mezclados: \(mixed.map { $0.press?.label ?? $0.text })")
        check(KeyText.steps("{pulsa algo raro}").first?.press == nil, "una pulsación que no se entiende se escribe tal cual")
        check(KeyText.preview("{pulsa ⇧B}").contains("⇧B"), "la vista previa dice qué pulsa")
        check(KeyText.uses("{pulsa ⇧B}").isEmpty, "{pulsa} no es una variable")

        // calculadora
        let mnq = Trading.instruments.first { $0.symbol == "MNQ" }!
        let a = Trading.size(risk: 200, stopPoints: 20, instrument: mnq)
        check(a?.contracts == 5 && a?.realRisk == 200 && a?.stopTicks == 80, "MNQ 200 $ / 20 pt = 5: \(String(describing: a))")
        let nq = Trading.instruments.first { $0.symbol == "NQ" }!
        check(Trading.size(risk: 300, stopPoints: 20, instrument: nq)?.contracts == 0, "NQ: un contrato arriesga 400 $ → 0")
        check(Trading.size(risk: 450, stopPoints: 10.1, instrument: nq)?.stopTicks == 41, "el stop se redondea al tick de arriba")
        check(Trading.size(risk: 450, stopPoints: 10.1, instrument: nq)?.contracts == 2, "nunca más riesgo del dicho (2 × 205 $)")
        check(Trading.size(risk: 0, stopPoints: 10, instrument: nq) == nil && Trading.size(risk: 10, stopPoints: 0, instrument: nq) == nil, "sin riesgo o sin stop, nada")
        check(Trading.risk(percent: 0.5, of: 50_000) == 250, "0,5 % de 50.000 = 250")
        check(Trading.instruments.first { $0.symbol == "CL" }?.tickValue == 10 && Trading.instruments.first { $0.symbol == "MES" }?.tickValue == 1.25, "valor del tick")

        // Freno (0.24): qué cuenta como entrada
        let combo = { (r: String) in KeyText.combo(r)! }
        check(Trading.isEntry(combo("⇧B")) && Trading.isEntry(combo("⇧S")) && Trading.isEntry(combo("⇧⌥B")) && Trading.isEntry(combo("⇧R")), "comprar, vender, a límite e invertir son entradas")
        check(!Trading.isEntry(combo("⇧X")) && !Trading.isEntry(combo("⇧C")) && !Trading.isEntry(combo("⇧⌥C")), "cerrar, cancelar y centrar el DOM nunca")
        check(!Trading.isEntry(combo("cmd+b")) && !Trading.isEntry(combo("b")) && !Trading.isEntry(combo("⇧⌥R")), "sin ⇧, o con ⌘, no es una entrada")

        // la web: Tradovate solo si la ventana de delante lo nombra
        let web = [Trading.tradovateWeb]
        check(AppRule.allows(web, bundle: "com.apple.Safari", title: "Tradovate Trader"), "Safari con Tradovate delante")
        check(!AppRule.allows(web, bundle: "com.apple.Safari", title: "YouTube") && !AppRule.allows(web, bundle: "com.apple.Safari", title: nil), "Safari con otra pestaña, no")
        check(!AppRule.allows(web, bundle: "com.apple.TextEdit", title: "Tradovate notes"), "fuera de un navegador, no")
        check(AppRule.shows(web, in: "com.google.Chrome") && !AppRule.shows(Trading.tradingView, in: "com.google.Chrome"), "se ve en el navegador; la de TradingView, no")
        check(AppRule.allows(Trading.tradingView, bundle: Trading.tradingView[0], title: nil) && AppRule.allows([], bundle: "x", title: nil), "la app exacta y «todas»")
        check(AppRule.name(Trading.tradovateWeb) == "Tradovate (web)", "nombre de la web")

        // el día de trading empieza a las 18:00 de Nueva York
        let iso = ISO8601DateFormatter()
        let before = iso.date(from: "2026-11-18T17:59:00-05:00")!, after = iso.date(from: "2026-11-18T18:00:00-05:00")!
        check(Trading.tradingDay(before) == "2026-11-18" && Trading.tradingDay(after) == "2026-11-19", "cambio de día a las 18:00 NY: \(Trading.tradingDay(before)) \(Trading.tradingDay(after))")
        check(Trading.nextSession(after: before) == after && Trading.nextSession(after: after) == after.addingTimeInterval(86_400), "próxima sesión")

        // máximo, pausa, cerrar el día
        let on = Trading.GuardSettings(on: true, maxEntries: 2, pauseMinutes: 5)
        let t0 = iso.date(from: "2026-11-18T09:30:00-05:00")!
        guard case .go(let s1) = Trading.check(on, Trading.GuardState(), now: t0), s1.count == 1 else { check(false, "la primera entrada pasa"); exit(1) }
        if case .stop(let why) = Trading.check(on, s1, now: t0.addingTimeInterval(60)) { check(why.contains("4:00"), "pausa: quedan 4:00 → \(why)") } else { check(false, "la pausa frena") }
        guard case .go(let s2) = Trading.check(on, s1, now: t0.addingTimeInterval(301)), s2.count == 2 else { check(false, "pasada la pausa, pasa"); exit(1) }
        if case .stop(let why) = Trading.check(on, s2, now: t0.addingTimeInterval(1_000)) { check(why.contains("2"), "máximo de 2 → \(why)") } else { check(false, "el máximo frena") }
        if case .go(let s3) = Trading.check(on, s2, now: t0.addingTimeInterval(86_400)) { check(s3.count == 1, "al día siguiente se empieza de cero") } else { check(false, "al día siguiente pasa") }
        let closed = Trading.closeDay(s1, now: t0)
        if case .stop = Trading.check(on, closed, now: t0.addingTimeInterval(3_600)) {} else { check(false, "con el día cerrado no pasa") }
        if case .go = Trading.check(on, closed, now: after.addingTimeInterval(60)) {} else { check(false, "el día cerrado se abre a las 18:00 NY") }
        let off = Trading.GuardSettings(on: false, maxEntries: 1, pauseMinutes: 5)
        if case .go(let c) = Trading.check(off, s2, now: t0.addingTimeInterval(400)) { check(c.count == 3, "apagado solo cuenta") } else { check(false, "apagado no frena") }
        check(Trading.today(s2, now: t0.addingTimeInterval(86_400)).count == 0, "lo de hoy de otro día es cero")

        // orden por riesgo (0.24)
        check(KeyText.steps("{orden compra}").first?.order == .buy && KeyText.steps("{order sell}").first?.order == .sell, "{orden compra} / {order sell}")
        check(KeyText.steps("hola\n{orden vende}").map { $0.order?.rawValue ?? $0.text } == ["hola", "sell"], "orden tras texto")
        check(KeyText.preview("{orden compra}").lowercased().contains("riesgo") || KeyText.preview("{orden compra}").lowercased().contains("risk"), "vista previa de la orden")
        for (raw, sym) in [("MNQZ6", "MNQ"), ("MNQZ2026", "MNQ"), ("MNQ1!", "MNQ"), ("CME_MINI:ESH7", "ES"), ("M2KZ6", "M2K"), ("MYMH27", "MYM"), ("CLF7", "CL"), ("MGCG6", "MGC")] {
            check(Trading.instrument(ticketSymbol: raw)?.symbol == sym, "símbolo \(raw) → \(sym): \(Trading.instrument(ticketSymbol: raw)?.symbol ?? "nil")")
        }
        check(Trading.instrument(ticketSymbol: "AAPL") == nil && Trading.instrument(ticketSymbol: "Indices Triad") == nil, "lo que no es un futuro de la lista, nada")
        let pl = Trading.orderPlan(risk: 200, stopPoints: 20, rr: 2, instrument: mnq)
        check(pl == Trading.OrderPlan(contracts: 5, stopTicks: 80, targetTicks: 160, risk: 200), "MNQ 200 $ / 20 pt / 2R: \(String(describing: pl))")
        check(Trading.orderPlan(risk: 200, stopPoints: 20, rr: 0, instrument: mnq)?.targetTicks == 0, "sin objetivo")
        check(Trading.orderPlan(risk: 300, stopPoints: 20, rr: 2, instrument: nq) == nil, "0 contratos: no hay orden")
        check(Trading.ticks("72 ticks") == 72 && Trading.ticks("−120 ticks") == 120 && Trading.ticks("26.714,75") == nil, "leer ticks")
        check(Trading.submitMatches("Comprar 5 MNQZ6 MERCADO", side: .buy, contracts: 5), "botón final correcto")
        check(!Trading.submitMatches("Comprar 1 MNQZ6 MERCADO", side: .buy, contracts: 5), "otra cantidad: no")
        check(!Trading.submitMatches("Vender 5 MNQZ6 MERCADO", side: .buy, contracts: 5), "otro lado: no")
        check(!Trading.submitMatches("Comprar 5 MNQZ6 LIMITADA", side: .buy, contracts: 5), "no a mercado: no")
        check(!Trading.submitMatches("Comprar 15 MNQZ6 MERCADO", side: .buy, contracts: 5), "15 no es 5")
        check(Trading.submitMatches("Sell 3 MNQZ6 MARKET", side: .sell, contracts: 3), "en inglés")

        // la orden dicha (0.24)
        let tc = Trading.tradeCommand
        check(tc("compra con stop de 18") == Trading.TradeCommand(side: .buy, stopPoints: 18), "compra con stop de 18: \(String(describing: tc("compra con stop de 18")))")
        check(tc("Vende stop 12 objetivo 3") == Trading.TradeCommand(side: .sell, stopPoints: 12, rr: 3), "vende stop 12 objetivo 3")
        check(tc("compra con riesgo de 150 y stop de 20") == Trading.TradeCommand(side: .buy, stopPoints: 20, risk: 150), "riesgo y stop")
        check(tc("compra 18 puntos de stop") == Trading.TradeCommand(side: .buy, stopPoints: 18), "el número antes de «stop»")
        check(tc("compra 18") == Trading.TradeCommand(side: .buy, stopPoints: 18), "un número suelto es el stop")
        check(tc("compra con stop de 18 y objetivo 2,5")?.rr == 2.5, "objetivo con coma")
        check(tc("compra con stop de dieciocho") == nil || tc("compra con stop de quince")?.stopPoints == 15, "números en palabra")
        check(tc("Compra.") == Trading.TradeCommand(side: .buy) && tc("vende a mercado") == Trading.TradeCommand(side: .sell), "solo comprar o vender: lo de Ajustes")
        check(tc("buy stop 18 target 2") == Trading.TradeCommand(side: .buy, stopPoints: 18, rr: 2), "en inglés")
        check(tc("compra pan") == nil && tc("compra pan y leche") == nil && tc("vende la moto") == nil, "frases normales: se escriben")
        check(tc("he comprado 5") == nil && tc("quiero comprar") == nil, "si no empieza por comprar o vender, nada")
        check(tc("compra con stop de 0") == nil && tc("compra objetivo 50") == nil && tc("compra riesgo 5") == nil, "cifras imposibles: nada")
        let applied = Trading.applying(Trading.TradeCommand(side: .buy, stopPoints: 18, rr: 3), to: Trading.OrderSettings(risk: 200, stopPoints: 20, rr: 2, sendAlone: false))
        check(applied == Trading.OrderSettings(risk: 200, stopPoints: 18, rr: 3, sendAlone: false), "lo dicho cambia solo esa orden")
        check(Trading.orderPlan(risk: 200, stopPoints: 18, rr: 2, instrument: mnq)?.contracts == 5, "200 $ / 18 pt en MNQ = 5 (36 $ por contrato)")

        // orden armada (0.24)
        let now0 = iso.date(from: "2026-11-24T09:00:00-05:00")!
        let ao = Trading.armedOrder("abre short arriesgando 500$ si hay un SMT bajista diario y luego un CISD", now: now0)
        check(ao?.side == .sell && ao?.risk == 500 && ao?.conditions == ["smt bajista diario", "cisd"], "la frase de Diego: \(String(describing: ao))")
        check(ao?.expires == Trading.nextSession(after: now0), "dura hasta la próxima sesión")
        check(Trading.armedOrder("compra con riesgo de 300 cuando haya un CISD alcista en 5m", now: now0)?.conditions == ["cisd alcista 5m"], "compra cuando…")
        check(Trading.armedOrder("open long risking 250 if there is a bullish daily SMT then a CISD", now: now0)?.conditions == ["bullish daily smt", "cisd"], "en inglés")
        check(Trading.armedOrder("compra con stop de 18", now: now0) == nil, "sin condición no es armada")
        check(Trading.armedOrder("si llueve no voy", now: now0) == nil && Trading.armedOrder("dime si hay un SMT", now: now0) == nil, "frases normales no")
        // las alertas, en orden
        guard var o = ao else { exit(1) }
        o = Trading.advance(o, alert: "Kemet · CISD bajista 5m · MNQZ6"); check(o.met == 0, "el CISD antes del SMT no cuenta")
        o = Trading.advance(o, alert: "Kemet · SMT bajista 4H · MNQZ6"); check(o.met == 0, "un SMT de 4H no es diario")
        o = Trading.advance(o, alert: "Kemet · SMT alcista 1D · MNQZ6"); check(o.met == 0, "un SMT alcista no es bajista")
        o = Trading.advance(o, alert: "Kemet · SMT bajista 1D · MNQZ6"); check(o.met == 1, "SMT bajista 1D cumple la primera")
        o = Trading.advance(o, alert: "Kemet · CISD alcista 5m · MNQZ6"); check(o.met == 1, "un short no se arma con un CISD alcista")
        o = Trading.advance(o, alert: "NasdaqAle Model+: CISDOT- short entry on MNQ1! 5"); check(o.met == 2 && o.done, "CISD bajista (short) cumple la segunda")
        check(Trading.alertMatches("smt bajista diario", alert: "SMT bajista diario MNQ", side: .sell), "la alerta de prueba")
        check(Trading.alertMatches("smt bearish daily", alert: "Kemet · SMT bajista 1D · MNQ", side: .sell), "sinónimos entre idiomas")

        check(Trading.isDisarm("desarma") && Trading.isDisarm("cancela las órdenes armadas") && !Trading.isDisarm("cancela la reunión"), "desarmar")

        // modo trader (0.25): leer una alerta cualquiera
        let k = Trading.alertInfo("Kemet · SMT bajista 1D · NQ1!")
        check(k.side == .sell && k.kind == "SMT" && k.timeframe == "1D" && k.ticker == "NQ1!" && k.instrument?.symbol == "NQ", "alerta Kemet: \(k)")
        let c = Trading.alertInfo("Kemet · CISD alcista 5m · MNQZ2026")
        check(c.side == .buy && c.kind == "CISD" && c.timeframe == "5m" && c.instrument?.symbol == "MNQ", "CISD alcista con contrato: \(c)")
        let g = Trading.alertInfo("NasdaqAle Model+: CISDOT- short entry on CME_MINI:MES1! 15min")
        check(g.side == .sell && g.kind == "CISD" && g.instrument?.symbol == "MES" && g.timeframe == "15m", "alerta de otro indicador: \(g)")
        let plain = Trading.alertInfo("Esto es un precio que cruza 21500")
        check(plain.side == nil && plain.instrument == nil && plain.title == "Esto es un precio que cruza 21500", "sin dirección ni símbolo (y «es» no es ES): \(plain)")
        check(Trading.alertInfo("SMT bajista y alcista NQ1!").side == nil, "las dos direcciones: no se sabe")
        check(Trading.alertInfo("NQ1! cruza 21500").title == "NQ1! cruza 21500" && Trading.alertInfo("NQ1! cruza 21500").instrument?.symbol == "NQ", "alerta de precio: se lee entera")
        let test = Trading.alertInfo(Trading.testAlert)
        check(test.side == .sell && test.instrument?.symbol == "MNQ", "la alerta de prueba se entiende")

        // contexto de la tarjeta: tamaño con tu riesgo y el Freno
        let os = Trading.OrderSettings(risk: 200, stopPoints: 20, rr: 2, sendAlone: false)
        let gs = Trading.GuardSettings(on: true, maxEntries: 3, pauseMinutes: 0)
        let tDec = Date(timeIntervalSince1970: 1_764_600_000)
        let ctx = Trading.alertContext(test, settings: os, guardSettings: gs, guardState: Trading.GuardState(), now: tDec)
        check(ctx.contains("5 MNQ") && ctx.contains("80 ticks") && ctx.contains("160 ticks") && (ctx.contains("0 de 3") || ctx.contains("0 of 3")), "contexto: \(ctx)")
        let full = Trading.GuardState(day: Trading.tradingDay(tDec), count: 3, last: tDec.addingTimeInterval(-3600))
        let ctxStop = Trading.alertContext(test, settings: os, guardSettings: gs, guardState: full, now: tDec)
        check(ctxStop.contains("3"), "con el Freno lleno lo dice: \(ctxStop)")
        let wide = Trading.alertContext(k, settings: Trading.OrderSettings(risk: 100, stopPoints: 20, rr: 2, sendAlone: false), guardSettings: gs, guardState: Trading.GuardState(), now: tDec)
        check(wide.contains("NQ") && !wide.contains("SL"), "riesgo que no cubre un contrato: \(wide)")

        // semi: solo con dirección; la de prueba lo lleva marcado
        let so = Trading.signalOrder(test, now: tDec, test: true)
        check(so?.side == .sell && so?.done == true && so?.test == true && so?.expires == tDec.addingTimeInterval(60), "orden de un toque: \(String(describing: so))")
        check(Trading.signalOrder(plain, now: tDec) == nil, "sin dirección no hay botón de entrar")
        // las órdenes armadas guardadas antes de 0.25 (sin «test») se siguen leyendo
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","side":"sell","conditions":["smt"],"met":0,"created":0,"expires":9999999999,"spoken":"x"}]"#
        let decoded = try? JSONDecoder().decode([Trading.ArmedOrder].self, from: Data(old.utf8))
        check(decoded?.first?.test == nil && decoded?.count == 1, "órdenes armadas antiguas")

        if failures > 0 { print("TRADING_FAIL \(failures)"); exit(1) }
        print("TRADING_OK")
    }
}
