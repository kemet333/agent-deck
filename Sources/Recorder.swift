import Foundation

/// Grabar las operaciones (0.27, Diego 02/12/2026): «que Agent Bar grabe las operaciones en directo cuando las abras, y
/// cuando las cierre las suba solas al journal de Kemet y el journal las analice en automático».
///
/// Aquí solo la lógica, sin AppKit ni ScreenCaptureKit, para probarla: leer la tabla de Posiciones del gestor de cuentas
/// de TradingView (como sale por Accesibilidad), saber cuándo se abre y se cierra una operación, elegir los fotogramas
/// clave y preparar lo que se sube. La grabación y la subida de verdad están en RecorderLive.swift.
enum Recorder {
    enum Side: String, Codable, Equatable { case long, short }

    /// Una fila de la pestaña Posiciones.
    struct Position: Equatable {
        var symbol: String
        var side: Side
        var quantity: Double
        var avgPrice: Double
        var pnl: Double?
    }

    // MARK: la tabla de Posiciones

    /// Un nodo del árbol de Accesibilidad reducido a lo que hace falta: su rol, sus clases del DOM, su texto propio y sus hijos.
    struct Node: Equatable {
        var role: String = ""
        var classes: String = ""
        var text: String = ""
        var children: [Node] = []
        /// Todo el texto del nodo y sus descendientes, en orden.
        var allText: [String] { (text.isEmpty ? [] : [text]) + children.flatMap(\.allText) }
        var joined: String { allText.joined(separator: " ").trimmingCharacters(in: .whitespaces) }
    }

    enum Column: CaseIterable { case symbol, side, quantity, avgPrice, pnl }
    /// Las cabeceras de TradingView en español y en inglés (por orden de prioridad: «Precio medio» antes que «P&L»).
    static func column(_ header: String) -> Column? {
        let h = header.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        if h.isEmpty { return nil }
        if ["simbolo", "symbol", "instrumento", "instrument", "contrato", "contract"].contains(where: h.hasPrefix) { return .symbol }
        if ["lado", "side", "direccion", "direction"].contains(where: h.hasPrefix) { return .side }
        if ["precio medio", "precio promedio", "precio de entrada", "precio medio de ejecucion", "avg", "average", "entry price", "precio prom"].contains(where: h.contains) { return .avgPrice }
        if ["p&l", "pyg", "p y g", "ganancia", "perdida", "profit", "unrealized", "no realizad", "beneficio"].contains(where: h.contains) { return .pnl }
        if ["cant", "qty", "quantity", "tamano", "size", "contratos", "posicion", "position"].contains(where: h.hasPrefix) { return .quantity }
        return nil
    }

    static func side(_ raw: String) -> Side? {
        let s = raw.lowercased().folding(options: .diacriticInsensitive, locale: nil).trimmingCharacters(in: .whitespaces)
        if ["comprar", "compra", "buy", "long", "largo", "larga"].contains(where: s.hasPrefix) { return .long }
        if ["vender", "venta", "sell", "short", "corto", "corta"].contains(where: s.hasPrefix) { return .short }
        return nil
    }

    /// «−12,50 USD», «-$12.50», «(12.50)», «+1.234,00 $» → número con signo.
    static func money(_ raw: String) -> Double? {
        var s = raw.replacingOccurrences(of: "\u{2212}", with: "-").trimmingCharacters(in: .whitespaces)
        var negative = false
        if s.hasPrefix("("), s.hasSuffix(")") { negative = true; s = String(s.dropFirst().dropLast()) }
        s = s.filter { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" || $0 == "+" || $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }
            .trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("-") { negative.toggle(); s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
        guard let v = Copilot.price(s.trimmingCharacters(in: .whitespaces)) else { return nil }
        return negative ? -v : v
    }

    /// Encuentra la tabla de Posiciones: el nodo cuyos hijos son cabeceras (símbolo, lado o cantidad, y precio) y las filas
    /// hermanas con el mismo número de celdas. Devuelve nil si no se ve la tabla (gestor de cuentas cerrado u otra
    /// pestaña) y [] si se ve vacía: «sin posiciones» y «no lo sé» no son lo mismo.
    static func positions(in root: Node) -> [Position]? {
        // TradingView (2026): la tabla es «ka-table … positions»; vacía no pinta cabeceras, solo una fila «emptyStateRow»
        // («Aún no hay nada que mostrar»). Eso es «sin posiciones», no «no lo sé»: si no, nunca se cerraría nada.
        if let t = find(root, where: { $0.classes.contains("ka-table") && $0.classes.split(separator: " ").contains("positions") }),
           t.children.contains(where: { $0.classes.contains("emptyStateRow") }),
           !t.children.contains(where: { $0.role == "AXRow" && !$0.classes.contains("emptyStateRow") }) {
            return []
        }
        guard let (header, columns, rows) = table(in: root) else { return nil }
        _ = header
        var out: [Position] = []
        for cells in rows {
            func cell(_ c: Column) -> String? { columns[c].flatMap { $0 < cells.count ? cells[$0] : nil } }
            guard let symbol = cell(.symbol)?.split(separator: " ").first.map(String.init), !symbol.isEmpty,
                  var qty = cell(.quantity).flatMap(money), qty != 0,
                  let avg = cell(.avgPrice).flatMap(money), avg > 0 else { continue }
            var side = cell(.side).flatMap(Recorder.side)
            if side == nil { side = qty < 0 ? .short : .long }
            qty = abs(qty)
            out.append(Position(symbol: symbol, side: side!, quantity: qty, avgPrice: avg, pnl: cell(.pnl).flatMap(money)))
        }
        return out
    }

    static func find(_ n: Node, where ok: (Node) -> Bool) -> Node? {
        if ok(n) { return n }
        for c in n.children { if let f = find(c, where: ok) { return f } }
        return nil
    }

    private static func table(in root: Node) -> (Node, [Column: Int], [[String]])? {
        // primero, la fila de cabeceras (y sus antepasados, del más cercano al más lejano)
        var found: (Node, [Column: Int], [Node])?
        func visit(_ n: Node, path: [Node]) {
            guard found == nil else { return }
            if n.children.count >= 3 {
                var cols: [Column: Int] = [:]
                for (i, c) in n.children.enumerated() { if let col = column(c.joined), cols[col] == nil { cols[col] = i } }
                if cols[.symbol] != nil, cols[.avgPrice] != nil, cols[.side] != nil || cols[.quantity] != nil {
                    found = (n, cols, path.reversed())
                    return
                }
            }
            for c in n.children { visit(c, path: path + [n]) }
        }
        visit(root, path: [])
        guard let (header, cols, ancestors) = found else { return nil }
        // filas: nodos con el mismo rol y casi las mismas celdas, cerca de la cabecera. Si la cabecera va en su propio grupo
        // (thead/tbody), se sube un nivel y se buscan en el grupo de al lado.
        let width = header.children.count
        func rows(_ n: Node, depth: Int) -> [Node] {
            guard depth <= 3 else { return [] }
            if n != header, n.role == header.role, abs(n.children.count - width) <= 1, depth > 0 { return [n] }
            return n.children.flatMap { rows($0, depth: depth + 1) }
        }
        for ancestor in ancestors.prefix(3) {
            let found = rows(ancestor, depth: 0)
            if !found.isEmpty { return (header, cols, found.map { $0.children.map(\.joined) }) }
        }
        return (header, cols, [])
    }

    // MARK: abrir y cerrar

    /// Una operación: de cuando aparece la posición a cuando desaparece.
    struct Trade: Equatable, Codable {
        var clientId: String
        var symbol: String
        var side: Side
        var quantity: Double
        var maxQuantity: Double
        var entryPrice: Double
        var exitPrice: Double?
        var pnl: Double?
        var openedAt: Date
        var closedAt: Date?
    }

    enum Event: Equatable { case opened(Trade), changed(Trade), closed(Trade) }

    /// La memoria del vigilante. Una posición que desaparece tiene que faltar en dos lecturas seguidas (un parpadeo del
    /// panel no cierra nada), y una tabla que no se ve no cierra nada: solo dice «no lo sé».
    struct Tracker {
        var open: [String: Trade] = [:]
        var missing: [String: Int] = [:]
        var lastPrice: [String: Double] = [:]
        static let missesToClose = 2

        static func key(_ symbol: String) -> String { symbol.uppercased() }

        mutating func observe(_ positions: [Position]?, at now: Date, price: (symbol: String, value: Double)? = nil, newId: () -> String = { UUID().uuidString }) -> [Event] {
            if let p = price { lastPrice[Self.key(p.symbol)] = p.value }
            guard let positions else { return [] }
            var events: [Event] = []
            var seen = Set<String>()
            for p in positions {
                let k = Self.key(p.symbol)
                seen.insert(k); missing[k] = nil
                if var t = open[k] {
                    if t.side != p.side {           // dio la vuelta: se cierra una y se abre otra
                        events.append(.closed(close(t, at: now)))
                        let n = Trade(clientId: newId(), symbol: p.symbol, side: p.side, quantity: p.quantity, maxQuantity: p.quantity, entryPrice: p.avgPrice, pnl: p.pnl, openedAt: now)
                        open[k] = n; events.append(.opened(n)); continue
                    }
                    let changed = t.quantity != p.quantity || t.entryPrice != p.avgPrice
                    t.quantity = p.quantity; t.maxQuantity = max(t.maxQuantity, p.quantity); t.entryPrice = p.avgPrice
                    if let pnl = p.pnl { t.pnl = pnl }
                    open[k] = t
                    if changed { events.append(.changed(t)) }
                } else {
                    let t = Trade(clientId: newId(), symbol: p.symbol, side: p.side, quantity: p.quantity, maxQuantity: p.quantity, entryPrice: p.avgPrice, pnl: p.pnl, openedAt: now)
                    open[k] = t; events.append(.opened(t))
                }
            }
            for (k, t) in open where !seen.contains(k) {
                let misses = (missing[k] ?? 0) + 1
                missing[k] = misses
                if misses >= Self.missesToClose { open[k] = nil; missing[k] = nil; events.append(.closed(close(t, at: now))) }
            }
            return events
        }

        /// La salida: el P&L de la última lectura cuenta los puntos (P&L / tamaño / valor del punto); si no hay, el último
        /// precio de la cabecera. El journal la corrige con las ejecuciones del bróker cuando las tiene.
        func close(_ t: Trade, at now: Date) -> Trade {
            var c = t
            c.closedAt = now
            c.quantity = t.maxQuantity
            if let pnl = t.pnl, let inst = Trading.instrument(ticketSymbol: t.symbol), t.maxQuantity > 0 {
                let points = pnl / (t.maxQuantity * inst.pointValue)
                c.exitPrice = round4(t.side == .long ? t.entryPrice + points : t.entryPrice - points)
            } else if let p = lastPrice[Self.key(t.symbol)] {
                c.exitPrice = p
                if let inst = Trading.instrument(ticketSymbol: t.symbol) {
                    c.pnl = (t.side == .long ? p - t.entryPrice : t.entryPrice - p) * t.maxQuantity * inst.pointValue
                }
            }
            return c
        }
    }
    static func round4(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }

    // MARK: fotogramas clave

    struct Moment: Equatable { var at: Date; var label: String }
    /// Lo que se manda al modelo: antes de entrar, la entrada, el peor y el mejor momento dentro, unos cuantos
    /// intermedios, la salida y lo que pasó después. Nunca más de `max`, en orden, sin dos casi iguales.
    static func keyframes(recordStart: Date, open: Date, close: Date, recordEnd: Date, prices: [(Date, Double)], side: Side, entry: Double, max: Int = 12) -> [Moment] {
        var out: [Moment] = []
        let before = Swift.max(recordStart.addingTimeInterval(1), open.addingTimeInterval(-25))
        if before < open { out.append(Moment(at: before, label: "Before entry")) }
        out.append(Moment(at: open.addingTimeInterval(1), label: "Entry"))
        let inside = prices.filter { $0.0 > open && $0.0 < close }
        let pnl: (Double) -> Double = { side == .long ? $0 - entry : entry - $0 }
        if let worst = inside.min(by: { pnl($0.1) < pnl($1.1) }), pnl(worst.1) < 0 { out.append(Moment(at: worst.0, label: "Most heat")) }
        if let best = inside.max(by: { pnl($0.1) < pnl($1.1) }), pnl(best.1) > 0 { out.append(Moment(at: best.0, label: "Best price")) }
        let fixed = out.count + 3
        let spare = Swift.max(0, max - fixed)
        let span = close.timeIntervalSince(open)
        if spare > 0, span > 30 {
            let n = Swift.min(spare, Int(span / 20))
            for i in 1...Swift.max(1, n) where n > 0 { out.append(Moment(at: open.addingTimeInterval(span * Double(i) / Double(n + 1)), label: "In the trade")) }
        }
        out.append(Moment(at: close.addingTimeInterval(-1), label: "Before exit"))
        out.append(Moment(at: close.addingTimeInterval(1), label: "Exit"))
        let after = Swift.min(recordEnd.addingTimeInterval(-0.5), close.addingTimeInterval(12))
        if after > close.addingTimeInterval(2) { out.append(Moment(at: after, label: "After exit")) }
        // en orden, dentro de la grabación, sin dos a menos de 2 s (gana la etiqueta con más sentido: la primera puesta)
        var kept: [Moment] = []
        for m in out.sorted(by: { $0.at < $1.at }) where m.at >= recordStart && m.at <= recordEnd {
            if let last = kept.last, m.at.timeIntervalSince(last.at) < 2 {
                if ["Entry", "Exit", "Most heat", "Best price"].contains(m.label), !["Entry", "Exit"].contains(last.label) { kept[kept.count - 1] = m }
                continue
            }
            kept.append(m)
        }
        if kept.count > max {   // sobran intermedios: se quitan primero
            while kept.count > max, let i = kept.lastIndex(where: { $0.label == "In the trade" }) { kept.remove(at: i) }
            kept = Array(kept.prefix(max))
        }
        return kept
    }

    // MARK: lo que se sube

    static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()

    struct Meta: Encodable, Equatable {
        struct Frame: Encodable, Equatable { var at: String; var label: String }
        var clientId: String
        var symbol: String
        var direction: String
        var quantity: Double
        var entryPrice: Double
        var exitPrice: Double?
        var pnl: Double?
        var openedAt: String
        var closedAt: String
        var recordStartedAt: String
        var broker: String?
        var frames: [Frame]
    }
    static func meta(_ t: Trade, recordStart: Date, frames: [Moment], broker: String? = "TradingView") -> Meta {
        Meta(clientId: t.clientId, symbol: t.symbol, direction: t.side.rawValue, quantity: t.quantity, entryPrice: t.entryPrice,
             exitPrice: t.exitPrice, pnl: t.pnl.map(round4), openedAt: iso.string(from: t.openedAt), closedAt: iso.string(from: t.closedAt ?? t.openedAt),
             recordStartedAt: iso.string(from: Swift.min(recordStart, t.openedAt)), broker: broker,
             frames: frames.map { Meta.Frame(at: iso.string(from: $0.at), label: $0.label) })
    }

    /// El cuerpo multipart de la subida: `meta` (JSON) y un `frame` JPEG por fotograma, en orden.
    static func multipart(meta: Data, frames: [Data], boundary: String) -> Data {
        var body = Data()
        func line(_ s: String) { body.append(Data((s + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"meta\"")
        line("Content-Type: application/json")
        line("")
        body.append(meta); line("")
        for (i, f) in frames.enumerated() {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"frame\"; filename=\"frame-\(i + 1).jpg\"")
            line("Content-Type: image/jpeg")
            line("")
            body.append(f); line("")
        }
        line("--\(boundary)--")
        return body
    }

    /// El ticket de subida que da Kemet a cambio de la clave del miembro.
    struct Ticket: Decodable, Equatable { var journalUrl: String; var token: String; var expiresAt: Double }

    // MARK: el búfer circular

    /// Los trozos de vídeo de 10 s que se guardan: sin operación, solo los últimos `preroll` segundos; con una abierta,
    /// todo desde `preroll` antes de la entrada.
    struct Segment: Equatable { var file: String; var start: Date; var end: Date }
    static func keep(_ segments: [Segment], now: Date, preroll: TimeInterval, holdFrom: Date?) -> (keep: [Segment], drop: [Segment]) {
        let from = holdFrom.map { $0.addingTimeInterval(-preroll) } ?? now.addingTimeInterval(-preroll)
        var keep: [Segment] = [], drop: [Segment] = []
        for s in segments { if s.end >= from { keep.append(s) } else { drop.append(s) } }
        return (keep, drop)
    }

    /// Nombre del vídeo en el Mac: «2026-12-02 15.31 MNQZ2026 long».
    static func fileName(_ t: Trade, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm"; f.timeZone = timeZone
        return "\(f.string(from: t.openedAt)) \(t.symbol.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")) \(t.side.rawValue)"
    }
}
