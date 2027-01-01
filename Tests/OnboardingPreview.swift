import AppKit
import SwiftUI

// Capturas del tutorial de Mac (OnboardingView) a PNG, sin enseñar ninguna ventana. Los datos van a una carpeta temporal
// (AGENT_DECK_FOLDER, la pone test.sh): sin AppDelegate, atajos, micrófono, red ni peticiones de permisos.
// Uso: OnboardingPreview <carpeta de salida> -appLanguage <es|en>   → imprime la ruta de cada PNG.
@main
@MainActor
struct OnboardingPreview {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count > 1, ProcessInfo.processInfo.environment["AGENT_DECK_FOLDER"]?.isEmpty == false else {
            print("FAIL: faltan la carpeta de salida o AGENT_DECK_FOLDER"); exit(1)
        }
        // sin sesión gráfica (SSH, CI) no se puede dibujar: se avisa y no cuenta como fallo
        guard CGSessionCopyCurrentDictionary() != nil else {
            print("AVISO: sin sesión gráfica; no se han hecho las capturas del tutorial"); return
        }
        let out = URL(fileURLWithPath: args[1], isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .aqua)
        let store = DeskStore()
        let voice = VoiceController(storage: VoiceStorage(folder: DeskStore.folder), keyProvider: { "" }, microphonePermission: { false }, frontApp: { ("Preview", "test.synthetic") })
        for page in [0, 7] {
            // con openTrader y openPro, como en la app: la primera página incluye las filas del modo trader y de fundadores
            let view = OnboardingView(store: store, voice: voice, connectClaude: {}, openTrader: {}, openPro: {}, changeLanguage: { _ in }, finish: {}, page: page)
                .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5)) // SwiftUI termina de colocar el contenido
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                print("AVISO: esta máquina no puede dibujar; no se han hecho las capturas del tutorial"); return
            }
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                print("FAIL: no se pudo crear el PNG de la página \(page)"); exit(1)
            }
            let file = out.appendingPathComponent("tutorial-\(T.es ? "es" : "en")-\(page).png")
            try png.write(to: file, options: .atomic)
            print(file.path)
        }
    }
}
