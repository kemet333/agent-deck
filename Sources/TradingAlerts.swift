import AppKit
import ApplicationServices

/// Las alertas de TradingView que se ven ahora (0.24): la ventana emergente de una alerta que acaba de saltar y el registro de
/// alertas. Solo lee, por Accesibilidad, con TradingView abierto y a la vista. Cada texto se devuelve tal cual; quien llama
/// decide qué es nuevo. Las órdenes armadas lo usan para encadenar «SMT bajista diario → CISD».
@MainActor
enum TradingAlerts {
    private static func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
    private static func str(_ e: AXUIElement, _ a: String) -> String {
        if let s = attr(e, a) as? String { return s }; if let l = attr(e, a) as? [String] { return l.joined(separator: " ") }; return ""
    }
    /// Contenedores de TradingView que son una alerta: la ventana emergente («toast», «popup» de alerta) o una fila del registro.
    static let containerHints = ["toast", "alert-dialog", "alertDialog", "notification", "log-item", "logItem", "alert-item", "alertItem", "fired"]
    static func read() -> [String] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Trading.tradingView[0]).first, AXIsProcessTrusted() else { return [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let wins = attr(ax, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        var out: [String] = [], seen = 0
        func text(of e: AXUIElement, depth: Int) -> String {
            guard depth < 12 else { return "" }
            var parts = [str(e, kAXValueAttribute), str(e, kAXTitleAttribute)].filter { !$0.isEmpty }
            if let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] { for k in kids { let t = text(of: k, depth: depth + 1); if !t.isEmpty { parts.append(t) } } }
            return parts.joined(separator: " ")
        }
        func walk(_ e: AXUIElement, _ d: Int) {
            guard d < 60, seen < 20_000 else { return }; seen += 1
            let classes = str(e, "AXDOMClassList").lowercased()
            if containerHints.contains(where: { classes.contains($0.lowercased()) }) {
                let t = text(of: e, depth: 0).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty, t.count < 600 { out.append(t) }
                return
            }
            if let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] { for k in kids { walk(k, d + 1) } }
        }
        for w in wins { walk(w, 0) }
        return out
    }
}
