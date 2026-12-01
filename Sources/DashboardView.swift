import AppKit
import ServiceManagement
import SwiftUI

/// El panel de Agent Bar: lo que abre el engranaje de la barra. Barra lateral + paneles en cristal, como los
/// Ajustes del Sistema. No inventa ajustes: cada control usa el mismo almacenamiento y la misma acción que el
/// menú de siempre (UserDefaults, keys.json, preferencias de voz, ganchos de Claude Code, piloto).

/// Lo que solo sabe hacer el AppDelegate (ventanas, diálogos de confirmación, salir).
struct DashboardActions {
    var connectClaude: () -> Void = {}
    var removeClaudeAlerts: () -> Void = {}
    var openVoice: () -> Void = {}
    var openFlows: () -> Void = {}
    var pauseFlow: () -> Void = {}
    var openTutorial: () -> Void = {}
    var openTrader: () -> Void = {}
    var openAccessibility: () -> Void = {}
    var offerPack: (KeyPack) -> Void = { _ in }
    var shareKeys: () -> Void = {}
    var morePacks: () -> Void = {}
    var toggleBar: () -> Void = {}
    var moveToApplications: () -> Void = {}
    var quit: () -> Void = {}
    var relaunch: () -> Void = {}
}

enum DashPane: String, CaseIterable, Identifiable {
    case general, keys, voice, alerts, trading, packs, team, appearance, doctor, pro, about
    var id: String { rawValue }
    static let showNotification = Notification.Name("AgentBarShowPane")
    var title: String {
        switch self {
        case .general: return T.s("General", "General")
        case .keys: return T.s("Keys", "Teclas")
        case .voice: return T.s("Voice", "Voz")
        case .alerts: return T.s("Alerts & Autopilot", "Avisos y Autopilot")
        case .packs: return T.s("Key packs", "Packs de teclas")
        case .team: return T.s("Team", "Equipo")
        case .trading: return "Trading"
        case .appearance: return T.s("Appearance", "Aspecto")
        case .doctor: return T.s("Diagnostics", "Diagnóstico")
        case .pro: return "Agent Bar Pro"
        case .about: return T.s("About", "Acerca de")
        }
    }
    var subtitle: String {
        switch self {
        case .general: return T.s("Startup, permissions and shortcuts.", "Inicio, permisos y atajos.")
        case .keys: return T.s("What each key types into the chat.", "Lo que escribe cada tecla en el chat.")
        case .voice: return T.s("Hold Fn, speak, release.", "Mantén Fn, habla y suelta.")
        case .alerts: return T.s("Know when your agent is done, and let it keep going.", "Entérate cuando tu agente termine y deja que siga solo.")
        case .packs: return T.s("Ready-made keys for the tools you use.", "Teclas listas para las herramientas que usas.")
        case .team: return T.s("The same keys and words for everyone on your team.", "Las mismas teclas y palabras para todo tu equipo.")
        case .trading: return T.s("Execute in TradingView or Tradovate with one key: mechanical, not impulsive.", "Ejecuta en TradingView o Tradovate con una tecla: mecánico, no impulsivo.")
        case .appearance: return T.s("How the bar looks and where it lives.", "Cómo se ve la barra y dónde vive.")
        case .doctor: return T.s("Everything Agent Bar needs, checked, with the fix.", "Todo lo que necesita Agent Bar, comprobado y con su arreglo.")
        case .pro: return T.s("Your agents keep working without you. €49, once.", "Tus agentes siguen trabajando sin ti. 49 €, una vez.")
        case .about: return T.s("Agent Bar, made by PROMPTED.", "Agent Bar, hecho por PROMPTED.")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .keys: return "keyboard.fill"
        case .voice: return "waveform"
        case .alerts: return "bell.badge.fill"
        case .packs: return "square.stack.3d.up.fill"
        case .team: return "person.2.fill"
        case .trading: return "chart.line.uptrend.xyaxis"
        case .appearance: return "paintbrush.fill"
        case .doctor: return "stethoscope"
        case .pro: return "seal.fill"
        case .about: return "info.circle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .general: return Color(hex: 0x8e8e93)
        case .keys: return Dash.accent
        case .voice: return Color(hex: 0xff375f)
        case .alerts: return Color(hex: 0xff9f0a)
        case .packs: return Color(hex: 0x5e5ce6)
        case .team: return Color(hex: 0x64d2ff)
        case .trading: return Color(hex: 0x32d74b)
        case .appearance: return Color(hex: 0x0a84ff)
        case .doctor: return Color(hex: 0x30d158)
        case .pro: return Dash.accent
        case .about: return Color(hex: 0x30b0c7)
        }
    }
}

enum Dash {
    static let accent = Color(hex: 0xff5b1f)
    static let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
}

// MARK: - Piezas

/// Icono de sección como en los Ajustes del Sistema: símbolo blanco sobre un cuadrado de color.
struct DashIcon: View {
    let symbol: String; let tint: Color; var size: CGFloat = 22
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(LinearGradient(colors: [tint.opacity(0.95), tint], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
    }
}

/// Un grupo de filas en cristal, con título y nota al pie.
struct DashSection<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4) }
            VStack(spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.ultraThinMaterial))
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.025)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            if let footer { Text(footer).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// Una fila: título, explicación opcional y el control a la derecha.
struct DashRow<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var divider = true
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                if let symbol { Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 20) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13))
                    if let detail, !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 16)
                trailing
            }.padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 40)
            if divider { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 14) }
        }
    }
}

struct DashToggle: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var divider = true
    var body: some View {
        DashRow(title: title, detail: detail, divider: divider) { Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }
}

/// Un estado de un vistazo: punto verde o ámbar y una palabra.
struct DashStatus: View {
    let ok: Bool; let text: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? Color(hex: 0x30d158) : Color(hex: 0xff9f0a)).frame(width: 7, height: 7)
                .shadow(color: (ok ? Color(hex: 0x30d158) : Color(hex: 0xff9f0a)).opacity(0.6), radius: 3)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

struct Shortcut: View {
    let keys: String
    var body: some View {
        Text(keys).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

// MARK: - Ventana

@MainActor
struct DashboardView: View {
    @ObservedObject var store: DeskStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var updater = Updater.shared
    var actions = DashboardActions()
    @State var pane: DashPane = .general
    /// Se sube después de una acción del AppDelegate (diálogos), para volver a leer el estado real (ganchos, permisos).
    @State private var tick = 0
    @State private var loginOn = SMAppService.mainApp.status == .enabled
    @State private var editingKey: DeskKey?
    @State private var addingKey = false
    @State private var confirmRestore = false
    @State private var apiKey = ""
    @State private var appBundle = ""
    @State private var appTone: VoiceTone = .clean

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 232)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.5)
            content
        }
        .background(VisualEffect(material: .underWindowBackground).ignoresSafeArea())
        .tint(Dash.accent)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: DashPane.showNotification)) { n in if let p = (n.object as? String).flatMap(DashPane.init(rawValue:)) { pane = p } }
        .onChange(of: pane) { _, _ in refresh() }
        .sheet(item: $editingKey) { k in KeyEditor(key: k, isNew: false) { store.update($0) } }
        .sheet(isPresented: $addingKey) { KeyEditor(key: DeskKey(label: "", text: ""), isNew: true) { store.add($0) } }
        .confirmationDialog(T.s("Restore the default keys?", "¿Restaurar las teclas de fábrica?"), isPresented: $confirmRestore) {
            Button(T.s("Restore", "Restaurar"), role: .destructive) { store.restoreDefaults() }
        } message: { Text(T.s("Your current keys are replaced by the original six.", "Tus teclas actuales se sustituyen por las seis originales.")) }
    }

    private func refresh() { tick += 1; loginOn = SMAppService.mainApp.status == .enabled; problemCount = Doctor.problems(Doctor.checks(DoctorLive.input(voice: voice))).count }
    @State private var problemCount = 0
    private func after(_ f: @escaping () -> Void) -> () -> Void { { f(); refresh() } }

    // MARK: barra lateral

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LinearGradient(colors: [Color(hex: 0x2a2a2e), Color(hex: 0x111114)], startPoint: .top, endPoint: .bottom))
                    HStack(spacing: 3) { Circle().fill(.white).frame(width: 4, height: 4); Circle().fill(.white).frame(width: 4, height: 4); Capsule().fill(Dash.accent).frame(width: 9, height: 6) }
                }.frame(width: 32, height: 32).shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Agent Bar").font(.system(size: 14, weight: .semibold))
                    Text(Dash.version.isEmpty ? "" : "v" + Dash.version).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 16).padding(.top, 44).padding(.bottom, 18)
            VStack(spacing: 2) {
                ForEach(DashPane.allCases) { p in
                    Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { pane = p } } label: {
                        HStack(spacing: 10) {
                            DashIcon(symbol: p.symbol, tint: p.tint)
                            Text(p.title).font(.system(size: 13, weight: pane == p ? .semibold : .regular))
                            Spacer()
                            if p == .doctor, problemCount > 0 {
                                Text("\(problemCount)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(Color(hex: 0xff9f0a)))
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(pane == p ? Color.primary.opacity(0.09) : .clear))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).focusEffectDisabled()
                }
            }.padding(.horizontal, 10)
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                let _ = tick
                if let r = updater.available {
                    Button { updater.install() } label: {
                        Label(updater.working ? T.s("Updating…", "Actualizando…") : T.s("Update to \(r.version)", "Actualizar a la \(r.version)"), systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.small).disabled(updater.working).padding(.bottom, 4)
                }
                DashStatus(ok: Sender.accessibilityGranted(prompt: false), text: T.s("Accessibility", "Accesibilidad"))
                DashStatus(ok: ClaudeHooks.installed && !ClaudeHooks.paused, text: T.s("Claude Code alerts", "Avisos de Claude Code"))
                DashStatus(ok: store.autopilotLeft > 0, text: store.autopilotLeft > 0 ? T.s("Autopilot · \(store.autopilotLeft) left", "Autopilot · quedan \(store.autopilotLeft)") : T.s("Autopilot off", "Autopilot apagado"))
            }.padding(16)
        }
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
    }

    // MARK: contenido

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    DashIcon(symbol: pane.symbol, tint: pane.tint, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pane.title).font(.system(size: 24, weight: .bold))
                        Text(pane.subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 2)
                Group {
                    switch pane {
                    case .general: general
                    case .keys: keysPane
                    case .voice: voicePane
                    case .alerts: alertsPane
                    case .packs: PacksPane(store: store, actions: actions)
                    case .team: TeamPane(store: store, voice: voice)
                    case .trading: TradingPane(store: store, actions: actions)
                    case .appearance: appearancePane
                    case .doctor: DoctorPane(voice: voice, actions: actions, goTo: { p in withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { pane = p } })
                    case .pro: ProView(license: License.shared, embedded: true)
                    case .about: aboutPane
                    }
                }.transition(.opacity.combined(with: .offset(y: 6)))
            }
            .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 30)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(pane)
        }
    }

    // MARK: General

    private var general: some View {
        VStack(alignment: .leading, spacing: 22) {
            let _ = tick
            let ax = Sender.accessibilityGranted(prompt: false)
            let week = Savings.totals(days: 7)
            if Savings.seconds(week) >= 30 {
                DashSection(title: T.s("This week", "Esta semana"), footer: T.s("An estimate: typing at 40 words a minute against talking or one key; 15 s for each Autopilot turn or queued step you didn't have to read and answer; 5 s for each permission from the bar.", "Es una estimación: escribir a 40 palabras por minuto frente a hablar o pulsar una tecla; 15 s por cada vuelta de Autopilot o paso de una cola que no has tenido que leer y contestar; 5 s por cada permiso desde la barra.")) {
                    DashRow(title: T.s("Time saved ≈ ", "Tiempo ahorrado ≈ ") + Savings.duration(Savings.seconds(week)), detail: Self.savingsLine(week), divider: false) { EmptyView() }
                }
            }
            DashSection(title: T.s("Startup", "Inicio")) {
                DashToggle(title: T.s("Open at login", "Abrir al iniciar sesión"), detail: T.s("Agent Bar is ready as soon as you log in.", "Agent Bar está lista nada más entrar."), isOn: Binding(get: { loginOn }, set: { _ in
                    do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } } catch { NSLog("Agent Bar: inicio de sesión: \(error)") }
                    loginOn = SMAppService.mainApp.status == .enabled
                }))
                DashRow(title: T.s("Show or hide the bar", "Mostrar u ocultar la barra")) {
                    Shortcut(keys: "⌃⌥D"); Button(T.s("Toggle", "Alternar"), action: actions.toggleBar).controlSize(.small)
                }
                DashRow(title: T.s("Language", "Idioma"), detail: T.s("Agent Bar restarts to switch. Dictation follows your Mac's language.", "Agent Bar se reinicia para cambiarlo. El dictado sigue el idioma de tu Mac."), divider: false) {
                    Picker("", selection: Binding(get: { T.es ? "es" : "en" }, set: { v in
                        guard v != (T.es ? "es" : "en") else { return }
                        UserDefaults.standard.set(v, forKey: T.languageKey); actions.relaunch()
                    })) { Text("English").tag("en"); Text("Español").tag("es") }.labelsHidden().fixedSize()
                }
            }
            DashSection(title: T.s("Permissions", "Permisos"), footer: T.s("Agent Bar types into the app in front using Accessibility. Nothing leaves your Mac unless you use OpenAI voice with your own key.", "Agent Bar escribe en la app que tienes delante con Accesibilidad. Nada sale de tu Mac salvo la voz de OpenAI con tu propia clave.")) {
                DashRow(title: T.s("Accessibility", "Accesibilidad"), detail: ax ? T.s("Granted", "Concedido") : T.s("Needed to type and send for you", "Hace falta para escribir y enviar por ti"), symbol: "hand.raised.fill", divider: false) {
                    DashStatus(ok: ax, text: ax ? T.s("On", "Activado") : T.s("Off", "Desactivado"))
                    Button(T.s("Open settings", "Abrir ajustes"), action: after(actions.openAccessibility)).controlSize(.small)
                }
            }
            DashSection(title: T.s("Shortcuts", "Atajos")) {
                shortcutRow(T.s("Press key 1…9", "Pulsar tecla 1…9"), "⌃⌥1…9")
                shortcutRow(T.s("Dictate to the chat", "Dictar al chat"), "⌃⌥M")
                shortcutRow(T.s("Paste last transcription", "Pegar última transcripción"), "⌃⌥L")
                shortcutRow(T.s("Explain what I selected", "Explicar lo seleccionado"), "⌃⌥E")
                shortcutRow(T.s("What's wrong on screen?", "¿Qué falla en pantalla?"), "⌃⌥S")
                shortcutRow(T.s("Voice, drafts & history", "Voz, borradores e historial"), "⌃⌥,")
                shortcutRow(T.s("Message flows", "Flujos de mensajes"), "⌃⌥F")
                shortcutRow(T.s("Pause message flow", "Pausar flujo de mensajes"), "⌃⌥P", divider: false)
            }
            DashSection(title: T.s("Help", "Ayuda")) {
                DashRow(title: T.s("Tutorial", "Tutorial"), detail: T.s("Two minutes: permissions, keys and voice.", "Dos minutos: permisos, teclas y voz."), symbol: "graduationcap.fill") { Button(T.s("Open", "Abrir"), action: actions.openTutorial).controlSize(.small) }
                DashRow(title: T.s("Quit Agent Bar", "Salir de Agent Bar"), symbol: "power", divider: false) { Button(T.s("Quit", "Salir"), action: actions.quit).controlSize(.small) }
            }
        }
    }
    private func shortcutRow(_ t: String, _ k: String, divider: Bool = true) -> some View { DashRow(title: t, divider: divider) { Shortcut(keys: k) } }

    // MARK: Teclas

    private var keysPane: some View {
        VStack(alignment: .leading, spacing: 22) {
            DashSection(title: T.s("Your keys", "Tus teclas"), footer: T.s("The first key is the main one: it is also what Autopilot sends. Keys 1–9 have a global shortcut ⌃⌥ + number. A key can use {selection}, {clipboard}, {file}…, send several steps, only show in some apps, and do something else when held.", "La primera tecla es la principal: también es lo que manda Autopilot. Las teclas 1–9 tienen atajo global ⌃⌥ + número. Una tecla puede usar {selección}, {portapapeles}, {archivo}…, mandar varios pasos, salir solo en algunas apps y hacer otra cosa al mantenerla.")) {
                if store.keys.isEmpty { DashRow(title: T.s("No keys yet", "Aún no hay teclas"), divider: false) { EmptyView() } }
                ForEach(Array(store.keys.enumerated()), id: \.element.id) { i, k in
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Image(systemName: k.icon).font(.system(size: 14, weight: .medium)).foregroundStyle(i == 0 ? .white : .primary)
                                .frame(width: 30, height: 30)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(i == 0 ? AnyShapeStyle(Dash.accent) : AnyShapeStyle(Color.primary.opacity(0.07))))
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(k.label).font(.system(size: 13, weight: .medium))
                                    if !k.team.isEmpty {
                                        Label(k.team, systemImage: "person.2.fill").labelStyle(.titleAndIcon).font(.system(size: 9.5, weight: .semibold))
                                            .padding(.horizontal, 5).padding(.vertical, 1.5).foregroundStyle(Color(hex: 0x64d2ff))
                                            .background(Capsule().fill(Color(hex: 0x64d2ff).opacity(0.14)))
                                            .help(T.s("From your team: it changes when the team updates its file", "De tu equipo: cambia cuando el equipo actualiza su archivo"))
                                    }
                                }
                                Text("«\(KeyText.preview(k.text))»").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                                if !k.apps.isEmpty || !k.hold.isEmpty {
                                    Text([k.apps.isEmpty ? nil : T.s("Only in ", "Solo en ") + k.apps.map(KeyEditor.appName).joined(separator: ", "),
                                          k.hold.isEmpty ? nil : T.s("Hold: «", "Mantener: «") + KeyText.preview(k.hold) + "»"].compactMap { $0 }.joined(separator: " · "))
                                        .font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 12)
                            if !k.sendEnter { Image(systemName: "return").font(.system(size: 10)).foregroundStyle(.tertiary).help(T.s("Doesn't press Enter", "No pulsa Intro")) }
                            if let h = k.hotkey { Shortcut(keys: "⌃⌥\(h)") }
                            Button { editingKey = k } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).help(T.s("Edit", "Editar"))
                            Button { store.remove(k) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary).help(T.s("Remove", "Quitar"))
                        }.padding(.horizontal, 14).padding(.vertical, 9)
                        if i < store.keys.count - 1 { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 56) }
                    }
                }
            }
            let ideas = store.suggestions
            if !ideas.isEmpty {
                DashSection(title: T.s("Suggested keys", "Teclas sugeridas"), footer: T.s("Things you've dictated three times or more. One tap makes them a key.", "Lo que has dictado tres veces o más. Con un toque es una tecla.")) {
                    ForEach(Array(ideas.enumerated()), id: \.offset) { i, idea in
                        DashRow(title: "«\(idea.text)»", detail: T.s("\(idea.count) times", "\(idea.count) veces"), divider: i < ideas.count - 1) {
                            Button(T.s("Make it a key", "Hacerla tecla")) { store.add(DeskKey(label: KeySuggestions.label(idea.text), text: idea.text, icon: "sparkles")) }.controlSize(.small)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Button { addingKey = true } label: { Label(T.s("Add a key", "Añadir tecla"), systemImage: "plus") }.buttonStyle(.borderedProminent).controlSize(.regular)
                Button(T.s("Restore default keys", "Restaurar teclas de fábrica")) { confirmRestore = true }
                Spacer()
                Button { actions.shareKeys() } label: { Label(T.s("Share my keys", "Compartir mis teclas"), systemImage: "link") }
            }
        }
    }

    // MARK: Voz

    private var voicePane: some View {
        VStack(alignment: .leading, spacing: 22) {
            DashSection(title: T.s("Engine", "Motor"), footer: T.s("OpenAI mode sends the audio and, for cleanup, the transcript to OpenAI with your API key. Apple runs on the Mac, free and without a key.", "El modo OpenAI envía el audio y, para limpiarlo, la transcripción a OpenAI con tu clave. Apple funciona en el Mac, gratis y sin clave.")) {
                DashRow(title: T.s("Transcription", "Transcripción"), divider: voice.preferences.engine == .apple || true) {
                    Picker("", selection: $voice.preferences.engine) { Text("OpenAI").tag(VoiceEngine.openAI); Text("Apple").tag(VoiceEngine.apple) }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                        .onChange(of: voice.preferences.engine) { _, engine in if engine == .apple { voice.preferences.tone = .verbatim } }
                }
                if voice.preferences.engine == .apple {
                    DashRow(title: T.s("Speech on this Mac", "Voz de este Mac"), detail: voice.appleStatus) {
                        if !voice.appleStatus.hasPrefix("✓") { Button(T.s("Allow", "Permitir")) { voice.allowApple() }.controlSize(.small) }
                    }.onAppear { voice.refreshAppleStatus() }
                }
                DashRow(title: T.s("OpenAI API key", "Clave de la API de OpenAI"), detail: voice.keyConfigured ? T.s("Configured. Access is checked when you use voice.", "Configurada. El acceso se comprueba al usar la voz.") : T.s("No key configured.", "No hay clave configurada.")) {
                    if voice.keyConfigured {
                        Button(T.s("Test", "Probar")) { voice.testKey() }.disabled(voice.keyTesting).controlSize(.small)
                        Button(T.s("Remove", "Eliminar")) { voice.removeKey() }.disabled(voice.active).controlSize(.small)
                    }
                }
                HStack(spacing: 8) {
                    SecureField(voice.keyConfigured ? T.s("Replace key…", "Sustituir clave…") : "sk-…", text: $apiKey).textFieldStyle(.roundedBorder).disabled(voice.active)
                    Button(T.s("Save", "Guardar")) { voice.saveKey(apiKey); apiKey = "" }.disabled(voice.active || apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(.horizontal, 14).padding(.vertical, 10)
                if !voice.keyTest.isEmpty { Text(voice.keyTest).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading) }
            }
            DashSection(title: T.s("While you talk", "Mientras hablas")) {
                DashRow(title: T.s("Sounds", "Sonidos"), detail: T.s("When it listens, sends, and when an agent is done or needs you", "Al escuchar, al enviar y cuando un agente termina o te espera")) {
                    Picker("", selection: Binding(get: { Chime.current }, set: { v in Chime.current = v; Chime.play("start", set: v); DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { Chime.play("send", set: v) }; refresh() })) {
                        ForEach(Chime.Set.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu).labelsHidden().fixedSize()
                    Button { Chime.play("start"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { Chime.play("send") } } label: { Image(systemName: "play.fill") }
                        .controlSize(.small).disabled(Chime.current == .none).help(T.s("Play", "Escuchar"))
                }
                DashToggle(title: T.s("Learn my project names", "Aprender los nombres de mis proyectos"), detail: LearnedVocabulary.cached.isEmpty ? T.s("From your folders with git, so it spells them right", "De tus carpetas con git, para escribirlos bien") : LearnedVocabulary.cached.prefix(6).joined(separator: ", ") + (LearnedVocabulary.cached.count > 6 ? "…" : ""), isOn: $voice.preferences.learnVocabulary)
                DashRow(title: T.s("Speed", "Rapidez"), detail: VoiceController.medianLatency.map { String(format: T.s("Usually %.1f s from release to sent · goal 0.6 s", "Normalmente %.1f s desde que sueltas hasta que se envía · objetivo 0,6 s"), $0).replacingOccurrences(of: T.es ? "." : "§", with: ",") } ?? T.s("Measured after your first dictations", "Se mide tras tus primeros dictados")) { EmptyView() }
                DashToggle(title: T.s("Transcribe while I talk", "Transcribir mientras hablo"), detail: T.s("Faster; uses gpt-live-transcribe", "Más rápido; usa gpt-live-transcribe"), isOn: $voice.preferences.streaming)
                DashToggle(title: T.s("Show my words while I talk", "Ver mis palabras mientras hablo"), isOn: $voice.preferences.showLiveText).disabled(!voice.preferences.streaming)
                DashToggle(title: T.s("Wait for Enter in loud places", "Esperar a Intro con mucho ruido"), detail: T.s("Only when the background is clearly loud: it pastes and waits for your Enter.", "Solo si el ruido de fondo es claro: lo pega y espera a tu Intro."), isOn: Binding(get: { VoiceController.holdInNoise }, set: { VoiceController.holdInNoise = $0; refresh() }))
                DashRow(title: T.s("Language", "Idioma"), detail: T.s("es, en… Blank for automatic", "es, en… Vacío para automático"), divider: false) {
                    TextField("auto", text: $voice.preferences.language).textFieldStyle(.roundedBorder).frame(width: 90)
                }
            }
            DashSection(title: T.s("Keyboard & insertion", "Teclado e inserción"), footer: T.s("Hold the talk key to dictate; double-tap it for hands-free; Escape cancels. With Fn, also Fn+Control (hands-free) and Fn+Option (edits the selection). If your keyboard's Fn doesn't reach the Mac (Aula, Keychron…), choose another key. The clipboard is restored if it hasn't changed.", "Mantén la tecla para hablar; doble toque para manos libres; Escape cancela. Con Fn, también Fn+Control (manos libres) y Fn+Opción (edita la selección). Si el Fn de tu teclado no llega al Mac (Aula, Keychron…), elige otra tecla. El portapapeles se restaura si no ha cambiado.")) {
                DashToggle(title: T.s("Talk key", "Tecla para hablar"), detail: voice.shortcutStatus, isOn: $voice.preferences.fnEnabled)
                TalkKeyRow(voice: voice)
                if voice.preferences.talkKey.kind == .fn {
                    DashToggle(title: T.s("Avoid Fn conflicts while Vowen is running", "Evitar conflictos de Fn con Vowen abierto"), isOn: $voice.preferences.avoidVowenConflict)
                }
                DashToggle(title: T.s("Insert automatically in the original field", "Insertar solo en el campo original"), isOn: $voice.preferences.autoPaste)
                DashRow(title: T.s("Insertion method", "Método de inserción")) {
                    Picker("", selection: $voice.preferences.insertion) { Text(T.s("Paste", "Pegar")).tag(VoiceInsertion.paste); Text(T.s("Direct", "Directo")).tag(VoiceInsertion.direct) }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                }
                DashToggle(title: T.s("Press Enter after inserting", "Pulsar Intro después de insertar"), detail: T.s("Sends the chat message", "Envía el mensaje del chat"), isOn: $voice.preferences.autoEnter).disabled(!voice.preferences.autoPaste)
                DashToggle(title: T.s("No Enter in terminals and editors", "Sin Intro en terminales y editores"), isOn: $voice.preferences.guardTerminal, divider: false)
            }
            DashSection(title: T.s("Your writing style", "Tu forma de escribir"), footer: T.s("Verbatim skips AI cleanup. Other tones and selection editing use the OpenAI text model.", "Literal omite la limpieza con IA. Los demás tonos y la edición de selecciones usan el modelo de texto de OpenAI.")) {
                DashRow(title: T.s("Tone", "Tono")) {
                    Picker("", selection: $voice.preferences.tone) { ForEach(VoiceTone.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 160)
                }
                DashToggle(title: T.s("Talk, get a prompt", "Habla y sale un prompt"), detail: T.s("In AI chats, longer dictation becomes a clear prompt", "En los chats de IA, lo dictado largo se convierte en un prompt claro"), isOn: $voice.preferences.promptInAIApps)
                editorRow(T.s("Style instructions", "Instrucciones de estilo"), $voice.preferences.instructions, height: 56)
                VStack(alignment: .leading, spacing: 8) {
                    Text(T.s("Tone by app", "Tono por aplicación")).font(.system(size: 13))
                    HStack {
                        TextField(T.s("Bundle ID (e.g. com.apple.mail)", "Bundle ID (p. ej. com.apple.mail)"), text: $appBundle).textFieldStyle(.roundedBorder)
                        Picker("", selection: $appTone) { ForEach(VoiceTone.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 120)
                        Button(T.s("Add", "Añadir")) { let id = appBundle.trimmingCharacters(in: .whitespacesAndNewlines); if !id.isEmpty { voice.preferences.appTones[id] = appTone; appBundle = "" } }
                    }
                    ForEach(voice.preferences.appTones.keys.sorted(), id: \.self) { id in
                        HStack { Text(id).font(.system(size: 11)); Spacer(); Text(voice.preferences.appTones[id]?.title ?? "").font(.system(size: 11)).foregroundStyle(.secondary); Button { voice.preferences.appTones.removeValue(forKey: id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.tertiary) }
                    }
                }.padding(.horizontal, 14).padding(.vertical, 10)
            }
            DashSection(title: T.s("Vocabulary & history", "Vocabulario e historial")) {
                editorRow(T.s("Names and technical terms, one per line", "Nombres y términos técnicos, uno por línea"), $voice.preferences.dictionary, height: 56)
                editorRow(T.s("Expansions: phrase => replacement", "Expansiones: frase => sustitución"), $voice.preferences.expansions, height: 56)
                DashToggle(title: T.s("Save text history on this Mac", "Guardar historial de texto en este Mac"), detail: T.s("Last 100", "Últimos 100"), isOn: $voice.preferences.saveHistory, divider: false)
            }
            DashSection(title: T.s("Advanced", "Avanzado")) {
                DashRow(title: T.s("Transcription model", "Modelo de transcripción")) { TextField("", text: $voice.preferences.transcriptionModel).textFieldStyle(.roundedBorder).frame(width: 200) }
                DashRow(title: T.s("Text model", "Modelo de texto"), divider: false) { TextField("", text: $voice.preferences.textModel).textFieldStyle(.roundedBorder).frame(width: 200) }
            }
            HStack(spacing: 10) {
                Button { actions.openVoice() } label: { Label(T.s("Drafts & history", "Borradores e historial"), systemImage: "text.bubble") }.buttonStyle(.borderedProminent)
                Button(T.s("Paste last transcription", "Pegar última transcripción")) { voice.pasteLast() }
            }
        }
    }
    private func editorRow(_ title: String, _ text: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            TextEditor(text: text).font(.system(size: 12)).scrollContentBackground(.hidden).frame(height: height).padding(6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Avisos y piloto

    static func savingsLine(_ t: Savings.Totals) -> String {
        var p: [String] = []
        if t[.dictWords] > 0 { p.append(T.s("\(t[.dictWords]) words spoken", "\(t[.dictWords]) palabras dictadas")) }
        if t[.keys] > 0 { p.append(T.s("\(t[.keys]) keys", t[.keys] == 1 ? "1 tecla" : "\(t[.keys]) teclas")) }
        if t[.autopilot] > 0 { p.append(T.s("\(t[.autopilot]) Autopilot turns", "\(t[.autopilot]) vueltas de Autopilot")) }
        if t[.queued] > 0 { p.append(T.s("\(t[.queued]) from queues", "\(t[.queued]) de colas")) }
        if t[.permissions] > 0 { p.append(T.s("\(t[.permissions]) permissions", "\(t[.permissions]) permisos")) }
        return p.joined(separator: " · ")
    }

    static func dayLine(_ d: Activity.Day) -> String {
        var parts: [String] = []
        if d.done > 0 { parts.append(T.s("\(d.done) done", d.done == 1 ? "1 terminada" : "\(d.done) terminadas")) }
        if d.asks > 0 { parts.append(T.s("\(d.asks) waited for you", d.asks == 1 ? "1 te esperó" : "\(d.asks) te esperaron")) }
        if d.permissions > 0 { parts.append(T.s(d.permissions == 1 ? "1 permission (\(d.allowed) allowed)" : "\(d.permissions) permissions (\(d.allowed) allowed)", d.permissions == 1 ? "1 permiso (\(d.allowed) permitido)" : "\(d.permissions) permisos (\(d.allowed) permitidos)")) }
        if d.autopilot > 0 { parts.append(T.s("\(d.autopilot) on Autopilot", "\(d.autopilot) con Autopilot")) }
        if d.queued > 0 { parts.append(T.s("\(d.queued) from its queue", "\(d.queued) de su cola")) }
        let head = parts.joined(separator: " · ")
        return d.last.isEmpty ? head : head + "\n" + T.s("Last: ", "Lo último: ") + d.last
    }

    private var alertsPane: some View {
        VStack(alignment: .leading, spacing: 22) {
            let _ = tick
            DashSection(title: "Claude Code", footer: T.s("A one-line alert with a summary when a conversation finishes or needs you, and its permissions answered from the bar. Agent Bar adds its hooks to ~/.claude/settings.json and saves a backup first.", "Un aviso de una línea con resumen cuando una conversación termina o te necesita, y sus permisos contestados desde la barra. Agent Bar añade sus ganchos a ~/.claude/settings.json y antes guarda una copia.")) {
                if ClaudeHooks.installed {
                    DashToggle(title: T.s("Alerts", "Avisos"), detail: T.s("Turns off instantly, without restarting Claude Code", "Se apagan al momento, sin reiniciar Claude Code"), isOn: Binding(get: { !ClaudeHooks.paused }, set: { on in
                        ClaudeHooks.paused = !on
                        if ClaudeHooks.paused { store.setAutopilot(0) }
                        store.flashNote(ClaudeHooks.paused ? T.s("Claude Code alerts off", "Avisos de Claude Code apagados") : T.s("Claude Code alerts on", "Avisos de Claude Code activados"))
                        refresh()
                    }))
                    if ClaudeHooks.permissionsInstalled {
                        DashToggle(title: T.s("Permissions from the bar", "Permisos desde la barra"), detail: T.s("Allow, No (with your reason) or See changes. No answer in 60 s: Claude asks you there.", "Permitir, No (con tu motivo) o Ver cambios. Sin respuesta en 60 s, Claude te lo pregunta allí."), isOn: Binding(get: { !ClaudeHooks.permissionsPaused }, set: { ClaudeHooks.permissionsPaused = !$0; refresh() }))
                    } else {
                        DashRow(title: T.s("Permissions from the bar", "Permisos desde la barra"), detail: T.s("Allow or refuse what Claude Code asks, and see its changes", "Permite o no lo que pide Claude Code y mira sus cambios")) {
                            Button(T.s("Add…", "Añadir…"), action: after(actions.connectClaude)).buttonStyle(.borderedProminent).controlSize(.small)
                        }
                    }
                    DashRow(title: T.s("Try an alert", "Probar un aviso")) {
                        Button(T.s("Try", "Probar")) { store.raiseAlert(app: "Claude Code", ask: false, place: T.s("test", "prueba"), message: T.s("This is how an alert looks.", "Así se ve un aviso.")) }.controlSize(.small)
                    }
                    DashRow(title: T.s("Remove from Claude Code", "Quitar de Claude Code"), divider: false) { Button(T.s("Remove…", "Quitar…"), action: after(actions.removeClaudeAlerts)).controlSize(.small) }
                } else {
                    DashRow(title: ClaudeHooks.oldVersion ? T.s("Update alerts", "Actualizar avisos") : T.s("Turn on alerts", "Activar avisos"), detail: T.s("Off", "Apagados"), divider: false) {
                        Button(ClaudeHooks.oldVersion ? T.s("Update…", "Actualizar…") : T.s("Turn on…", "Activar…"), action: after(actions.connectClaude)).buttonStyle(.borderedProminent).controlSize(.small)
                    }
                }
                if FileManager.default.fileExists(atPath: WhatsAppRelay.folder.path) {
                    DashToggle(title: T.s("Alerts to Alfred's WhatsApp when I'm away", "Avisos al WhatsApp de Alfred si no estoy"), isOn: Binding(get: { UserDefaults.standard.object(forKey: "whatsappAlerts") as? Bool ?? true }, set: { UserDefaults.standard.set($0, forKey: "whatsappAlerts"); refresh() }), divider: false)
                }
            }
            let day = Activity.today()
            if !day.isEmpty {
                DashSection(title: T.s("Today", "Hoy"), footer: T.s("What each agent did today, from its alerts. Say «tell the Kemet one to keep going» with Fn to answer one that's waiting. Kept on this Mac for 14 days.", "Lo que ha hecho hoy cada agente, según sus avisos. Di «dile al de Kemet que siga» con Fn para contestar a uno que espera. Se guarda en este Mac 14 días.")) {
                    ForEach(Array(day.prefix(8).enumerated()), id: \.offset) { i, d in
                        DashRow(title: d.place, detail: Self.dayLine(d), divider: i < min(day.count, 8) - 1) { EmptyView() }
                    }
                }
            }
            DashSection(title: "Autopilot", footer: T.s("Claude Code keeps going on its own, sending your first key (or «until all tests pass»), and stops at the goal, a real question, a permission or the time limit. The card tells you why it stopped. Needs Claude Code alerts.", "Claude Code sigue solo mandando tu primera tecla (o «hasta que pasen todos los tests») y se para al llegar al objetivo, ante una pregunta de verdad, un permiso o el tiempo máximo. La tarjeta te dice por qué paró. Necesita los avisos de Claude Code.")) {
                DashRow(title: T.s("Until", "Hasta")) {
                    if !License.shared.unlocked { ProBadge { store.showPro?() } }
                    Picker("", selection: Binding(get: { License.shared.unlocked ? DeskStore.autopilotGoal : "" }, set: { v in if store.needsPro(T.s("Autopilot goals", "Los objetivos de Autopilot")) { return }; DeskStore.autopilotGoal = v; refresh() })) {
                        Text(T.s("It runs out of turns", "Que gaste sus vueltas")).tag("")
                        Text(T.s("All tests pass", "Pasen todos los tests")).tag("tests")
                    }.labelsHidden().frame(width: 230)
                }
                DashRow(title: T.s("At most", "Como mucho")) {
                    if !License.shared.unlocked { ProBadge { store.showPro?() } }
                    Picker("", selection: Binding(get: { License.shared.unlocked ? DeskStore.autopilotHours : 2 }, set: { v in if store.needsPro(T.s("Autopilot time limits", "Los límites de tiempo de Autopilot")) { return }; DeskStore.autopilotHours = v; refresh() })) {
                        Text("30 min").tag(0.5); Text("1 h").tag(1.0); Text("2 h").tag(2.0); Text("4 h").tag(4.0)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
                DashRow(title: T.s("Keep going", "Seguir solo"), detail: store.autopilotLeft > 0 ? T.s("\(store.autopilotLeft) turns left", "Quedan \(store.autopilotLeft) vueltas") : T.s("Off", "Apagado"), divider: false) {
                    Picker("", selection: Binding(get: { [0, 3, 5, 10, 20].contains(store.autopilotLeft) ? store.autopilotLeft : -1 }, set: { n in
                        guard n >= 0 else { return }
                        if n > License.freeAutopilotTurns && store.needsPro(T.s("More than 3 turns", "Más de 3 vueltas")) { return }
                        if n > 0 && !ClaudeHooks.installed { actions.connectClaude(); refresh(); if !ClaudeHooks.installed { return } }
                        store.setAutopilot(n)
                    })) {
                        Text(T.s("Off", "No")).tag(0); Text("3").tag(3); Text("5").tag(5); Text("10").tag(10); Text("20").tag(20)
                        if ![0, 3, 5, 10, 20].contains(store.autopilotLeft) { Text("\(store.autopilotLeft)").tag(-1) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
            }
            KeepAwakeSection()
            DashSection(title: T.s("Queues", "Colas"), footer: T.s("Say with Fn «then tell the Kemet one to run the tests»: when that agent finishes, it gets the next message from its queue, unless it asks you something real.", "Di con Fn «luego dile al de Kemet que pase los tests»: cuando ese agente termine, recibe lo siguiente de su cola, salvo que te pregunte algo de verdad.")) {
                if store.queues.isEmpty {
                    DashRow(title: T.s("Nothing queued", "Nada en cola"), detail: T.s("«luego dile al de … que …»", "«luego dile al de … que …»"), divider: false) { EmptyView() }
                } else {
                    ForEach(Array(store.queues.enumerated()), id: \.offset) { qi, q in
                        ForEach(Array(q.items.enumerated()), id: \.offset) { i, m in
                            DashRow(title: m, detail: i == 0 ? T.s("\(q.name) · next", "\(q.name) · lo siguiente") : q.name, divider: !(qi == store.queues.count - 1 && i == q.items.count - 1)) {
                                Button { var nq = q; nq.items.remove(at: i); AgentQueue.save(nq); store.refreshQueues() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            DashSection(title: T.s("Message flows", "Flujos de mensajes"), footer: T.s("Queue the next steps for Codex and other agents.", "Encola los siguientes pasos para Codex y otros agentes.")) {
                DashRow(title: T.s("Flows", "Flujos"), symbol: "arrow.triangle.branch") { Shortcut(keys: "⌃⌥F"); Button(T.s("Open", "Abrir"), action: actions.openFlows).controlSize(.small) }
                DashRow(title: T.s("Pause the running flow", "Pausar el flujo en marcha"), symbol: "pause.circle", divider: false) { Shortcut(keys: "⌃⌥P"); Button(T.s("Pause", "Pausar"), action: actions.pauseFlow).controlSize(.small) }
            }
        }
    }

    // MARK: Aspecto

    private var appearancePane: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text(T.s("Style", "Estilo")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                HStack(spacing: 14) { ForEach(BarStyle.allCases, id: \.self) { st in styleCard(st) } }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(T.s("Where it lives", "Dónde vive")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                HStack(spacing: 14) {
                    modeCard(.dock, T.s("Bar", "Barra"), T.s("At the bottom of the screen", "Abajo de la pantalla"))
                    modeCard(.card, T.s("Floating card", "Tarjeta flotante"), T.s("Anywhere you drag it", "Donde la arrastres"))
                }
            }
            Text(T.s("Drag the orb anywhere, or fling it to the edge to tuck it away.", "Arrastra el orbe donde quieras o lánzalo al borde para esconderlo.")).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 4)
        }
    }
    private func choiceCard<Preview: View>(selected: Bool, title: String, detail: String, action: @escaping () -> Void, @ViewBuilder preview: () -> Preview) -> some View {
        Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { action() } }) {
            VStack(alignment: .leading, spacing: 10) {
                preview().frame(maxWidth: .infinity).frame(height: 88)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinearGradient(colors: [Color(hex: 0x2b2420), Color(hex: 0x111114)], startPoint: .bottomLeading, endPoint: .topTrailing)))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Dash.accent : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 13, weight: .semibold)); Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Dash.accent : Color.primary.opacity(0.08), lineWidth: selected ? 2 : 0.5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func styleCard(_ st: BarStyle) -> some View {
        let th = Theme.of(st)
        let detail: String = { switch st { case .classic: return T.s("The original, dark", "La de siempre, oscura"); case .glass: return T.s("Smoked glass", "Cristal ahumado"); case .metal: return T.s("Like the Pad", "Como el Pad") } }()
        return choiceCard(selected: store.style == st, title: st.title, detail: detail, action: { store.style = st }) {
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(i == 1 ? th.accent : th.tile).frame(width: 22, height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(th.tileLine, lineWidth: 0.5))
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(st == .metal ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xf4f4f2), Color(hex: 0xd6d6d2)], startPoint: .top, endPoint: .bottom)) : st == .glass ? AnyShapeStyle(Color.white.opacity(0.12)) : AnyShapeStyle(Palette.bg.opacity(0.92))))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(st == .metal ? 0.6 : 0.16), lineWidth: 0.5))
        }
    }
    private func modeCard(_ m: DeskMode, _ title: String, _ detail: String) -> some View {
        choiceCard(selected: store.mode == m, title: title, detail: detail, action: { store.mode = m }) {
            ZStack(alignment: m == .dock ? .bottom : .topTrailing) {
                Color.clear
                RoundedRectangle(cornerRadius: m == .dock ? 6 : 8, style: .continuous).fill(Color.white.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: m == .dock ? 6 : 8, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                    .frame(width: m == .dock ? 120 : 54, height: m == .dock ? 16 : 40)
                    .padding(m == .dock ? 10 : 14)
            }
        }
    }

    // MARK: Acerca de

    private var aboutPane: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage()).resizable().frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Agent Bar").font(.system(size: 20, weight: .bold))
                    Text(T.s("Version", "Versión") + " " + Dash.version).font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(T.s("Press one key. Your AI keeps going.", "Pulsa una tecla. Tu IA sigue.")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            DashSection(title: T.s("Updates", "Actualizaciones"), footer: T.s("Agent Bar checks once a day. Updating keeps your keys, key and settings, and restarts in a few seconds.", "Agent Bar lo mira una vez al día. Al actualizar se conservan tus teclas, tu clave y tus ajustes, y se reinicia en unos segundos.")) {
                if let r = updater.available {
                    DashRow(title: T.s("Version \(r.version) is available", "Hay una versión nueva: \(r.version)"), detail: updater.status.isEmpty ? r.notes : updater.status, symbol: "arrow.down.circle.fill", divider: false) {
                        Button(T.s("What's new", "Novedades")) { NSWorkspace.shared.open(r.page) }.controlSize(.small)
                        Button(updater.working ? T.s("Updating…", "Actualizando…") : T.s("Update", "Actualizar")) { updater.install() }.buttonStyle(.borderedProminent).controlSize(.small).disabled(updater.working)
                    }
                } else {
                    DashRow(title: T.s("Version", "Versión") + " " + Dash.version, detail: updater.status.isEmpty ? nil : updater.status, symbol: "checkmark.seal", divider: false) {
                        Button(T.s("Check now", "Comprobar ahora")) { updater.check() }.controlSize(.small)
                    }
                }
            }
            DashSection {
                linkRow("getagentbar.com", "globe", "https://getagentbar.com")
                linkRow(T.s("Agent Pad: the physical keys", "Agent Pad: las teclas físicas"), "keyboard", "https://getagentbar.com/pad/")
                linkRow(T.s("Source code (MIT)", "Código fuente (MIT)"), "chevron.left.forwardslash.chevron.right", "https://github.com/kemet333/agent-deck")
                linkRow("PROMPTED®", "sparkles", "https://www.workwithprompted.com", divider: false)
            }
        }
    }
    private func linkRow(_ t: String, _ s: String, _ url: String, divider: Bool = true) -> some View {
        DashRow(title: t, symbol: s, divider: divider) { Button { if let u = URL(string: url) { NSWorkspace.shared.open(u) } } label: { Image(systemName: "arrow.up.right") }.buttonStyle(.borderless) }
    }
}

/// Las teclas de un pack como fichas que saltan de línea según el ancho: el nombre entero, nunca con «…».
struct FlowChips: View {
    let keys: [KeyPack.Key]
    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(keys, id: \.label) { k in
                HStack(spacing: 5) { Image(systemName: k.icon).font(.system(size: 10)); Text(k.label).font(.system(size: 11, weight: .medium)).fixedSize() }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            }
        }
    }
}

/// Coloca las vistas en filas y salta de línea cuando no caben.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(proposal.width ?? .infinity, subviews)
        let w = r.map { $0.width }.max() ?? 0
        return CGSize(width: proposal.width ?? w, height: r.map { $0.height }.reduce(0, +) + spacing * CGFloat(max(r.count - 1, 0)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let sz = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
                x += sz.width + spacing
            }
            y += row.height + spacing
        }
    }
    private func rows(_ maxW: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var out: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var cur: [Int] = [], w: CGFloat = 0, h: CGFloat = 0
        for i in subviews.indices {
            let sz = subviews[i].sizeThatFits(.unspecified)
            if !cur.isEmpty && w + spacing + sz.width > maxW { out.append((cur, w, h)); cur = []; w = 0; h = 0 }
            w += (cur.isEmpty ? 0 : spacing) + sz.width; h = max(h, sz.height); cur.append(i)
        }
        if !cur.isEmpty { out.append((cur, w, h)) }
        return out
    }
}

/// La ventana del panel: sin barra de título visible, cristal detrás, se mueve arrastrando el fondo.
@MainActor
func makeDashboardWindow(root: some View) -> NSWindow {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                     styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    w.title = "Agent Bar"
    w.titleVisibility = .hidden
    w.titlebarAppearsTransparent = true
    w.isMovableByWindowBackground = true
    w.isOpaque = false
    w.backgroundColor = .clear
    w.minSize = NSSize(width: 780, height: 520)
    w.isReleasedWhenClosed = false
    w.contentView = NSHostingView(rootView: root)
    w.center()
    return w
}

/// Avisos y Autopilot → Mac despierto (0.20): el interruptor y lo que está pasando ahora.
@MainActor
struct KeepAwakeSection: View {
    @ObservedObject var monitor = AgentAwakeMonitor.shared
    var body: some View {
        DashSection(title: T.s("Keep the Mac awake", "Mac despierto"), footer: T.s("While Claude Code, Codex or another terminal agent is working (it or what it runs is using the CPU), the Mac doesn't go to sleep on its own; 5 minutes after they all stop, it can sleep again. The screen can still turn off. Never below 30 % battery or when the Mac is very hot. With the lid closed the Mac still sleeps.",
                                                                                    "Mientras Claude Code, Codex u otro agente de terminal esté trabajando (él o lo que ha lanzado gasta CPU), el Mac no se duerme solo; 5 minutos después de que paren todos, vuelve a poder dormirse. La pantalla sí puede apagarse. Nunca con menos del 30 % de batería ni con el Mac muy caliente. Con la tapa cerrada el Mac se duerme igual.")) {
            DashToggle(title: T.s("While my agents are working", "Mientras trabajan mis agentes"), detail: monitor.status, isOn: $monitor.enabled, divider: false)
        }
    }
}

/// Ajustes → Voz → Tecla (0.20): Fn o la que quieras. «Pulsar otra…» escucha la siguiente tecla; si en 8 s no llega
/// nada, casi seguro era el Fn de un teclado de fuera (Aula F75, Keychron…), que no se lo manda al Mac.
@MainActor
struct TalkKeyRow: View {
    @ObservedObject var voice: VoiceController
    @State private var listening = false
    @State private var note = ""
    @State private var monitor: Any?
    @State private var started = Date()

    var body: some View {
        DashRow(title: T.s("Key", "Tecla"), detail: note.isEmpty ? (listening ? T.s("Press the key you want to use…", "Pulsa la tecla que quieras usar…") : T.s("Hold to talk · double-tap for hands-free · Escape cancels", "Mantener para hablar · doble toque para manos libres · Escape cancela")) : note) {
            if listening {
                Button(T.s("Cancel", "Cancelar")) { stop("") }.controlSize(.small)
            } else {
                Menu {
                    ForEach(TalkKey.presets, id: \.self) { k in
                        Button { choose(k) } label: { if k == voice.preferences.talkKey { Label(k.name, systemImage: "checkmark") } else { Text(k.name) } }
                    }
                    Divider()
                    Button(T.s("Press another key…", "Pulsar otra…")) { listen() }
                } label: { Text(voice.preferences.talkKey.name) }
                .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            }
        }
        .onDisappear { stop("") }
    }

    private func choose(_ k: TalkKey) {
        voice.preferences.talkKey = k; voice.preferences.fnEnabled = true
        note = k == .rightOption ? T.s("Tip: if you type @ or # with this key, pick Right ⌃ Control or Right ⌘ Command instead.", "Consejo: si escribes @ o # con esta tecla, mejor ⌃ Control derecha o ⌘ Comando derecha.") : ""
    }
    private func listen() {
        note = ""; listening = true; started = Date()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { e in
            let code = Int(e.keyCode)
            if e.type == .keyDown, code == 53 { stop(""); return nil }
            if e.type == .flagsChanged {
                // solo al pulsar (no al soltar) una modificadora de un lado, o Fn
                let raw = UInt64(e.modifierFlags.rawValue)
                var pressed = false
                if code == 63 { pressed = e.modifierFlags.contains(.function) } else if let side = TalkKey.sideBits[code] { pressed = raw & side != 0 }
                guard pressed else { return e }
                if let k = TalkKey.usable(code: code, isModifier: true) { choose(k); stop(T.s("\(k.name) chosen: hold it and talk.", "\(k.name) elegida: mantenla y habla.")) }
                else { note = T.s("That one doesn't work (Caps Lock). Try another.", "Esa no sirve (Bloq Mayús). Prueba otra.") }
                return nil
            }
            if let k = TalkKey.usable(code: code, isModifier: false) { choose(k); stop(T.s("\(k.name) chosen: hold it and talk.", "\(k.name) elegida: mantenla y habla.")) }
            else { note = T.s("That key types something. Use a key on its own side (Right ⌥, Right ⌃…) or F1–F20.", "Esa tecla escribe. Usa una de un lado (⌥ derecha, ⌃ derecha…) o F1–F20.") }
            return nil
        }
        let mine = started
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            guard listening, started == mine else { return }
            stop(T.s("Nothing arrived. If you pressed your keyboard's Fn, that keyboard keeps Fn to itself (Aula, Keychron…): choose Right ⌥ Option or Right ⌃ Control.",
                     "No ha llegado nada. Si pulsaste el Fn de tu teclado, ese teclado se queda el Fn para él (Aula, Keychron…): elige ⌥ Opción derecha o ⌃ Control derecha."))
        }
    }
    private func stop(_ message: String) {
        if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil
        listening = false; if !message.isEmpty { note = message }
    }
}

/// La marca «PRO» junto a lo que es de Pro (solo cuando License.enforced y sin licencia). Al tocarla, la ventana de Pro.
struct ProBadge: View {
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) {
            Text("PRO").font(.system(size: 9.5, weight: .bold, design: .rounded)).tracking(0.6)
                .padding(.horizontal, 6).padding(.vertical, 2.5).foregroundStyle(.white)
                .background(Capsule().fill(Dash.accent))
        }.buttonStyle(.plain).help(T.s("Part of Agent Bar Pro", "Es de Agent Bar Pro"))
    }
}
