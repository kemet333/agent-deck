import Foundation

/// Copiloto de Kemet (0.26, fase 1, Diego 01/12/2026): al lado de TradingView, el mapa de gamma de tu mercado en
/// puntos del futuro y las noticias de alto impacto, con avisos solo cuando importa. Contexto, no señales: no dice
/// compra ni vende y no toca ninguna orden. Los datos son de Kemet Intelligence (gamma de las cadenas de opciones con
/// retraso, de CBOE o de Yahoo; calendario oficial con el dato publicado) y el precio, el de tu propio TradingView.
/// Aquí solo la lógica pura; lo vivo (red, Accesibilidad, ventana) está en CopilotLive.swift.
enum Copilot {
    // MARK: el feed (lo que sirve kemet-capital.com/api/agentbar/feed)
    struct Feed: Decodable, Equatable {
        var generatedAt: String? = nil
        var markets: [String: Market] = [:]
        var releases: [Release] = []
        var stale: Bool? = nil
        enum CodingKeys: String, CodingKey { case generatedAt = "generated_at", markets, releases, stale }
    }
    struct Band: Decodable, Equatable { var low: Double; var high: Double }
    struct Strike: Decodable, Equatable { var level: Double; var net: Double }
    struct Market: Decodable, Equatable {
        var code: String
        var regime: String? = nil
        var flip: Double? = nil
        var callWall: Double? = nil
        var putWall: Double? = nil
        var zeroDte: Double? = nil
        var straddle: Band? = nil
        var strikes: [Strike] = []
        var computedAt: String? = nil
        var provider: String? = nil
        enum CodingKeys: String, CodingKey {
            case code, regime, flip, straddle, strikes, provider
            case callWall = "call_wall", putWall = "put_wall", zeroDte = "zero_dte", computedAt = "computed_at"
        }
        init(code: String, regime: String? = nil, flip: Double? = nil, callWall: Double? = nil, putWall: Double? = nil, zeroDte: Double? = nil,
             straddle: Band? = nil, strikes: [Strike] = [], computedAt: String? = nil) {
            self.code = code; self.regime = regime; self.flip = flip; self.callWall = callWall; self.putWall = putWall
            self.zeroDte = zeroDte; self.straddle = straddle; self.strikes = strikes; self.computedAt = computedAt
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            code = try c.decode(String.self, forKey: .code)
            regime = try c.decodeIfPresent(String.self, forKey: .regime)
            flip = try c.decodeIfPresent(Double.self, forKey: .flip)
            callWall = try c.decodeIfPresent(Double.self, forKey: .callWall)
            putWall = try c.decodeIfPresent(Double.self, forKey: .putWall)
            zeroDte = try c.decodeIfPresent(Double.self, forKey: .zeroDte)
            straddle = try c.decodeIfPresent(Band.self, forKey: .straddle)
            strikes = try c.decodeIfPresent([Strike].self, forKey: .strikes) ?? []
            computedAt = try c.decodeIfPresent(String.self, forKey: .computedAt)
            provider = try c.decodeIfPresent(String.self, forKey: .provider)
        }
        var positive: Bool? { regime.map { $0.lowercased().hasPrefix("pos") } }
    }
    struct Release: Decodable, Equatable {
        var title: String
        var startsAt: String
        var consensus: String? = nil
        var previous: String? = nil
        var actual: String? = nil
        var tone: String? = nil
        enum CodingKeys: String, CodingKey { case title, consensus, previous, actual, tone; case startsAt = "starts_at" }
        var at: Date? { Copilot.date(startsAt) }
    }

    static func decode(_ data: Data) -> Feed? { try? JSONDecoder().decode(Feed.self, from: data) }

    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    // MARK: el precio de TradingView
    /// «27.477,50», «21,512.25», «6012.25», «68.45»: el último separador con 1 o 2 cifras detrás es el decimal; uno solo
    /// seguido de exactamente 3 cifras es de miles (los futuros de índices siempre enseñan sus decimales).
    static func price(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{2212}", with: "-")
        guard s.range(of: #"^-?\d{1,3}([.,\u{202F}\u{00A0} ]?\d{3})*([.,]\d+)?$|^-?\d+([.,]\d+)?$"#, options: .regularExpression) != nil else { return nil }
        let seps = s.filter { $0 == "." || $0 == "," }
        var clean = s.replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "")
        if let last = clean.lastIndex(where: { $0 == "." || $0 == "," }) {
            let tail = clean.distance(from: clean.index(after: last), to: clean.endIndex)
            let kinds = Set(seps)
            let decimal = kinds.count == 2 || (seps.count == 1 && tail != 3)
            if decimal {
                let head = String(clean[..<last]).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "")
                clean = head + "." + clean[clean.index(after: last)...]
            } else {
                clean = clean.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "")
            }
        }
        return Double(clean)
    }

    struct Tab: Equatable { var symbol: String; var price: Double }
    /// Los textos de la pestaña activa de TradingView, en orden: «MNQZ2026», «▲», «27.477,50», «+1.39%», «/ », «Indices Triad».
    /// El símbolo es el primero que mapea a un futuro conocido; el precio, el primer número que no es un porcentaje.
    static func tab(_ texts: [String]) -> Tab? {
        guard let symbol = texts.first(where: { Trading.instrument(ticketSymbol: $0) != nil }) else { return nil }
        guard let p = texts.lazy.filter({ !$0.contains("%") }).compactMap({ price($0) }).first else { return nil }
        return Tab(symbol: symbol, price: p)
    }

    /// El mapa que corresponde a lo que tienes en el gráfico: MNQ y NQ leen el de NQ; MES y ES, el de ES.
    static func marketCode(for symbol: String) -> String? {
        switch Trading.instrument(ticketSymbol: symbol)?.symbol {
        case "NQ", "MNQ": return "NQ"
        case "ES", "MES": return "ES"
        default: return nil
        }
    }

    /// A partir de qué distancia un nivel está «cerca»: unos 15 puntos de NQ y 4 de ES (aprox. 0,06 % del precio).
    static func near(_ code: String) -> Double { code == "NQ" ? 15 : 4 }

    // MARK: el riel
    enum Kind: String { case callWall, putWall, flip, zeroDte, bandHigh, bandLow, strike }
    struct Level: Equatable {
        var kind: Kind; var value: Double; var label: String
        func distance(from price: Double) -> Double { value - price }
    }
    static func levels(_ m: Market) -> [Level] {
        var out: [Level] = []
        if let v = m.callWall { out.append(Level(kind: .callWall, value: v, label: T.s("Call wall", "Muro calls"))) }
        if let v = m.zeroDte { out.append(Level(kind: .zeroDte, value: v, label: "0DTE")) }
        if let v = m.flip { out.append(Level(kind: .flip, value: v, label: T.s("Pivot", "Pivote"))) }
        if let v = m.putWall { out.append(Level(kind: .putWall, value: v, label: T.s("Put wall", "Muro puts"))) }
        if let b = m.straddle {
            out.append(Level(kind: .bandHigh, value: b.high, label: T.s("Range top", "Techo rango")))
            out.append(Level(kind: .bandLow, value: b.low, label: T.s("Range floor", "Suelo rango")))
        }
        let named = Set(out.map { $0.value })
        for s in m.strikes where !named.contains(where: { abs($0 - s.level) < 0.6 }) {
            out.append(Level(kind: .strike, value: s.level, label: s.net >= 0 ? T.s("Calls", "Calls") : T.s("Puts", "Puts")))
        }
        return out.sorted { $0.value > $1.value }
    }

    /// «Gamma positiva: rango» o «Gamma negativa: se amplía», con el lado del pivote.
    static func regimeLine(_ m: Market, price: Double?) -> String {
        guard let pos = m.positive else { return T.s("Gamma regime unknown", "Régimen de gamma sin dato") }
        var s = pos ? T.s("Positive gamma: ranges", "Gamma positiva: rango") : T.s("Negative gamma: moves extend", "Gamma negativa: se amplía")
        if let p = price, let f = m.flip { s += p >= f ? T.s(", above the pivot", ", sobre el pivote") : T.s(", below the pivot", ", bajo el pivote") }
        return s
    }

    /// «6.080», «27.477,5», «6.012,25» (en inglés «6,080», «27,477.5»): a mano, porque el español de Foundation no
    /// agrupa los números de cuatro cifras en macOS 14.
    static func points(_ v: Double) -> String {
        let q = Int((abs(v) * 4).rounded()), whole = q / 4, frac = q % 4
        var digits = String(whole), grouped = ""
        while digits.count > 3 { grouped = (T.es ? "." : ",") + String(digits.suffix(3)) + grouped; digits = String(digits.dropLast(3)) }
        grouped = digits + grouped
        let dec = ["", "25", "5", "75"][frac]
        return (v < 0 && q > 0 ? "-" : "") + grouped + (dec.isEmpty ? "" : (T.es ? "," : ".") + dec)
    }
    static func signed(_ v: Double) -> String { (v >= 0 ? "+" : "−") + points(abs(v)) }
    /// La distancia en el riel: al cuarto de punto cerca, en puntos enteros lejos (los decimales ahí solo estorban).
    static func gap(_ v: Double) -> String { abs(v) >= 20 ? (v >= 0 ? "+" : "−") + points(abs(v).rounded()) : signed(v) }

    static func minutesAgo(_ iso: String?, now: Date) -> Int? {
        guard let d = date(iso) else { return nil }
        return max(0, Int(now.timeIntervalSince(d) / 60))
    }

    // MARK: avisos
    struct Notice: Equatable { var key: String; var title: String; var detail: String }

    /// Memoria entre lecturas: qué niveles ya avisaron (se rearman al alejarte el doble) y de qué lado del pivote estás.
    struct Memory: Equatable {
        var fired: Set<String> = []
        var flipSide: Bool? = nil
        var releases: Set<String> = []
    }

    /// Avisos de cercanía: muro de calls, muro de puts, strike 0DTE y pivote, una vez por acercamiento; y el cruce
    /// del pivote, con histéresis para que no repita si el precio baila encima.
    static func proximity(_ m: Market, price: Double, memory: inout Memory) -> [Notice] {
        let near = Copilot.near(m.code)
        var out: [Notice] = []
        let pos = m.positive
        func check(_ kind: Kind, _ value: Double?, _ what: String, _ reading: String) {
            guard let v = value else { return }
            let key = m.code + ":" + kind.rawValue + ":" + points(v)
            let d = abs(v - price)
            if d <= near, !memory.fired.contains(key) {
                memory.fired.insert(key)
                out.append(Notice(key: key, title: T.s("\(m.code) \(points(d)) pts from the \(what) \(points(v))", "\(m.code) a \(points(d)) pts del \(what) \(points(v))"), detail: reading))
            } else if d > near * 2 { memory.fired.remove(key) }
        }
        let wallReading = pos == true
            ? T.s("In positive gamma dealers tend to sell into it: it often slows the move.", "En gamma positiva los dealers suelen vender ahí: a menudo frena el movimiento.")
            : T.s("In negative gamma a break can speed up: dealers chase it.", "En gamma negativa una ruptura puede acelerar: los dealers la persiguen.")
        let putReading = pos == true
            ? T.s("In positive gamma dealers tend to buy into it: it often holds.", "En gamma positiva los dealers suelen comprar ahí: a menudo sujeta.")
            : T.s("In negative gamma losing it can speed up the drop.", "En gamma negativa perderlo puede acelerar la caída.")
        check(.callWall, m.callWall, T.s("call wall", "muro de calls"), wallReading)
        check(.putWall, m.putWall, T.s("put wall", "muro de puts"), putReading)
        check(.zeroDte, m.zeroDte, T.s("0DTE strike", "strike 0DTE"), T.s("Today's most loaded strike: price is often pulled to it into the close.", "El strike más cargado de hoy: el precio suele acercarse a él hacia el cierre."))
        if let f = m.flip {
            let h = near / 3
            if memory.flipSide == nil { memory.flipSide = price >= f }
            else if memory.flipSide == true, price < f - h {
                memory.flipSide = false
                out.append(Notice(key: m.code + ":cross:" + points(f), title: T.s("\(m.code) loses the gamma pivot \(points(f))", "\(m.code) pierde el pivote gamma \(points(f))"),
                                  detail: T.s("Below the pivot dealers speed moves up: wider ranges, stops further away.", "Bajo el pivote los dealers aceleran los movimientos: rangos más amplios, stops más lejos.")))
            } else if memory.flipSide == false, price > f + h {
                memory.flipSide = true
                out.append(Notice(key: m.code + ":cross:" + points(f), title: T.s("\(m.code) takes back the gamma pivot \(points(f))", "\(m.code) recupera el pivote gamma \(points(f))"),
                                  detail: T.s("Above the pivot dealers damp moves: ranges usually narrow.", "Sobre el pivote los dealers frenan los movimientos: los rangos suelen estrecharse.")))
            }
        }
        return out
    }

    /// La próxima noticia de alto impacto (o la que acaba de salir hace menos de 2 min).
    static func next(_ releases: [Release], now: Date) -> Release? {
        releases.filter { r in r.at.map { $0 > now.addingTimeInterval(-120) } ?? false }.min { ($0.at ?? .distantFuture) < ($1.at ?? .distantFuture) }
    }

    static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; f.timeZone = .current; return f.string(from: d)
    }
    /// «CPI m/m 14:30 · en 9 min», «… · ahora», «… · mañana», «… · viernes».
    static func countdown(_ r: Release, now: Date) -> String {
        guard let at = r.at else { return r.title }
        let m = Int((at.timeIntervalSince(now) / 60).rounded(.up))
        let when: String
        if m <= 0 { when = T.s("now", "ahora") }
        else if m < 60 { when = T.s("in \(m) min", "en \(m) min") }
        else if Calendar.current.isDate(at, inSameDayAs: now) { when = T.s("in \(m / 60) h \(m % 60) min", "en \(m / 60) h \(m % 60) min") }
        else if let t = Calendar.current.date(byAdding: .day, value: 1, to: now), Calendar.current.isDate(at, inSameDayAs: t) { when = T.s("tomorrow", "mañana") }
        else { let f = DateFormatter(); f.locale = Locale(identifier: T.es ? "es_ES" : "en_US"); f.dateFormat = "EEEE"; when = f.string(from: at) }
        return "\(r.title) \(clock(at)) · \(when)"
    }

    /// A 10 y a 2 minutos de una noticia de alto impacto, y el dato en cuanto se publica (hasta 30 min después).
    static func releaseNotices(_ releases: [Release], now: Date, memory: inout Memory) -> [Notice] {
        var out: [Notice] = []
        for r in releases {
            guard let at = r.at else { continue }
            let left = at.timeIntervalSince(now)
            for (mins, tag) in [(10.0, "t10"), (2.0, "t2")] where left > 0 && left <= mins * 60 {
                let key = r.title + "|" + r.startsAt + "|" + tag
                guard !memory.releases.contains(key) else { continue }
                memory.releases.insert(key)
                if tag == "t10", left <= 120 { memory.releases.insert(r.title + "|" + r.startsAt + "|t2") } // visto ya dentro de los 2 min: un aviso, no dos
                let detail = [r.consensus.map { T.s("Expected \($0)", "Se espera \($0)") }, r.previous.map { T.s("previous \($0)", "anterior \($0)") }].compactMap { $0 }.joined(separator: ", ")
                let when = T.s("At \(clock(at)), in \(Int((left / 60).rounded(.up))) min. ", "A las \(clock(at)), en \(Int((left / 60).rounded(.up))) min. ")
                out.append(Notice(key: key, title: r.title,
                                  detail: when + (detail.isEmpty ? T.s("High impact: spreads widen and moves jump.", "Alto impacto: se abre el spread y el precio salta.") : detail + ".")))
                break
            }
            if let actual = r.actual, left <= 0, left > -30 * 60 {
                let key = r.title + "|" + r.startsAt + "|actual"
                guard !memory.releases.contains(key) else { continue }
                memory.releases.insert(key)
                let vs = r.consensus.map { T.s(" vs \($0) expected", " frente a \($0) esperado") } ?? ""
                // Intelligence ya escribe la lectura («más caliente de lo esperado», «en línea con lo esperado»); en castellano.
                let tone = r.tone.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." } ?? T.s("Just published: spreads stay wide for a minute.", "Recién publicado: el spread tarda un minuto en cerrarse.")
                out.append(Notice(key: key, title: "\(r.title): \(actual)\(vs)", detail: tone))
            }
        }
        return out
    }
}
