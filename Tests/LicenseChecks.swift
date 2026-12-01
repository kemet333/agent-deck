import Foundation

/// Licencia de fundador (0.25): códigos firmados por Kemet (Node, Ed25519) que Agent Bar acepta sin conexión.
@main
struct LicenseChecks {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FALLA: \(what)") } }
    static func main() {
        // firmados con Node como hace el servidor de Kemet (clave de usar y tirar, solo para esta prueba)
        let pub = "Dq4dnhgJUKKGseLdn8N6JrqJtFTI1q/7MEW2/lQd07U="
        let valid = "KEMET-eyJ2IjoxLCJlIjoiYW5nZWxvQGV4YW1wbGUudGVzdCIsIm4iOiLDgW5nZWxvIiwieCI6MTgyNzk5MzYwMCwicCI6ImZvdW5kZXIifQ.dxkzOi0hQu-9uorUZzYSR1uORWZGV18joscZxp29MPEfiY4hHsu1rYJCY1A_7Ok2744oz4B31FbdZhTkScQbAw"
        let old = "KEMET-eyJ2IjoxLCJlIjoiYW5nZWxvQGV4YW1wbGUudGVzdCIsIm4iOiLDgW5nZWxvIiwieCI6MTcwMDAwMDAwMCwicCI6ImZvdW5kZXIifQ.G-ROR6KwFrwgLaqx4Q10X4dkigX43E67f2-f8Igof5goCp3x4lX12UGHE71cpSOnpxwFevtDRYoUqXFFtu2uCA"
        let g = FounderLicense.verify(valid, publicKey: pub)
        check(g?.email == "angelo@example.test" && g?.name == "Ángelo" && g?.plan == "founder", "se lee: \(String(describing: g))")
        check(g?.expires == Date(timeIntervalSince1970: 1827993600), "caducidad")
        check(FounderLicense.verify(old, publicKey: pub)?.expires ?? .distantFuture < Date(), "una caducada se lee, y quien llama ve que caducó")
        check(FounderLicense.verify(valid) == nil, "con la clave de producción, una firma de otra clave no vale")
        var bad = valid; bad.removeLast(); bad += valid.hasSuffix("A") ? "B" : "A"
        check(FounderLicense.verify(bad, publicKey: pub) == nil, "firma tocada")
        let parts = valid.dropFirst(6).split(separator: ".")
        let forged = "KEMET-" + Data("{\"v\":1,\"e\":\"x@y.z\",\"x\":4102444800}".utf8).base64EncodedString().replacingOccurrences(of: "=", with: "") + "." + parts[1]
        check(FounderLicense.verify(forged, publicKey: pub) == nil, "datos cambiados con la firma de otros")
        for junk in ["", "KEMET-", "KEMET-abc", "lemon-1234-5678", "KEMET-a.b.c"] { check(FounderLicense.verify(junk, publicKey: pub) == nil, "basura: \(junk)") }
        check(FounderLicense.verify("  " + valid + "\n", publicKey: pub) != nil, "con espacios al pegar")
        if failures == 0 { print("LICENSE_OK") } else { print("\(failures) fallos"); exit(1) }
    }
}
