import Foundation
import Observation
import PirikuraCore
import Security
import UIKit

/// The install ID, device token and local profile live in this device's Keychain only.
enum ProfileKeychain {
    private static let service = "Pirikura Profile"

    /// A random UUID created on first launch. Apple doesn't let apps read the hardware identifier, so this stands in for it.
    static func installID() -> UUID {
        if let saved = try? read(String.self, account: "install-id"), let id = UUID(uuidString: saved) { return id }
        let id = UUID()
        try? write(id.uuidString, account: "install-id")
        return id
    }

    static func replaceInstallID(_ id: UUID) { try? write(id.uuidString, account: "install-id") }

    static var credential: DeviceCredential? {
        get { try? read(DeviceCredential.self, account: "device") }
        set { if let newValue { try? write(newValue, account: "device") } else { remove("device") } }
    }

    static var local: LocalProfile? {
        get { try? read(LocalProfile.self, account: "profile") }
        set { if let newValue { try? write(newValue, account: "profile") } else { remove("profile") } }
    }

    private static func identity(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func remove(_ account: String) { SecItemDelete(identity(account) as CFDictionary) }

    private static func read<Value: Decodable>(_ type: Value.Type, account: String) throws -> Value? {
        var query = identity(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return try JSONDecoder().decode(type, from: data)
    }

    private static func write<Value: Encodable>(_ value: Value, account: String) throws {
        let bytes = try JSONEncoder().encode(value)
        let query = identity(account)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(update)) }
        var entry = query
        entry[kSecValueData as String] = bytes
        // Stays on this device: never syncs to iCloud Keychain or restores to another phone.
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let code = SecItemAdd(entry as CFDictionary, nil)
        guard code == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(code)) }
    }
}

/// The avatar photo is kept on the phone, next to the drafts, and never uploaded with the profile.
enum ProfilePhoto {
    static var url: URL { URL.applicationSupportDirectory.appendingPathComponent("Pirikura-Profile/avatar.jpg") }

    static func load() -> UIImage? { UIImage(contentsOfFile: url.path) }

    static func save(_ data: Data) throws {
        guard let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        let side: CGFloat = 512
        let scale = side / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        guard let jpeg = square.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func remove() { try? FileManager.default.removeItem(at: url) }
}

@MainActor
@Observable
final class ProfileModel {
    enum NameStatus: Equatable {
        case empty, checking, available, invalid, reserved, offline
        case taken([String])
    }

    static let stickers = ["star", "heart", "sparkle", "flower"]
    static let glyphs = ["star": "★", "heart": "♥", "sparkle": "✦", "flower": "✿"]

    var displayName = ""
    var handle = ""
    var avatar = ProfileAvatar(kind: .letter)
    var photo: UIImage? = ProfilePhoto.load()
    var findable = true
    private(set) var status: NameStatus = .empty
    private(set) var busy = false
    var notice: LocalizedStringResource?
    private(set) var recoveryCode: String?
    private(set) var saved: LocalProfile? = ProfileKeychain.local

    private let client: ProfileClient
    @ObservationIgnored private var checkTask: Task<Void, Never>?

    init(client: ProfileClient = ProfileClient(origin: PirikuraEndpoint.origin)) {
        self.client = client
        if let profile = saved?.profile {
            displayName = profile.displayName
            handle = profile.handle
            avatar = profile.avatar
            findable = profile.findable
            status = .available
        }
    }

    private(set) var setupFinished = UserDefaults.standard.bool(forKey: "PirikuraProfileSetupFinished")
    var needsSetup: Bool {
        #if DEBUG
        // UI tests that exercise other flows launch with `-PirikuraSkipProfileSetup YES`.
        if UserDefaults.standard.bool(forKey: "PirikuraSkipProfileSetup") { return false }
        #endif
        return saved == nil || !setupFinished
    }

    /// Called when the person leaves the last first-run step (after the recovery code, or after recovering a name).
    func finishSetup() {
        setupFinished = true
        UserDefaults.standard.set(true, forKey: "PirikuraProfileSetupFinished")
    }
    var canContinue: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (status == .available || status == .offline)
    }

    /// Registers this install once and keeps the device token in the Keychain.
    private func credential() async throws -> DeviceCredential {
        if let saved = ProfileKeychain.credential { return saved }
        // A new device with the same Apple Account: rejoin the same person through the synced restore secret.
        if let secret = RestoreSecret.load(), let restored = try? await client.restore(secret: secret, installId: ProfileKeychain.installID()) {
            ProfileKeychain.credential = restored.credential
            store(LocalProfile(profile: restored.profile, claimed: true))
            displayName = restored.profile.displayName
            handle = restored.profile.handle
            avatar = restored.profile.avatar
            return restored.credential
        }
        do {
            let fresh = try await client.register(installId: ProfileKeychain.installID())
            ProfileKeychain.credential = fresh
            return fresh
        } catch let failure as ProfileFailure where failure.code == "device_registered" {
            // The install ID is known but its token was lost; start over with a new install ID.
            ProfileKeychain.replaceInstallID(UUID())
            let fresh = try await client.register(installId: ProfileKeychain.installID())
            ProfileKeychain.credential = fresh
            return fresh
        }
    }

    /// The device credential for other device-bound services (circles), registering on first use.
    func deviceCredential() async throws -> DeviceCredential { try await credential() }

    /// Called by the view whenever the unique-name field changes.
    func handleChanged() { scheduleCheck() }

    private func scheduleCheck() {
        checkTask?.cancel()
        guard !handle.isEmpty else { status = .empty; return }
        guard let normalized = Handle.normalize(handle) else { status = .invalid; return }
        if saved?.claimed == true, saved?.profile.handle == normalized { status = .available; return }
        status = .checking
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            do {
                let result = try await self.client.check(normalized, credential: self.credential())
                guard !Task.isCancelled, Handle.normalize(self.handle) == result.handle else { return }
                self.status = result.available ? .available
                    : result.reason == "reserved" ? .reserved
                    : result.reason == "invalid" ? .invalid
                    : .taken(result.suggestions)
            } catch {
                // No connection: let people finish setup and claim the name later.
                if !Task.isCancelled { self.status = .offline }
            }
        }
    }

    func useSuggestion(_ suggestion: String) {
        handle = suggestion
        scheduleCheck()
    }

    func choosePhoto(_ data: Data) {
        do {
            try ProfilePhoto.save(data)
            photo = ProfilePhoto.load()
            avatar = ProfileAvatar(kind: .photo)
        } catch {
            notice = "profile.photoFailed"
        }
    }

    /// Saves the profile on the phone, then claims the unique name. Returns true when the profile is saved.
    func save() async -> Bool {
        guard let normalized = Handle.normalize(handle) else { status = .invalid; return false }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        if avatar.kind == .letter { avatar.value = String(name.prefix(1)).uppercased() }
        let draft = Profile(handle: normalized, displayName: name, findable: findable, avatar: avatar,
                            hasRecoveryCode: saved?.profile.hasRecoveryCode ?? false)
        busy = true
        defer { busy = false }
        do {
            let result = try await client.claim(draft, credential: credential())
            if let secret = result.restoreSecret { RestoreSecret.save(secret) }
            store(LocalProfile(profile: result.profile, claimed: true))
            status = .available
            return true
        } catch let failure as ProfileFailure {
            switch failure.code {
            case "handle_taken": status = .taken(failure.suggestions)
            case "reserved_handle": status = .reserved
            case "invalid_handle": status = .invalid
            case "invalid_name": notice = "profile.nameInvalid"
            default: notice = "profile.saveFailed"
            }
            if failure.deviceRevoked { signOutRevokedDevice() }
            return false
        } catch {
            // Owner decision: the first launch needs the internet once to claim the @username.
            status = .offline
            notice = "profile.needsInternet"
            return false
        }
    }

    /// Retries an unclaimed name, for example when the app comes back online.
    func claimPendingName() async {
        guard let pending = saved, !pending.claimed else { return }
        do {
            let claimed = try await client.save(pending.profile, credential: credential())
            store(LocalProfile(profile: claimed, claimed: true))
        } catch let failure as ProfileFailure where failure.code == "handle_taken" {
            handle = pending.profile.handle
            status = .taken(failure.suggestions)
            notice = "profile.nameTakenMeanwhile"
        } catch {}
    }

    func makeRecoveryCode() async {
        busy = true
        defer { busy = false }
        do {
            recoveryCode = try await client.makeRecoveryCode(credential())
            if var local = saved { local.profile.hasRecoveryCode = true; store(local) }
        } catch {
            notice = "profile.recoveryUnavailable"
        }
    }

    /// Moves an existing unique name to this phone with its recovery code.
    func recover(handle raw: String, code: String) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let fresh = UUID()
            let moved = try await client.recover(handle: raw, code: code, installId: fresh)
            ProfileKeychain.replaceInstallID(fresh)
            ProfileKeychain.credential = moved.credential
            store(LocalProfile(profile: moved.profile, claimed: true))
            displayName = moved.profile.displayName
            handle = moved.profile.handle
            avatar = moved.profile.avatar
            findable = moved.profile.findable
            return true
        } catch {
            notice = "profile.recoveryFailed"
            return false
        }
    }

    private func store(_ local: LocalProfile) {
        ProfileKeychain.local = local
        saved = local
    }

    /// Settings → Delete all data: removes the profile and everything tied to it on the service, then this phone's
    /// copy, and starts setup again.
    func deleteEverything() async {
        if let credential = try? await credential() { try? await client.delete(credential) }
        ProfilePhoto.remove()
        ProfileKeychain.credential = nil
        ProfileKeychain.local = nil
        saved = nil
        displayName = ""
        handle = ""
        setupFinished = false
        UserDefaults.standard.set(false, forKey: "PirikuraProfileSetupFinished")
    }

    /// The name moved to another phone with a recovery code: forget it here and start setup again.
    private func signOutRevokedDevice() {
        ProfileKeychain.credential = nil
        ProfileKeychain.local = nil
        saved = nil
        setupFinished = false
        UserDefaults.standard.set(false, forKey: "PirikuraProfileSetupFinished")
        notice = "profile.movedAway"
    }
}


/// The restore secret in a synchronised iCloud Keychain item (owner decision: recovery through iCloud Keychain by
/// default, with the recovery code as the fallback).
enum RestoreSecret {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Pirikura", kSecAttrAccount as String: "restore-secret",
         kSecAttrSynchronizable as String: true]
    }

    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ secret: String) {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = Data(secret.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
}
