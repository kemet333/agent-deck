import Foundation

/// Grabar las operaciones (0.27): la tabla de Posiciones, abrir y cerrar, fotogramas clave y lo que se sube.
@main
struct RecorderChecks {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FALLA: \(what)") } }
    typealias N = Recorder.Node
    static func cell(_ s: String) -> N { N(role: "AXCell", children: [N(role: "AXStaticText", text: s)]) }
    static func row(_ cells: [String], role: String = "AXRow") -> N { N(role: role, children: cells.map(cell)) }

    static func main() {
        UserDefaults.standard.set("es", forKey: "appLanguage")

        // cabeceras y valores
        check(Recorder.column("Símbolo") == .symbol && Recorder.column("Symbol") == .symbol, "símbolo")
        check(Recorder.column("Lado") == .side && Recorder.column("Side") == .side, "lado")
        check(Recorder.column("Cant.") == .quantity && Recorder.column("Qty") == .quantity, "cantidad")
        check(Recorder.column("Precio medio de ejecución") == .avgPrice && Recorder.column("Avg Fill Price") == .avgPrice, "precio medio")
        check(Recorder.column("Pérdidas y ganancias no realizadas") == .pnl && Recorder.column("Unrealized P&L") == .pnl, "P&L")
        check(Recorder.side("Comprar") == .long && Recorder.side("Sell") == .short && Recorder.side("Corto") == .short && Recorder.side("x") == nil, "lados")
        check(Recorder.money("−12,50 USD") == -12.5 && Recorder.money("-$12.50") == -12.5 && Recorder.money("(12.50)") == -12.5, "pérdidas")
        check(Recorder.money("+1.234,00 $") == 1234 && Recorder.money("42.00 USD") == 42 && Recorder.money("2") == 2 && Recorder.money("") == nil, "ganancias y cantidades")

        // la tabla en dos formas: filas hermanas de la cabecera, y cabecera y cuerpo separados
        let flat = N(role: "AXGroup", classes: "bottom-area", children: [
            N(role: "AXTable", children: [
                row(["Símbolo", "Lado", "Cant.", "Precio medio de ejecución", "Pérdidas y ganancias no realizadas"]),
                row(["MNQZ2026 Micro E-mini Nasdaq", "Comprar", "2", "21.000,25", "+42,00 USD"]),
                row(["MESZ2026", "Vender", "1", "6.012,50", "−12,50 USD"]),
            ]),
        ])
        let p = Recorder.positions(in: flat)
        check(p?.count == 2, "dos posiciones: \(String(describing: p))")
        check(p?.first == Recorder.Position(symbol: "MNQZ2026", side: .long, quantity: 2, avgPrice: 21000.25, pnl: 42), "MNQ larga")
        check(p?.last?.side == .short && p?.last?.pnl == -12.5, "MES corta")
        let split = N(role: "AXGroup", children: [
            N(role: "AXGroup", classes: "thead", children: [row(["Symbol", "Side", "Qty", "Avg Fill Price", "Unrealized P&L"], role: "AXGroup")]),
            N(role: "AXGroup", classes: "tbody", children: [row(["NQZ6", "Sell", "1", "21,512.25", "-$105.00"], role: "AXGroup")]),
        ])
        check(Recorder.positions(in: split) == [Recorder.Position(symbol: "NQZ6", side: .short, quantity: 1, avgPrice: 21512.25, pnl: -105)], "cabecera y cuerpo separados")
        let empty = N(role: "AXTable", children: [row(["Símbolo", "Lado", "Cant.", "Precio medio"])])
        check(Recorder.positions(in: empty) == [], "tabla vacía = sin posiciones")
        check(Recorder.positions(in: N(role: "AXGroup", children: [row(["Abrir panel"])])) == nil, "sin tabla = no lo sé")
        let signed = N(role: "AXTable", children: [row(["Symbol", "Qty", "Avg Price"]), row(["ESZ6", "-3", "6012.25"])])
        check(Recorder.positions(in: signed)?.first?.side == .short && Recorder.positions(in: signed)?.first?.quantity == 3, "cantidad con signo sin columna de lado")

        // la tabla vacía de verdad (TradingView 02/12/2026): sin cabeceras, solo la fila de estado vacío
        let tvEmpty = N(role: "AXGroup", classes: "accountManager-iTHvOVQj", children: [
            N(role: "AXTable", classes: "ka-table table-YlsMFxk3 positions", children: [
                N(role: "AXRow", classes: "emptyStateRow-YlsMFxk3", children: [cell("Aún no hay nada que mostrar. La actividad de su cuenta aparecerá aquí.")]),
                N(role: "AXColumn", children: [cell("Aún no hay nada que mostrar.")]),
            ]),
        ])
        check(Recorder.positions(in: tvEmpty) == [], "tabla real vacía = sin posiciones, no «no lo sé»")
        let ordersEmpty = N(role: "AXTable", classes: "ka-table orders", children: [N(role: "AXRow", classes: "emptyStateRow-x", children: [cell("Nada")])])
        check(Recorder.positions(in: ordersEmpty) == nil, "la pestaña Órdenes vacía no dice nada de las posiciones")

        // abrir y cerrar
        var ids = 0
        let nextId = { () -> String in ids += 1; return "trade-\(ids)" }
        var tr = Recorder.Tracker()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let long2 = Recorder.Position(symbol: "MNQZ2026", side: .long, quantity: 2, avgPrice: 21000, pnl: 0)
        check(tr.observe([], at: t0, newId: nextId).isEmpty, "sin posiciones, nada")
        let opened = tr.observe([long2], at: t0.addingTimeInterval(1), newId: nextId)
        if case .opened(let t)? = opened.first { check(t.clientId == "trade-1" && t.entryPrice == 21000 && t.quantity == 2, "abre") } else { check(false, "abre: \(opened)") }
        var later = long2; later.pnl = 21
        check(tr.observe([later], at: t0.addingTimeInterval(5), newId: nextId).isEmpty, "el P&L se mueve sin eventos")
        check(tr.observe(nil, at: t0.addingTimeInterval(6), newId: nextId).isEmpty && tr.open.count == 1, "panel cerrado: no cierra")
        check(tr.observe([], at: t0.addingTimeInterval(7), newId: nextId).isEmpty, "un parpadeo no cierra")
        let closed = tr.observe([], at: t0.addingTimeInterval(8), newId: nextId)
        if case .closed(let t)? = closed.first {
            check(t.exitPrice == 21005.25 && t.pnl == 21 && t.closedAt == t0.addingTimeInterval(8), "cierra con la salida del P&L: \(t)")
        } else { check(false, "cierra: \(closed)") }
        check(tr.open.isEmpty, "nada abierto")

        // escalar y dar la vuelta
        var tr2 = Recorder.Tracker()
        _ = tr2.observe([long2], at: t0, newId: nextId)
        var more = long2; more.quantity = 3; more.avgPrice = 21002
        if case .changed(let t)? = tr2.observe([more], at: t0.addingTimeInterval(3), newId: nextId).first { check(t.maxQuantity == 3 && t.entryPrice == 21002, "escala") } else { check(false, "escala") }
        let flip = tr2.observe([Recorder.Position(symbol: "MNQZ2026", side: .short, quantity: 1, avgPrice: 20990, pnl: nil)], at: t0.addingTimeInterval(9), newId: nextId)
        check(flip.count == 2, "la vuelta cierra una y abre otra: \(flip)")

        // sin P&L: la salida es el último precio de la cabecera
        var tr3 = Recorder.Tracker()
        _ = tr3.observe([Recorder.Position(symbol: "ESZ6", side: .short, quantity: 1, avgPrice: 6000, pnl: nil)], at: t0, newId: nextId)
        _ = tr3.observe([], at: t0.addingTimeInterval(1), price: ("ESZ6", 5990), newId: nextId)
        if case .closed(let t)? = tr3.observe([], at: t0.addingTimeInterval(2), newId: nextId).first { check(t.exitPrice == 5990 && t.pnl == 500, "salida por precio: \(t)") } else { check(false, "salida por precio") }

        // fotogramas
        let open = t0.addingTimeInterval(30), close = t0.addingTimeInterval(30 + 300)
        let prices: [(Date, Double)] = (0..<300).map { (open.addingTimeInterval(Double($0)), 21000 + (Double($0) < 60 ? -Double($0) / 10 : Double($0 - 60) / 10)) }
        let k = Recorder.keyframes(recordStart: t0, open: open, close: close, recordEnd: close.addingTimeInterval(15), prices: prices, side: .long, entry: 21000)
        check(k.count <= 12 && k.count >= 7, "entre 7 y 12 fotogramas: \(k.count)")
        check(k.map(\.at) == k.map(\.at).sorted(), "en orden")
        check(k.first?.label == "Before entry" && k.contains { $0.label == "Entry" } && k.contains { $0.label == "Exit" } && k.last?.label == "After exit", "antes, entrada, salida, después: \(k.map(\.label))")
        check(k.contains { $0.label == "Most heat" } && k.contains { $0.label == "Best price" }, "peor y mejor momento")
        let quick = Recorder.keyframes(recordStart: open, open: open, close: open.addingTimeInterval(4), recordEnd: open.addingTimeInterval(5), prices: [], side: .short, entry: 1)
        check(quick.count >= 2 && quick.count <= 4, "una operación de 4 s: \(quick.map(\.label))")

        // lo que se sube
        var trade = Recorder.Trade(clientId: "trade-abc12345", symbol: "MNQZ2026", side: .long, quantity: 2, maxQuantity: 2, entryPrice: 21000, exitPrice: 21010.5, pnl: 42.000001, openedAt: open, closedAt: close)
        let meta = Recorder.meta(trade, recordStart: t0, frames: [Recorder.Moment(at: open, label: "Entry")])
        check(meta.direction == "long" && meta.pnl == 42 && meta.frames.count == 1 && meta.recordStartedAt < meta.openedAt, "meta")
        let json = String(data: try! JSONEncoder().encode(meta), encoding: .utf8)!
        check(json.contains("\"clientId\":\"trade-abc12345\"") && json.contains("\"openedAt\":\"2027-01-15T08:00:30.000Z\""), "JSON: \(json)")
        trade.closedAt = nil
        check(Recorder.meta(trade, recordStart: close, frames: []).recordStartedAt == Recorder.iso.string(from: open), "la grabación nunca empieza después de la entrada")
        let body = String(decoding: Recorder.multipart(meta: Data("{}".utf8), frames: [Data([0xff, 0xd8]), Data([0xff])], boundary: "B"), as: UTF8.self)
        check(body.hasPrefix("--B\r\nContent-Disposition: form-data; name=\"meta\"") && body.components(separatedBy: "name=\"frame\"").count == 3 && body.hasSuffix("--B--\r\n"), "multipart")
        let ticket = try? JSONDecoder().decode(Recorder.Ticket.self, from: Data(#"{"journalUrl":"https://journal.x/","token":"a.b","expiresAt":1}"#.utf8))
        check(ticket?.token == "a.b", "ticket")

        // búfer circular
        let segs = (0..<6).map { Recorder.Segment(file: "s\($0)", start: t0.addingTimeInterval(Double($0 * 10)), end: t0.addingTimeInterval(Double($0 * 10 + 10))) }
        let idle = Recorder.keep(segs, now: t0.addingTimeInterval(60), preroll: 30, holdFrom: nil)
        check(idle.keep.map(\.file) == ["s2", "s3", "s4", "s5"] && idle.drop.count == 2, "sin operación, los últimos 30 s: \(idle.keep.map(\.file))")
        let hold = Recorder.keep(segs, now: t0.addingTimeInterval(60), preroll: 30, holdFrom: t0.addingTimeInterval(35))
        check(hold.keep.first?.file == "s0", "con operación, desde 30 s antes de entrar")
        check(Recorder.fileName(trade, timeZone: TimeZone(identifier: "Europe/Madrid")!) == "2027-01-15 09.00 MNQZ2026 long", "nombre: \(Recorder.fileName(trade, timeZone: TimeZone(identifier: "Europe/Madrid")!))")

        print(failures == 0 ? "Recorder: todo bien" : "Recorder: \(failures) fallos")
        exit(failures == 0 ? 0 : 1)
    }
}
