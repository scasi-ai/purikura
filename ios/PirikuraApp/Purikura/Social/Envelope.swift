import CryptoKit
import Foundation
import PirikuraCore
import Security

/// End-to-end encryption for circle posts, comments and Take turns pieces (docs/identity-circles.md §2): each item
/// gets a fresh content key sealed with ChaCha20-Poly1305, and that key is HPKE-sealed for every device of every
/// recipient (X25519, HKDF-SHA256, ChaCha20-Poly1305). The context is bound as associated data so the server can't
/// move ciphertext between places. The server only ever sees bytes.
enum DeviceKeys {
    private static let account = "pk.device.x25519"

    /// This device's private key, kept in the Keychain on this device only; made on first use.
    static func privateKey() -> Curve25519.KeyAgreement.PrivateKey {
        if let data = read(), let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) { return key }
        let key = Curve25519.KeyAgreement.PrivateKey()
        write(key.rawRepresentation)
        return key
    }

    static var publicKey: Data { privateKey().publicKey.rawRepresentation }
    static var keyId: String { SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined().prefix(32).description }

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Pirikura", kSecAttrAccount as String: account,
         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    }

    private static func read() -> Data? {
        var q = query()
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    private static func write(_ data: Data) {
        SecItemDelete(query() as CFDictionary)
        var q = query()
        q[kSecValueData as String] = data
        SecItemAdd(q as CFDictionary, nil)
    }
}

struct Envelope: Codable {
    struct Recipient: Codable { let keyId: String; let enc: Data; let sealedKey: Data }
    let v: Int
    let box: Data
    let recipients: [Recipient]

    static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    /// Seals `plaintext` for every device key given (the sender's own other devices included by the caller).
    static func seal(_ plaintext: Data, to keys: [DeviceKey], context: String) throws -> Data {
        let contentKey = SymmetricKey(size: .bits256)
        let box = try ChaChaPoly.seal(plaintext, using: contentKey, authenticating: Data(context.utf8)).combined
        let raw = contentKey.withUnsafeBytes { Data($0) }
        var recipients: [Recipient] = []
        var all = keys
        if !all.contains(where: { $0.keyId == DeviceKeys.keyId }) {
            all.append(DeviceKey(deviceId: "me", suite: "x25519", publicKey: DeviceKeys.publicKey.base64EncodedString(), keyId: DeviceKeys.keyId))
        }
        for key in all where key.suite == "x25519" {
            guard let pub = Data(base64Encoded: key.publicKey), let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub) else { continue }
            var sender = try HPKE.Sender(recipientKey: recipient, ciphersuite: suite, info: Data(context.utf8))
            let sealed = try sender.seal(raw, authenticating: Data(context.utf8))
            recipients.append(Recipient(keyId: key.keyId, enc: sender.encapsulatedKey, sealedKey: sealed))
        }
        return try JSONEncoder().encode(Envelope(v: 1, box: box, recipients: recipients))
    }

    static func open(_ data: Data, context: String) throws -> Data { try openWithKey(data, context: context).plaintext }

    /// Opens an envelope and also hands back its content key, so items that belong to it (a post's comments) can be
    /// sealed for exactly the people who can open it.
    static func openWithKey(_ data: Data, context: String) throws -> (plaintext: Data, key: Data) {
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard let mine = envelope.recipients.first(where: { $0.keyId == DeviceKeys.keyId }) else { throw CocoaError(.fileReadNoPermission) }
        var receiver = try HPKE.Recipient(privateKey: DeviceKeys.privateKey(), ciphersuite: suite, info: Data(context.utf8), encapsulatedKey: mine.enc)
        let raw = try receiver.open(mine.sealedKey, authenticating: Data(context.utf8))
        let plain = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: envelope.box), using: SymmetricKey(data: raw), authenticating: Data(context.utf8))
        return (plain, raw)
    }

    /// Comments (docs/identity-circles.md: up to 2048 bytes of ciphertext, context `pirikura/comment/<postId>`). A
    /// sealed-per-device envelope would pass that limit at about ten devices, so a comment is sealed with a key
    /// derived from its post's content key: everyone who can open the post, and nobody else, can read it.
    static func sealComment(_ text: String, postKey: Data, post: String) throws -> Data {
        let context = Data("pirikura/comment/\(post)".utf8)
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: postKey), info: context, outputByteCount: 32)
        return Data([1]) + (try ChaChaPoly.seal(Data(text.utf8), using: key, authenticating: context).combined)
    }

    static func openComment(_ sealed: Data, postKey: Data, post: String) -> String? {
        guard sealed.first == 1 else { return nil }
        let context = Data("pirikura/comment/\(post)".utf8)
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: postKey), info: context, outputByteCount: 32)
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed.dropFirst()),
              let plain = try? ChaChaPoly.open(box, using: key, authenticating: context) else { return nil }
        return String(data: plain, encoding: .utf8)
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
