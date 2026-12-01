import AppKit
import SwiftUI

/// Modo trader (0.25, Diego 01/12/2026): Agent Bar listo para operar en dos minutos, pensado para los fundadores de Kemet
/// Automate. Seis pasos que se marcan solos: permiso, TradingView, tu riesgo, el Freno, qué hacer con las alertas y una
/// alerta de prueba que no manda nada. Se abre desde el menú, Ajustes → Trading o `agentdeck://trader`.
@MainActor
struct TraderSetupView: View {
    @ObservedObject var store: DeskStore
    let openAccessibility: () -> Void
    let openTradingSettings: () -> Void
    let finish: () -> Void

    @AppStorage("tradeSymbol") private var symbol = "MNQ"
    @AppStorage("tradeRisk") private var risk = 200.0
    @AppStorage("tradeRiskMode") private var riskInPercent = false
    @AppStorage("tradeStop") private var stop = 20.0
    @AppStorage("tradeRR") private var rr = 2.0
    @AppStorage("tradeGuardOn") private var guardOn = false
    @AppStorage("tradeGuardMax") private var guardMax = 3
    @AppStorage("tradeGuardPause") private var guardPause = 5
    @AppStorage("tradeAlertMode") private var mode = Trading.AlertMode.off.rawValue
    @AppStorage("traderRiskSet") private var riskSet = false
    @AppStorage("traderTestDone") private var testDone = false

    @State private var axOK = Sender.accessibilityGranted(prompt: false)
    @State private var tvInstalled = TraderSetupView.tradingViewURL != nil
    @State private var tvRunning = TraderSetupView.tradingViewRunning
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    static var tradingViewURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Trading.tradingView[0]) }
    static var tradingViewRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: Trading.tradingView[0]).isEmpty }

    private var instrument: Trading.Instrument { Trading.instruments.first { $0.symbol == symbol } ?? Trading.instruments[0] }
    private var alertMode: Trading.AlertMode { Trading.AlertMode(rawValue: mode) ?? .off }
    private var doneCount: Int { [axOK, tvInstalled, riskSet, guardOn, alertMode != .off, testDone].filter { $0 }.count }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    row(1, axOK, T.s("Let it read and press", "Déjale leer y pulsar"),
                        T.s("Accessibility, to read TradingView's alerts and fill its order ticket. Nothing leaves your Mac.",
                            "Accesibilidad, para leer las alertas de TradingView y rellenar su ticket de orden. Nada sale de tu Mac.")) {
                        if !axOK { Button(T.s("Allow", "Permitir"), action: openAccessibility) }
                    }
                    row(2, tvInstalled, T.s("TradingView for Mac", "TradingView para Mac"), tvText) {
                        if !tvInstalled {
                            Button(T.s("Download", "Descargar")) { if let u = URL(string: "https://www.tradingview.com/desktop/") { NSWorkspace.shared.open(u) } }
                        } else if !tvRunning {
                            Button(T.s("Open", "Abrir")) { if let u = Self.tradingViewURL { NSWorkspace.shared.openApplication(at: u, configuration: .init()) } }
                        }
                    }
                    riskStep
                    guardStep
                    modeStep
                    row(6, testDone, T.s("Try it now", "Pruébalo ahora"),
                        T.s("A card shows up on the bar just like a real alert, with your size worked out. «Try short» tells you what it would send: nothing is sent.",
                            "Sale una tarjeta en la barra igual que con una alerta real, con tu tamaño calculado. «Probar short» te dice qué habría mandado: no se manda nada.")) {
                        Button(T.s("Send a test alert", "Enviar alerta de prueba")) { store.traderTest(); testDone = true }
                    }
                    Text(T.s("Agent Bar never places an order by itself: in Manual you place it, in Semi your tap is the confirmation. Try it on a demo or evaluation account first.",
                             "Agent Bar nunca pone una orden por su cuenta: en A mano la pones tú y en Semi tu toque es la confirmación. Pruébalo primero en una cuenta demo o de evaluación."))
                        .font(.callout).foregroundStyle(.secondary).padding(.top, 2)
                }
                .padding(.horizontal, 32).padding(.top, 26).padding(.bottom, 14)
            }
            Divider()
            HStack {
                Text(T.s("\(doneCount) of 6 ready", "\(doneCount) de 6 listos")).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button(T.s("All trading settings", "Todos los ajustes de trading"), action: openTradingSettings)
                Button(T.s("Done", "Listo"), action: finish).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 600, height: 680)
        .onChange(of: mode) { _, _ in store.watchAlerts() }
        .onReceive(tick) { _ in
            axOK = Sender.accessibilityGranted(prompt: false)
            tvInstalled = Self.tradingViewURL != nil
            tvRunning = Self.tradingViewRunning
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color(hex: 0x32d74b))
                .frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0x32d74b).opacity(0.12)))
            VStack(alignment: .leading, spacing: 4) {
                Text(T.s("Trader mode", "Modo trader")).font(.system(size: 22, weight: .bold))
                Text(T.s("Your TradingView alerts on the bar, with your size and your Brake. Six steps; each one ticks itself when it's done.",
                         "Tus alertas de TradingView en la barra, con tu tamaño y tu Freno. Seis pasos; cada uno se marca solo al hacerlo."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.bottom, 4)
    }

    private var tvText: String {
        if !tvInstalled { return T.s("Agent Bar reads the desktop app's alerts, not the browser's. Install it and sign in.", "Agent Bar lee las alertas de la app de escritorio, no las del navegador. Instálala e inicia sesión.") }
        return T.s("When you create an alert, tick «Show pop-up»: that's what Agent Bar reads. Keep TradingView open while you trade.",
                   "Al crear una alerta, marca «Mostrar ventana emergente»: es lo que lee Agent Bar. Deja TradingView abierto mientras operas.")
    }

    private var riskStep: some View {
        row(3, riskSet, T.s("Your risk per trade", "Tu riesgo por operación"),
            T.s("Each alert comes with the contracts that fit this risk and stop.", "Cada alerta llega con los contratos que caben en este riesgo y este stop.")) {
            if !riskSet { Button(T.s("That's my risk", "Es mi riesgo")) { riskInPercent = false; riskSet = true } }
        } extra: {
            HStack(spacing: 8) {
                Picker("", selection: $symbol) { ForEach(Trading.instruments) { Text($0.symbol).tag($0.symbol) } }.labelsHidden().frame(width: 84)
                field($risk, 76); Text("$").foregroundStyle(.secondary)
                Text(T.s("stop", "stop")).foregroundStyle(.secondary).padding(.leading, 6)
                field($stop, 56); Text(T.s("pts", "pts")).foregroundStyle(.secondary)
                Text(T.s("target", "objetivo")).foregroundStyle(.secondary).padding(.leading, 6)
                Stepper(value: $rr, in: 0...6, step: 0.5) { Text(rr == 0 ? "–" : "\(rr.formatted())R").monospacedDigit() }
                Spacer(minLength: 0)
            }.font(.system(size: 12))
            if let s = Trading.size(risk: risk, stopPoints: stop, instrument: instrument) {
                Text(s.contracts == 0
                     ? T.s("That stop doesn't fit: one \(instrument.symbol) risks \(Trading.money(s.riskPerContract)).", "Ese stop no cabe: un \(instrument.symbol) arriesga \(Trading.money(s.riskPerContract)).")
                     : T.s("\(s.contracts) \(instrument.symbol) · real risk \(Trading.money(s.realRisk))", "\(s.contracts) \(instrument.symbol) · riesgo real \(Trading.money(s.realRisk))"))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(s.contracts == 0 ? Color(hex: 0xff9f0a) : Color(hex: 0x32d74b))
            }
        }
        .onChange(of: risk) { _, _ in riskSet = true }
        .onChange(of: stop) { _, _ in riskSet = true }
    }

    private var guardStep: some View {
        row(4, guardOn, T.s("The Brake", "El Freno"),
            T.s("A ceiling of entries a day and a pause after each one. Closing and cancelling always work.",
                "Un tope de entradas al día y una pausa después de cada una. Cerrar y cancelar funcionan siempre.")) {
            Toggle("", isOn: $guardOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        } extra: {
            HStack(spacing: 14) {
                Stepper(value: $guardMax, in: 0...20) { Text(guardMax == 0 ? T.s("No entry limit", "Sin tope de entradas") : T.s("\(guardMax) entries a day", "\(guardMax) entradas al día")).monospacedDigit() }
                Stepper(value: $guardPause, in: 0...60) { Text(guardPause == 0 ? T.s("No pause", "Sin pausa") : T.s("\(guardPause) min pause", "\(guardPause) min de pausa")).monospacedDigit() }
            }.font(.system(size: 12))
        }
    }

    private var modeStep: some View {
        row(5, alertMode != .off, T.s("What to do with each alert", "Qué hacer con cada alerta"), alertMode.detail) {
            EmptyView()
        } extra: {
            Picker("", selection: $mode) { ForEach(Trading.AlertMode.allCases) { Text($0.title).tag($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 300)
        }
    }

    // MARK: piezas
    private func field(_ v: Binding<Double>, _ width: CGFloat) -> some View {
        TextField("", value: v, format: .number).textFieldStyle(.roundedBorder).frame(width: width).multilineTextAlignment(.trailing)
    }
    private func row<A: View>(_ n: Int, _ ok: Bool, _ title: String, _ why: String, @ViewBuilder action: () -> A) -> some View {
        row(n, ok, title, why, action: action) { EmptyView() }
    }
    private func row<A: View, E: View>(_ n: Int, _ ok: Bool, _ title: String, _ why: String, @ViewBuilder action: () -> A, @ViewBuilder extra: () -> E) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(ok ? Color.green : Color.primary.opacity(0.08)).frame(width: 22, height: 22)
                    if ok { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white) }
                    else { Text("\(n)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.secondary) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                action()
            }
            extra().padding(.leading, 34)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }
}
