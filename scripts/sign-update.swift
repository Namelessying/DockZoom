// Builds a detached publisher signature. Never exports the signing key.
// Run from the repository root with bash scripts/sign-update.sh.
import Foundation
import Security

@main
struct SignUpdate {
    private static let tag = Data("com.dockzoom.update-signing.p256.v1".utf8)
    private static let publicURL = URL(fileURLWithPath: "Support/UpdatePublicKey.txt")

    static func fail(_ text: String) -> Never {
        FileHandle.standardError.write(Data((text + "\n").utf8))
        exit(1)
    }

    static func signingKey(create: Bool) -> SecKey {
        let query: [CFString: Any] = [kSecClass: kSecClassKey, kSecAttrApplicationTag: tag,
                                     kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                                     kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecReturnRef: true,
                                     kSecMatchLimit: kSecMatchLimitOne]
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecSuccess, let item { return item as! SecKey }
        guard result == errSecItemNotFound, create,
              !FileManager.default.fileExists(atPath: publicURL.path) else {
            fail("本机没有匹配的 DockZoom 更新签名密钥，未覆盖已有公钥。Keychain \(result)")
        }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
            kSecAttrLabel: "DockZoom Update Signing v1",
            kSecPrivateKeyAttrs: [kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag,
                                  kSecAttrIsExtractable: false] as [CFString: Any]
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            fail("无法在钥匙串中生成 DockZoom 发布签名密钥。")
        }
        return key
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 2 else { fail("用法: --initialize 或 <version> <path-to-dmg>") }
        let initialize = args[1] == "--initialize"
        let key = signingKey(create: initialize)
        var error: Unmanaged<CFError>?
        guard let publicKey = SecKeyCopyPublicKey(key),
              let bytes = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            fail("无法读取发布公钥。")
        }
        if initialize && !FileManager.default.fileExists(atPath: publicURL.path) {
            try bytes.base64EncodedData().write(to: publicURL, options: .withoutOverwriting)
        }
        guard let pinned = try? Data(contentsOf: publicURL), pinned == bytes.base64EncodedData() else {
            fail("本机发布密钥与项目公钥不匹配。")
        }
        if initialize { print("已验证发布公钥，签名私钥保留在本机钥匙串。"); return }
        guard args.count == 3 else { fail("用法: <version> <path-to-dmg>") }
        let url = URL(fileURLWithPath: args[2])
        let data = try Data(contentsOf: url)
        let message = UpdateSignature.message(for: data, version: args[1])
        guard let der = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data? else {
            fail("发布包签名失败。")
        }
        let detached = der.base64EncodedData()
        guard UpdateSignature.isValid(detached, for: data, version: args[1], publicKey: bytes) else {
            fail("发布包验签失败。")
        }
        try detached.write(to: url.appendingPathExtension("sig"), options: .atomic)
        print("已生成并验证 \(url.lastPathComponent).sig")
    }
}
