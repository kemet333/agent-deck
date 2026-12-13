import AppKit
import SwiftUI

/// Ajustes → Trading (0.21): preparar TradingView, el pack Trader y la calculadora de contratos por riesgo.
@MainActor
struct TradingPane: View {
    @ObservedObject var store: DeskStore
    var actions = DashboardActions()
    @AppStorage("tradeSymbol") private var symbol = "MNQ"
    @AppStorage("tradeRiskMode") private var riskInPercent = false
    @AppStorage("tradeRisk") private var risk = 200.0
    @AppStorage("tradeBalance") private var balance = 50_000.0
    @AppStorage("tradePercent") private var percent = 0.5
    @AppStorage("tradeStop") private var stop = 20.0
    @AppStorage("tradeRR") private var rr = 2.0
    @AppStorage("tradeSendAlone") private var sendAlone = false
    @AppStorage("tradeGuardOn") private var guardOn = false
    @AppStorage("tradeGuardMax") private var guardMax = 3
    @AppStorage("tradeGuardPause") private var guardPause = 5
    @AppStorage("tradeAlertMode") private var alertMode = Trading.AlertMode.off.rawValue
    @State private var guardState = Trading.guardState
    @ObservedObject private var copilot = CopilotLive.shared
    @AppStorage("copilotOn") private var copilotOn = true
    @AppStorage("copilotRail") private var copilotRail = true
    @AppStorage("copilotRailRight") private var copilotRailRight = false
    @AppStorage("copilotLevelAlerts") private var copilotLevels = true
    @AppStorage("copilotNewsAlerts") private var copilotNews = true
    @State private var pastedKey = ""
    @ObservedObject private var recorder = TradeRecorder.shared
    @AppStorage("recordTrades") private var recordTrades = false

    private var instrument: Trading.Instrument { Trading.instruments.first { $0.symbol == symbol } ?? Trading.instruments[0] }
    private var dollars: Double { riskInPercent ? Trading.risk(percent: percent, of: balance) : risk }
    private func pack(_ id: String) -> GalleryPack? { GalleryStore.shared.packs.first { $0.id == id } ?? GalleryStore.bundled.first { $0.id == id } }
    private var hasPack: Bool { store.keys.contains { $0.apps.contains(Trading.tradingView[0]) } }
    private var hasOrderKeys: Bool { store.keys.contains { KeyText.steps($0.text).contains { $0.order != nil } } }
    /// Quien ya tenía el pack de antes (0.21) recibe solo las dos teclas nuevas, sin repetir las demás.
    private func addOrderKeys() {
        for (label, text, icon) in [(T.s("Buy by risk", "Compra por riesgo"), T.s("{order buy}", "{orden compra}"), "bolt.circle.fill"),
                                    (T.s("Sell by risk", "Vende por riesgo"), T.s("{order sell}", "{orden vende}"), "bolt.horizontal.circle.fill")] {
            var k = DeskKey(label: label, text: text, sendEnter: false, icon: icon)
            k.apps = Trading.tradingView
            store.add(k)
        }
    }
    private var hasTradovate: Bool { store.keys.contains { $0.apps.contains(Trading.tradovateWeb) } }
    private var today: Trading.GuardState { Trading.today(guardState, now: Date()) }

    private var copilotStatus: String {
        if let p = copilot.problem { return p }
        let codes = (copilot.feed?.markets.keys.sorted() ?? []).joined(separator: ", ")
        if let t = copilot.tab { return T.s("\(codes.isEmpty ? "No gamma yet" : "Gamma for " + codes); chart \(t.symbol)", "\(codes.isEmpty ? "Aún sin gamma" : "Gamma de " + codes); gráfico \(t.symbol)") }
        return codes.isEmpty ? T.s("Waiting for the first data", "Esperando los primeros datos") : T.s("Gamma for \(codes); open TradingView", "Gamma de \(codes); abre TradingView")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            // 0. modo trader (0.25): las alertas de TradingView en la barra, con tu tamaño y el Freno
            DashSection(title: T.s("TradingView alerts", "Alertas de TradingView"), footer: (Trading.AlertMode(rawValue: alertMode) ?? .off).detail
                        + T.s(" Agent Bar reads the pop-ups of TradingView for Mac.", " Agent Bar lee las ventanas emergentes de TradingView para Mac.")) {
                DashRow(title: T.s("Trader mode", "Modo trader"), detail: T.s("Six steps, two minutes", "Seis pasos, dos minutos"), symbol: "sparkles") {
                    Button(T.s("Set up…", "Configurar…"), action: actions.openTrader).controlSize(.small)
                }
                DashRow(title: T.s("Each alert", "Cada alerta"), detail: T.s("What the bar does when one fires", "Lo que hace la barra cuando salta una"), symbol: "bell.badge.fill") {
                    Picker("", selection: $alertMode) { ForEach(Trading.AlertMode.allCases) { Text($0.title).tag($0.rawValue) } }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                }
                DashRow(title: T.s("Test alert", "Alerta de prueba"), detail: T.s("A card like a real one; nothing is sent", "Una tarjeta como una real; no se manda nada"), symbol: "testtube.2", divider: false) {
                    Button(T.s("Send", "Enviar")) { store.traderTest() }.controlSize(.small)
                }
            }

            // 0b. copiloto de Kemet (0.26): gamma y noticias junto a TradingView
            DashSection(title: T.s("Kemet copilot", "Copiloto de Kemet"), footer: T.s(
                "Context, not signals: it never buys or sells. Gamma comes from Kemet Intelligence (delayed option chains) and the price from your own TradingView.",
                "Contexto, no señales: nunca compra ni vende. El gamma viene de Kemet Intelligence (cadenas de opciones con retraso) y el precio, de tu propio TradingView.")) {
                if copilot.connected {
                    DashRow(title: T.s("Connected to Kemet", "Conectado a Kemet"), detail: copilotStatus, symbol: "dot.radiowaves.left.and.right") {
                        Toggle("", isOn: $copilotOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                    DashRow(title: T.s("Gamma rail", "Riel de gamma"), detail: T.s("Over TradingView's chart while it's in front", "Sobre el gráfico de TradingView mientras está delante"), symbol: "chart.bar.doc.horizontal") {
                        HStack(spacing: 8) {
                            Picker("", selection: $copilotRailRight) { Text(T.s("Left", "Izquierda")).tag(false); Text(T.s("Right", "Derecha")).tag(true) }
                                .pickerStyle(.segmented).labelsHidden().frame(width: 150).disabled(!copilotRail)
                            Toggle("", isOn: $copilotRail).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }
                    }
                    DashRow(title: T.s("Level alerts", "Avisos de niveles"), detail: T.s("Near a wall, the 0DTE strike or crossing the pivot", "Cerca de un muro, del strike 0DTE o al cruzar el pivote"), symbol: "scope") {
                        Toggle("", isOn: $copilotLevels).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                    DashRow(title: T.s("News alerts", "Avisos de noticias"), detail: T.s("10 and 2 min before high impact, and the figure when it's out", "A 10 y 2 min de las de alto impacto, y el dato al salir"), symbol: "newspaper") {
                        Toggle("", isOn: $copilotNews).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                    DashRow(title: T.s("Disconnect", "Desconectar"), detail: T.s("Removes the key from this Mac", "Quita la clave de este Mac"), symbol: "xmark.circle", divider: false) {
                        Button(T.s("Disconnect", "Desconectar")) { copilot.disconnect() }.controlSize(.small)
                    }
                } else {
                    DashRow(title: T.s("Connect from Kemet", "Conectar desde Kemet"), detail: copilot.problem ?? T.s("In the Kemet app: More → Agent Bar. One click.", "En la app de Kemet: More → Agent Bar. Un clic."), symbol: "link") {
                        Button(T.s("Open Kemet", "Abrir Kemet")) { NSWorkspace.shared.open(CopilotLive.base) }.controlSize(.small)
                    }
                    DashRow(title: T.s("Or paste the key", "O pega la clave"), detail: "kab_…", symbol: "key.fill", divider: false) {
                        HStack(spacing: 6) {
                            SecureField("kab_…", text: $pastedKey).textFieldStyle(.roundedBorder).frame(width: 170)
                            Button(T.s("Save", "Guardar")) { if copilot.connect(key: pastedKey) { pastedKey = "" } }.controlSize(.small).disabled(pastedKey.isEmpty)
                        }
                    }
                }
            }
            .onChange(of: copilotOn) { _, on in if on { copilot.start() } else { copilot.stop() } }

            // 0c. grabar las operaciones (0.27): de la entrada a la salida, al Journal y con análisis
            DashSection(title: T.s("Record my trades", "Grabar mis operaciones"), footer: T.s(
                "While a position is open in TradingView's account manager, Agent Bar records the chart (from 30 s before to 15 s after). When it closes, the video stays in Movies → Agent Bar and goes to your Kemet Journal, which reviews it with your own AI key. Nothing is recorded without an open trade.",
                "Mientras hay una posición abierta en el gestor de cuentas de TradingView, Agent Bar graba el gráfico (de 30 s antes a 15 s después). Al cerrarla, el vídeo se queda en Películas → Agent Bar y va a tu Journal de Kemet, que lo analiza con tu propia clave de IA. Sin operación abierta no se guarda nada.")) {
                DashRow(title: T.s("Record and send to the Journal", "Grabar y enviar al Journal"), detail: recorder.problem ?? (recordTrades ? recorder.status : T.s("Off", "Apagado")), symbol: "record.circle") {
                    Toggle("", isOn: $recordTrades).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                if recordTrades && !TradeRecorder.screenAllowed {
                    DashRow(title: T.s("Screen Recording", "Grabación de pantalla"), detail: T.s("macOS asks once. Turn on Agent Bar and reopen it.", "macOS lo pide una vez. Activa Agent Bar y vuelve a abrirla."), symbol: "rectangle.dashed.badge.record") {
                        Button(T.s("Open settings", "Abrir ajustes")) { CGRequestScreenCaptureAccess(); DoctorLive.openPrivacy("Privacy_ScreenCapture") }.controlSize(.small)
                    }
                }
                if recordTrades && !copilot.connected {
                    DashRow(title: T.s("Connect to Kemet", "Conecta con Kemet"), detail: T.s("The recordings go to your Journal with the copilot's key.", "Las grabaciones van a tu Journal con la clave del copiloto."), symbol: "link") {
                        Button(T.s("Open Kemet", "Abrir Kemet")) { NSWorkspace.shared.open(CopilotLive.base) }.controlSize(.small)
                    }
                }
                DashRow(title: T.s("Your recordings", "Tus grabaciones"), detail: recorder.lastDone ?? (TradeRecorder.pendingCount > 0 ? T.s("\(TradeRecorder.pendingCount) waiting to be sent", "\(TradeRecorder.pendingCount) esperando a enviarse") : T.s("Movies → Agent Bar → Operaciones", "Películas → Agent Bar → Operaciones")), symbol: "film.stack", divider: false) {
                    Button(T.s("Show", "Ver")) {
                        try? FileManager.default.createDirectory(at: TradeRecorder.moviesFolder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(TradeRecorder.moviesFolder)
                    }.controlSize(.small)
                }
            }
            .onChange(of: recordTrades) { _, on in recorder.setEnabled(on) }

            // 1. calculadora
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(T.s("Position size", "Tamaño de la posición")).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Picker("", selection: $symbol) { ForEach(Trading.instruments) { Text("\($0.symbol) · \($0.name)").tag($0.symbol) } }.labelsHidden().frame(width: 220)
                }
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("", selection: $riskInPercent) { Text(T.s("Risk $", "Riesgo $")).tag(false); Text(T.s("Risk %", "Riesgo %")).tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 170)
                        if riskInPercent {
                            HStack(spacing: 6) { field($percent, width: 60); Text(T.s("% of", "% de")).foregroundStyle(.secondary); field($balance, width: 90); Text("$").foregroundStyle(.secondary) }
                        } else {
                            HStack(spacing: 6) { field($risk, width: 90); Text(T.s("$ per trade", "$ por operación")).foregroundStyle(.secondary) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(T.s("Stop", "Stop")).font(.system(size: 11)).foregroundStyle(.secondary)
                        HStack(spacing: 6) { field($stop, width: 70); Text(T.s("points", "puntos")).foregroundStyle(.secondary) }
                    }
                }.font(.system(size: 12))
                if let s = Trading.size(risk: dollars, stopPoints: stop, instrument: instrument) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(s.contracts)").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(s.contracts == 0 ? Color(hex: 0xff9f0a) : Color(hex: 0x32d74b))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.contracts == 1 ? T.s("contract of \(instrument.symbol)", "contrato de \(instrument.symbol)") : T.s("contracts of \(instrument.symbol)", "contratos de \(instrument.symbol)")).font(.system(size: 13, weight: .medium))
                            Text(s.contracts == 0
                                 ? T.s("The stop is too wide for that risk: one contract risks \(Trading.money(s.riskPerContract)).", "El stop es demasiado amplio para ese riesgo: un contrato arriesga \(Trading.money(s.riskPerContract)).")
                                 : T.s("Real risk \(Trading.money(s.realRisk)) · \(s.stopTicks) ticks × \(Trading.money(instrument.tickValue)) per contract", "Riesgo real \(Trading.money(s.realRisk)) · \(s.stopTicks) ticks × \(Trading.money(instrument.tickValue)) por contrato"))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0x32d74b).opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(hex: 0x32d74b).opacity(0.2), lineWidth: 0.5))

            // 2. la orden por riesgo
            DashSection(title: T.s("Order by risk", "Orden por riesgo"), footer: T.s("The «Buy by risk» and «Sell by risk» keys fill TradingView's ticket at market with the contracts from the calculator, the stop above in ticks and the target. By voice, with TradingView in front: «buy with a stop of 18», «sell stop 12 target 3». Before sending, Agent Bar reads the ticket back: if it doesn't say exactly that, nothing is sent. Try it on a demo account first.",
                                                                                   "Las teclas «Compra por riesgo» y «Vende por riesgo» rellenan el ticket de TradingView a mercado con los contratos de la calculadora, el stop de arriba en ticks y el objetivo. Por voz, con TradingView delante: «compra con stop de 18», «vende stop 12 objetivo 3». Antes de mandar, Agent Bar vuelve a leer el ticket: si no dice exactamente eso, no se manda nada. Pruébalo primero en una cuenta demo.")) {
                DashRow(title: T.s("Target", "Objetivo"), detail: rr == 0 ? T.s("No target", "Sin objetivo") : T.s("\(rr.formatted()) × the risk", "\(rr.formatted()) × el riesgo"), symbol: "target") {
                    Stepper("", value: $rr, in: 0...6, step: 0.5).labelsHidden()
                }
                DashRow(title: T.s("Send by itself", "Enviar sola"), detail: sendAlone ? T.s("One key and the order goes in", "Una tecla y la orden entra") : T.s("It fills the ticket; you press the button", "Rellena el ticket; el botón lo pulsas tú"), symbol: "bolt.fill", divider: false) {
                    Toggle("", isOn: $sendAlone).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }

            // 3. el Freno
            DashSection(title: T.s("Brake", "Freno"), footer: T.s("Counts every buy, sell or reverse key in TradingView or Tradovate. Closing and cancelling always work. The trading day starts at \(Trading.clock(Trading.nextSession(after: Date()))) (18:00 New York).",
                                                                   "Cuenta cada tecla de comprar, vender o invertir en TradingView o Tradovate. Cerrar y cancelar funcionan siempre. El día de trading empieza a las \(Trading.clock(Trading.nextSession(after: Date()))) (18:00 de Nueva York).")) {
                DashRow(title: T.s("Brake on", "Freno activo"), detail: T.s("When it says stop, the entry keys do nothing", "Cuando dice basta, las teclas de entrada no hacen nada"), symbol: "hand.raised.fill") {
                    Toggle("", isOn: $guardOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                DashRow(title: T.s("Entries per day", "Entradas al día"), detail: guardMax == 0 ? T.s("No limit", "Sin límite") : T.s("At most \(guardMax)", "Como mucho \(guardMax)"), symbol: "number") {
                    Stepper("", value: $guardMax, in: 0...20).labelsHidden()
                }
                DashRow(title: T.s("Pause between entries", "Pausa entre entradas"), detail: guardPause == 0 ? T.s("None", "Ninguna") : T.s("\(guardPause) min after each entry", "\(guardPause) min tras cada entrada"), symbol: "timer") {
                    Stepper("", value: $guardPause, in: 0...60).labelsHidden()
                }
                DashRow(title: T.s("Today", "Hoy"), detail: today.closed
                        ? T.s("Day closed: entry keys back at \(Trading.clock(Trading.nextSession(after: Date())))", "Día cerrado: las teclas de entrada vuelven a las \(Trading.clock(Trading.nextSession(after: Date())))")
                        : (today.count == 1 ? T.s("1 entry", "1 entrada") : T.s("\(today.count) entries", "\(today.count) entradas")) + (guardOn && guardMax > 0 ? T.s(" of \(guardMax)", " de \(guardMax)") : ""),
                        symbol: "calendar", divider: false) {
                    Button(T.s("I'm done for today", "He terminado por hoy")) {
                        Trading.guardState = Trading.closeDay(Trading.guardState, now: Date()); guardState = Trading.guardState; guardOn = true
                    }.controlSize(.small).disabled(today.closed)
                }
            }

            // 3. packs
            DashSection(title: T.s("Trading keys", "Teclas de trading"), footer: T.s("They only act with their platform in front; anywhere else they do nothing. Pressing Buy again is how you scale in. TradingView has no shortcut to close, reverse or cancel; Tradovate does.",
                                                                                         "Solo actúan con su plataforma delante; en otro sitio no hacen nada. Promediar es pulsar otra vez Compra (o Vende). TradingView no tiene atajo para cerrar, invertir ni cancelar; Tradovate sí.")) {
                DashRow(title: "TradingView", detail: T.s("Buy and sell at market or limit with your preset, center the DOM", "Compra y vende a mercado o límite con tu orden preestablecida, centra el DOM"), symbol: "chart.line.uptrend.xyaxis") {
                    if hasPack && !hasOrderKeys {
                        Button(T.s("Add «by risk» keys", "Añadir «por riesgo»")) { addOrderKeys() }.controlSize(.small)
                    } else {
                        Button(hasPack ? T.s("Added", "Añadido") : T.s("Add…", "Añadir…")) { if let p = pack("trader-tradingview") { actions.offerPack(p.pack(spanish: T.es)) } }
                            .controlSize(.small).disabled(hasPack || pack("trader-tradingview") == nil)
                    }
                }
                DashRow(title: T.s("Tradovate (web)", "Tradovate (web)"), detail: T.s("Buy, sell, reverse, close and cancel, in the browser tab where Tradovate is open", "Compra, vende, invierte, cierra y cancela, en la pestaña del navegador con Tradovate"), symbol: "arrow.left.arrow.right", divider: false) {
                    Button(hasTradovate ? T.s("Added", "Añadido") : T.s("Add…", "Añadir…")) { if let p = pack("trader-tradovate") { actions.offerPack(p.pack(spanish: T.es)) } }
                        .controlSize(.small).disabled(hasTradovate || pack("trader-tradovate") == nil)
                }
            }

            // 4. preparar Tradovate
            DashSection(title: T.s("Set up Tradovate once", "Prepara Tradovate una vez"), footer: T.s("Agent Bar only presses Tradovate's own hotkeys, and only when the front browser window is Tradovate. Try it on a demo account first.",
                                                                                                   "Agent Bar solo pulsa los atajos de Tradovate, y solo si la ventana del navegador de delante es Tradovate. Pruébalo primero en una cuenta demo.")) {
                step(1, T.s("Open Tradovate in your browser (trader.tradovate.com) and go to Settings → Hotkeys.", "Abre Tradovate en el navegador (trader.tradovate.com) y entra en Ajustes → Hotkeys."))
                step(2, T.s("Assign ⇧B to buy at market and ⇧S to sell at market, with the quantity from the calculator above.", "Pon ⇧B a comprar a mercado y ⇧S a vender a mercado, con la cantidad de la calculadora de arriba."))
                step(3, T.s("Assign ⇧R to reverse, ⇧X to exit the position and ⇧C to cancel all orders.", "Pon ⇧R a invertir, ⇧X a salir de la posición y ⇧C a cancelar todas las órdenes."), divider: false)
            }

            // 5. preparar TradingView
            DashSection(title: T.s("Set up TradingView once", "Prepara TradingView una vez"), footer: T.s("Try it on a demo account first. Agent Bar only presses TradingView's own shortcuts: the order, its size and its brackets are TradingView's.",
                                                                                                         "Pruébalo primero en una cuenta demo. Agent Bar solo pulsa los atajos de TradingView: la orden, su tamaño y sus brackets son los de TradingView.")) {
                step(1, T.s("Connect your broker (Tradovate) in TradingView's Trading Panel.", "Conecta tu bróker (Tradovate) en el panel de Trading de TradingView."))
                step(2, T.s("Open an order with your stop and target and save it as an order preset. It keeps the exits, not the quantity: name it like «MES · SL 75 · TP 151».", "Abre una orden con tu stop y tu objetivo y guárdala como orden preestablecida. Guarda las salidas, no la cantidad: ponle un nombre como «MES · SL 75 · TP 151»."))
                step(3, T.s("Apply that preset to the chart's Buy/Sell buttons.", "Aplica esa orden preestablecida a los botones Comprar/Vender del gráfico."))
                step(4, T.s("Choose «Place orders without confirmation» to fire with one key, or keep confirmation while you learn.", "Elige «Colocar órdenes sin confirmación» para disparar con una tecla, o deja la confirmación mientras aprendes."), divider: false)
            }
        }
        .onAppear { GalleryStore.shared.refresh(); guardState = Trading.guardState }
        .onChange(of: alertMode) { _, _ in store.watchAlerts() }
        .onChange(of: store.tradeGuardTick) { _, _ in guardState = Trading.guardState }
    }

    private func field(_ v: Binding<Double>, width: CGFloat) -> some View {
        TextField("", value: v, format: .number).textFieldStyle(.roundedBorder).frame(width: width).multilineTextAlignment(.trailing)
    }
    private func step(_ n: Int, _ text: String, divider: Bool = true) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text("\(n)").font(.system(size: 11, weight: .bold, design: .rounded)).frame(width: 20, height: 20)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).padding(.vertical, 10)
            if divider { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 46) }
        }
    }
}
