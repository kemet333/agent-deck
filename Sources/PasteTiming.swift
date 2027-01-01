import Foundation

/// Cuándo devolver el portapapeles después de pegar (0.19.1). Antes se devolvía a los ~0,6 s fijos y, si el chat iba
/// lento (Claude o ChatGPT escribiendo una respuesta), leía el portapapeles cuando ya se había devuelto y pegaba lo que
/// hubiera antes en lugar del dictado. Ahora el texto se da «a demanda» y se sabe cuándo lo lee la app de destino:
/// se devuelve 0,3 s después de esa lectura (y nunca antes de que haya entrado el Intro).
enum PasteTiming {
    /// - tap: cuándo se pulsó ⌘V · firstRead: la primera vez que alguien pidió el texto · settle: lo mínimo (Intro incluido).
    static func restoreAt(tap: Date, firstRead: Date?, settle: TimeInterval) -> Date {
        let floor = tap.addingTimeInterval(settle)
        // nadie lo ha leído aún: el chat está ocupado; se espera hasta 8 s a que lo lea
        guard let r = firstRead else { return tap.addingTimeInterval(max(settle, 8)) }
        // lo leyó tras el ⌘V: es el pegado
        if r >= tap.addingTimeInterval(-0.02) { return max(floor, r.addingTimeInterval(0.3)) }
        // lo leyó antes del ⌘V (un gestor de portapapeles): no sabemos cuándo pega el chat; margen amplio
        return tap.addingTimeInterval(max(settle, 3))
    }

    // Los avisos de un pegado rápido que falla, (inglés, español): el hueco de la barra es de una línea (34 caracteres como mucho).
    static let noPermission = (en: "Accessibility permission missing", es: "Falta permiso de Accesibilidad")
    static let noClipboard = (en: "Not typed: clipboard failed", es: "No escrito: falló el portapapeles")
    // Un dictado que no ha llegado al chat: queda copiado y la barra dice cómo recuperarlo.
    static let undelivered = (en: "Not typed: paste it with ⌘V", es: "No escrito: pégalo con ⌘V")

    /// Cómo acabó un pegado rápido (las teclas de la barra): si nadie lee el texto, no cuenta como hecho.
    enum Outcome: Equatable {
        case delivered, unread, notPressed
        /// El aviso del fallo; nil si se entregó.
        var notice: (en: String, es: String)? {
            switch self {
            case .delivered: return nil
            case .unread: return (en: "Not typed: click in the chat", es: "No escrito: haz clic en el chat")
            case .notPressed: return (en: "Not typed: ⌘V didn't work", es: "No escrito: no se pudo pulsar ⌘V")
            }
        }
    }
    /// - pressed: se pudo pulsar ⌘V · read: alguien pidió el texto.
    static func outcome(pressed: Bool, read: Bool) -> Outcome {
        guard pressed else { return .notPressed }
        return read ? .delivered : .unread
    }
}
