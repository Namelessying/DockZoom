import CryptoKit
import Foundation

/// Shared with the offline signing tool. Only the public key ships in the bundle.
enum UpdateSignature {
    static func message(for image: Data, version: String) -> Data {
        let digest = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        return Data("DockZoom macOS update v1\n\(version)\n\(digest)\n".utf8)
    }

    static func isValid(_ signature: Data, for data: Data, version: String, publicKey: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let encoded = String(data: signature, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let der = Data(base64Encoded: encoded),
              let value = try? P256.Signing.ECDSASignature(derRepresentation: der) else { return false }
        return key.isValidSignature(value, for: message(for: data, version: version))
    }
}
