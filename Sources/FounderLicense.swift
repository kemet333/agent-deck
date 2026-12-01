import CryptoKit
import Foundation

/// Licencia de fundador de Kemet Automate (0.25, Diego 01/12/2026): un año de Agent Bar Pro, con Agent Bar for Traders,
/// para quien entró en Kemet Automate. Kemet la firma (Ed25519) al terminar el onboarding en kemet-capital.com/welcome y
/// Agent Bar la comprueba aquí, sin conexión y sin tienda: «KEMET-<datos>.<firma>», los datos en base64url con
/// {"v":1,"e":correo,"n":nombre,"x":caduca (segundos Unix),"p":"founder"}. La firma es sobre el texto base64url tal cual.
enum FounderLicense {
    /// La pública del par que guarda Kemet (AGENTBAR_LICENSE_PRIVATE_KEY en el servidor).
    static let publicKey = "wiyMkBSfCov3nvp6AWXRdtHGm/G/hkrdCoI2ggYiiEw="
    static let prefix = "KEMET-"

    struct Grant: Equatable { var email: String; var name: String; var expires: Date; var plan: String }

    static func base64url(_ s: Substring) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    /// La licencia si la firma es de Kemet; caducada o no, eso lo decide quien llama con `expires`.
    static func verify(_ raw: String, publicKey: String = FounderLicense.publicKey) -> Grant? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix(prefix), key.count < 2000 else { return nil }
        let parts = key.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let sig = base64url(parts[1]), let body = base64url(parts[0]),
              let pk = Data(base64Encoded: publicKey), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pk),
              pub.isValidSignature(sig, for: Data(parts[0].utf8)),
              let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              (j["v"] as? Int) == 1, let x = j["x"] as? Double ?? (j["x"] as? Int).map(Double.init) else { return nil }
        return Grant(email: j["e"] as? String ?? "", name: j["n"] as? String ?? "", expires: Date(timeIntervalSince1970: x), plan: j["p"] as? String ?? "founder")
    }
}
