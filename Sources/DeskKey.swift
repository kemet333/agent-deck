import Foundation

/// Una tecla del Desk: lo que se ve (label) y lo que se escribe en el chat (text).
struct DeskKey: Codable, Identifiable, Equatable {
    init(id: UUID = UUID(), label: String, text: String, hotkey: Int? = nil, sendEnter: Bool = true, icon: String = "circle", group: String = "mías") {
        self.id = id; self.label = label; self.text = text; self.hotkey = hotkey; self.sendEnter = sendEnter; self.icon = icon; self.group = group
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try c.decode(String.self, forKey: .label)
        text = try c.decode(String.self, forKey: .text)
        hotkey = try c.decodeIfPresent(Int.self, forKey: .hotkey)
        sendEnter = try c.decodeIfPresent(Bool.self, forKey: .sendEnter) ?? true
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "circle"
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? "mías"
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        hold = try c.decodeIfPresent(String.self, forKey: .hold) ?? ""
        team = try c.decodeIfPresent(String.self, forKey: .team) ?? ""
    }
    var id: UUID = UUID()
    var label: String
    var text: String
    /// Atajo global ⌃⌥ + dígito (1…9); nil = sin atajo.
    var hotkey: Int?
    /// Pulsar Intro después de escribir (enviar el mensaje). Casi siempre sí.
    var sendEnter: Bool = true
    /// Símbolo SF del icono (p. ej. "arrow.right.circle").
    var icon: String = "circle"
    /// Grupo en la barra: las teclas del mismo grupo van juntas, separadas por una línea.
    var group: String = "mías"
    /// Solo en estas apps (bundle ids); vacío = en todas (0.16).
    var apps: [String] = []
    /// Lo que escribe al mantenerla pulsada (0.16); vacío = nada.
    var hold: String = ""
    /// El equipo del que viene (0.19); vacío = tuya. Las del equipo se cambian solas cuando su responsable las actualiza.
    var team: String = ""
    func shows(in bundle: String) -> Bool { AppRule.shows(apps, in: bundle) }
}

/// «Solo en estas apps» (0.24): un bundle id, o una web («web:tradovate»), que vale en un navegador cuya ventana de delante
/// la nombra en el título. Así el pack Tradovate solo pulsa con Tradovate delante, aunque se use desde Safari o Chrome.
enum AppRule {
    static let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.brave.Browser",
                                        "com.microsoft.edgemac", "org.mozilla.firefox", "com.operasoftware.Opera", "com.vivaldi.Vivaldi"]
    /// regla → lo que tiene que decir el título de la ventana
    static let sites: [String: String] = ["web:tradovate": "Tradovate"]
    /// ¿Se ve la tecla en la barra con esta app delante? Una web, en cualquier navegador (el título se mira al pulsar).
    static func shows(_ apps: [String], in bundle: String) -> Bool {
        apps.isEmpty || bundle.isEmpty || apps.contains(bundle) || (browsers.contains(bundle) && apps.contains { sites[$0] != nil })
    }
    /// ¿Puede actuar ahora? La app exacta, o un navegador cuya ventana nombra la web.
    static func allows(_ apps: [String], bundle: String, title: String?) -> Bool {
        if apps.isEmpty || apps.contains(bundle) { return true }
        guard browsers.contains(bundle), let t = title?.lowercased(), !t.isEmpty else { return false }
        return apps.contains { r in sites[r].map { t.contains($0.lowercased()) } ?? false }
    }
    static func isSite(_ rule: String) -> Bool { sites[rule] != nil }
    static func name(_ rule: String) -> String? { sites[rule].map { "\($0) (web)" } }
}
