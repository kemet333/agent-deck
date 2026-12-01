import Foundation

/// Copiloto de Kemet (fase 1): feed, precio de la pestaña de TradingView, riel y avisos.
@main
struct CopilotChecks {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FALLA: \(what)") } }

    static func main() {
        UserDefaults.standard.set("es", forKey: "appLanguage")
        // precios de TradingView en cualquier formato
        check(Copilot.price("27.477,50") == 27477.5, "es: 27.477,50")
        check(Copilot.price("21,512.25") == 21512.25, "en: 21,512.25")
        check(Copilot.price("6012.25") == 6012.25 && Copilot.price("68.45") == 68.45 && Copilot.price("2650,1") == 2650.1, "sin miles")
        check(Copilot.price("27.477") == 27477 && Copilot.price("27 477,50") == 27477.5, "miles sin decimales y con espacio")
        check(Copilot.price("+1.39%") == nil && Copilot.price("▲") == nil && Copilot.price("MNQZ2026") == nil && Copilot.price("") == nil, "lo que no es un precio")

        // la pestaña activa (como sale por Accesibilidad)
        let tab = Copilot.tab(["MNQZ2026", "▲", "27.477,50", "+1.39%", "/ ", "Indices Triad"])
        check(tab == Copilot.Tab(symbol: "MNQZ2026", price: 27477.5), "pestaña MNQ: \(String(describing: tab))")
        check(Copilot.tab(["AAPL", "▲", "231,50"]) == nil, "una acción no es un futuro del copiloto")
        check(Copilot.tab(["ES1!", "▼", "+0.30%", "6.012,25"])?.price == 6012.25, "el porcentaje no es el precio")
        check(Copilot.marketCode(for: "MNQZ2026") == "NQ" && Copilot.marketCode(for: "NQ1!") == "NQ" && Copilot.marketCode(for: "MESH2027") == "ES", "MNQ→NQ, MES→ES")
        check(Copilot.marketCode(for: "CL1!") == nil, "CL no tiene mapa de gamma")

        // el feed tal y como lo sirve Kemet
        let json = """
        {"generated_at":"2026-12-02T14:00:00+00:00","markets":{"ES":{"code":"ES","index":"SPX","basis":30,"regime":"positiva","gex_bn":4.2,
        "flip":6010.0,"call_wall":6080.0,"put_wall":5930.0,"zero_dte":6040.0,"zero_dte_share":0.41,
        "straddle":{"low":5997.5,"high":6062.5,"price":32.5,"expiry":"2026-12-02T16:00:00-05:00"},
        "strikes":[{"level":6080.0,"net":900},{"level":6055.0,"net":400},{"level":5930.0,"net":-700}],
        "quote_time":"2026-12-02 08:45:00","computed_at":"2026-12-02T13:50:00+00:00"}},
        "releases":[{"title":"CPI m/m","currency":"USD","starts_at":"2026-12-02T13:30:00+00:00","consensus":"0.3%","previous":"0.2%","actual":"0.4%","surprise":0.1,"tone":"más caliente de lo esperado"},
        {"title":"FOMC Statement","currency":"USD","starts_at":"2026-12-02T19:00:00+00:00","consensus":null,"previous":null,"actual":null}],
        "source":"x","note":"y"}
        """
        guard let feed = Copilot.decode(Data(json.utf8)), let es = feed.markets["ES"] else { check(false, "el feed no se lee"); exit(1) }
        check(es.callWall == 6080 && es.putWall == 5930 && es.flip == 6010 && es.zeroDte == 6040 && es.straddle == Copilot.Band(low: 5997.5, high: 6062.5), "niveles de ES")
        check(feed.releases.count == 2 && feed.releases[0].actual == "0.4%" && feed.releases[1].actual == nil, "noticias")
        check(Copilot.decode(Data("{\"markets\":{},\"releases\":[]}".utf8)) != nil, "un feed vacío también vale")

        // el riel: de arriba abajo, sin repetir el muro como strike
        let lv = Copilot.levels(es)
        check(lv.map(\.value) == lv.map(\.value).sorted(by: >), "riel ordenado de arriba abajo")
        check(lv.filter { $0.value == 6080 }.count == 1 && lv.contains { $0.kind == .strike && $0.value == 6055 && $0.label == "Calls" }, "el muro no sale dos veces; el strike pesado sí")
        check(Copilot.regimeLine(es, price: 6020) == "Gamma positiva: rango, sobre el pivote", Copilot.regimeLine(es, price: 6020))
        check(Copilot.points(27477.5) == "27.477,5" || Copilot.points(27477.5) == "27.477,50", "puntos en español: \(Copilot.points(27477.5))")
        check(Copilot.gap(-438.25) == "−438" && Copilot.gap(8.75) == "+8,75", "distancia: \(Copilot.gap(-438.25)) \(Copilot.gap(8.75))")
        check(Copilot.signed(-6) == "−6" && Copilot.signed(14.25) == "+14,25", "con signo: \(Copilot.signed(-6)) \(Copilot.signed(14.25))")

        // avisos de cercanía: una vez por acercamiento, se rearman al alejarse el doble
        var mem = Copilot.Memory()
        check(Copilot.proximity(es, price: 6020, memory: &mem).isEmpty, "lejos de todo: nada (y apunta el lado del pivote)")
        let n1 = Copilot.proximity(es, price: 6077, memory: &mem)
        check(n1.count == 1 && n1[0].title == "ES a 3 pts del muro de calls 6.080" && n1[0].detail.contains("frena"), "cerca del muro: \(n1.map(\.title))")
        check(Copilot.proximity(es, price: 6078, memory: &mem).isEmpty, "no repite mientras sigue cerca")
        _ = Copilot.proximity(es, price: 6060, memory: &mem) // a 20 pts > 2 × 4: se rearma
        check(Copilot.proximity(es, price: 6079, memory: &mem).count == 1, "vuelve a avisar tras alejarse")
        // cruce del pivote con histéresis
        var m2 = Copilot.Memory()
        _ = Copilot.proximity(es, price: 6030, memory: &m2)
        check(Copilot.proximity(es, price: 6009.5, memory: &m2).allSatisfy { !$0.key.contains("cross") }, "medio punto bajo el pivote no es cruce")
        let cross = Copilot.proximity(es, price: 6008, memory: &m2).filter { $0.key.contains("cross") }
        check(cross.count == 1 && cross[0].title == "ES pierde el pivote gamma 6.010", "cruce hacia abajo: \(cross.map(\.title))")
        check(Copilot.proximity(es, price: 6010.5, memory: &m2).allSatisfy { !$0.key.contains("cross") }, "rebotar encima no repite")
        check(Copilot.proximity(es, price: 6012, memory: &m2).contains { $0.title == "ES recupera el pivote gamma 6.010" }, "recupera")

        // noticias: a 10 y a 2 min, y el dato publicado
        let fomc = Copilot.date("2026-12-02T19:00:00+00:00")!
        var m3 = Copilot.Memory()
        check(Copilot.releaseNotices(feed.releases, now: fomc.addingTimeInterval(-30 * 60), memory: &m3).isEmpty, "a 30 min: nada")
        let t10 = Copilot.releaseNotices(feed.releases, now: fomc.addingTimeInterval(-9 * 60), memory: &m3)
        check(t10.count == 1 && t10[0].title == "FOMC Statement" && t10[0].detail.hasPrefix("A las ") && t10[0].detail.contains("en 9 min."), "a 9 min: \(t10)")
        check(Copilot.releaseNotices(feed.releases, now: fomc.addingTimeInterval(-8 * 60), memory: &m3).isEmpty, "no repite el de 10")
        check(Copilot.releaseNotices(feed.releases, now: fomc.addingTimeInterval(-90), memory: &m3).count == 1, "el de 2 min")
        var m4 = Copilot.Memory()
        check(Copilot.releaseNotices(feed.releases, now: fomc.addingTimeInterval(-60), memory: &m4).count == 1, "visto ya a 1 min: un aviso")
        check(Copilot.releaseNotices(feed.releases, now: fomc.addingTimeInterval(-30), memory: &m4).isEmpty, "…y no dos")
        let cpiAt = Copilot.date("2026-12-02T13:30:00+00:00")!
        var m5 = Copilot.Memory()
        let pub = Copilot.releaseNotices(feed.releases, now: cpiAt.addingTimeInterval(120), memory: &m5)
        check(pub.count == 1 && pub[0].title == "CPI m/m: 0.4% frente a 0.3% esperado" && pub[0].detail == "Más caliente de lo esperado.", "dato publicado: \(pub)")
        var m6 = Copilot.Memory()
        check(Copilot.releaseNotices(feed.releases, now: cpiAt.addingTimeInterval(45 * 60), memory: &m6).isEmpty, "pasada la media hora, nada")
        check(Copilot.next(feed.releases, now: cpiAt.addingTimeInterval(60))?.title == "CPI m/m" && Copilot.next(feed.releases, now: cpiAt.addingTimeInterval(600))?.title == "FOMC Statement", "la próxima")
        check(Copilot.countdown(feed.releases[1], now: fomc.addingTimeInterval(-9 * 60)).hasSuffix("· en 9 min"), Copilot.countdown(feed.releases[1], now: fomc.addingTimeInterval(-9 * 60)))
        let nfp = Copilot.Release(title: "NFP", startsAt: "2026-12-04T13:30:00+00:00")
        check(Copilot.countdown(nfp, now: fomc.addingTimeInterval(-9 * 60)).hasSuffix("· viernes"), Copilot.countdown(nfp, now: fomc.addingTimeInterval(-9 * 60)))
        check(Copilot.minutesAgo(es.computedAt, now: Copilot.date("2026-12-02T14:02:00+00:00")!) == 12, "frescura")

        if failures == 0 { print("COPILOT_OK") } else { print("\(failures) fallos"); exit(1) }
    }
}
