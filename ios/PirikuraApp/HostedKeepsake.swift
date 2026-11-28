import CryptoKit
import PirikuraCore
import Security
import SwiftUI

struct HostedAccess: Codable, Identifiable {
    let id: String
    let ownerToken: String
    let revision: String
    let expires: Int
    var sourceRoomID: String?
}

struct HostedRecipient: Codable, Identifiable {
    let id: String
    let url: URL
    let passcode: String
    let expires: Int
    var edition: Int? = nil
}

struct HostedAsset: Codable, Identifiable {
    let id: String
    let slot: Int
    let mime: String
    let author: String
    let role: String
    let downloadApproved: Bool?
    let externalApproved: Bool?
}

struct HostedSnapshot: Codable {
    struct Recipient: Codable {
        let id: String
        let denied: Int
    }

    let template: String?
    let revision: String
    let sealed: Bool
    let available: Bool
    let media: [HostedAsset]
    let cues: [String]?
    let unlockAt: Int?
    let recipients: [Recipient]?
    var expires: Int? = nil
    var title: String? = nil
    /// Owner snapshots of a capsule only: whether a recovery code is set up.
    var ownerRecoveryEnabled: Bool? = nil
}

/// A capsule transfer prepared on this phone with the owner's recovery code, waiting for confirmation.
struct PendingOwnerRecovery: Codable, Identifiable {
    let id: String
    let ownerToken: String
    let confirmBefore: Int
}

/// A capsule this phone owns through recovery. It has no local draft.
struct RecoveredCapsule: Codable, Identifiable {
    var access: HostedAccess
    var title: String?
    var unlockAt: Int?
    var id: String { access.id }
}

extension Project {
    func capsulePoseCues(together: Bool) -> [String] {
        let pose = together ? "group" : "solo"
        return slots.enumerated().map { index, slot in
            if let caption = mediaPlan?.captions[slot.id], !caption.isEmpty { return caption }
            return String(localized: String.LocalizationValue("pose.\(pose).\(index)"))
        }
    }
}

struct HostedKeepsake {
    private let origin = PirikuraEndpoint.origin

    func create(kind: String, template: String, title: String, cues: [String], unlock: Date?, keepDays: Int? = nil) async throws -> HostedAccess {
        let input = Creation(kind: kind, template: template, title: title, cues: cues,
                             unlockAt: unlock.map { Int($0.timeIntervalSince1970) }, retain: true, ttl: keepDays.map { $0 * 86_400 })
        return try await decode(HostedAccess.self, method: "POST", path: [], body: JSONEncoder().encode(input))
    }

    func upload(_ data: Data, mime: String, slot: Int, access: HostedAccess, includeAudio: Bool = false) async throws -> String {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let reply = try await decode(
            [String: String].self, method: "PUT", path: [access.id, "asset", String(slot)], access: access, body: data,
            headers: ["Content-Type": mime, "X-Pirikura-SHA256": hash, "X-Pirikura-Use-Approved": "yes",
                      "X-Pirikura-Audio-Approved": includeAudio ? "yes" : "no"]
        )
        guard let revision = reply["revision"] else { throw URLError(.badServerResponse) }
        return revision
    }

    func seal(_ revision: String, access: HostedAccess) async throws {
        _ = try await request("POST", path: [access.id, "seal"], access: access,
                              body: JSONEncoder().encode(["revision": revision]))
    }

    func importRoomStill(_ room: RoomAccess, access: HostedAccess, includeFilm: Bool = false) async throws -> String {
        let body = try JSONEncoder().encode(RoomExport(roomId: room.roomId, roomToken: room.token, includeFilm: includeFilm))
        let result = try await decode([String: String].self, method: "POST", path: [access.id, "room-still"], access: access, body: body)
        guard let revision = result["revision"] else { throw URLError(.badServerResponse) }
        return revision
    }

    func snapshot(_ access: HostedAccess) async throws -> HostedSnapshot {
        try await decode(HostedSnapshot.self, method: "GET", path: [access.id], access: access)
    }

    func issue(_ access: HostedAccess) async throws -> HostedRecipient {
        try await decode(HostedRecipient.self, method: "POST", path: [access.id, "recipients"], access: access)
    }

    func revoke(_ recipient: HostedRecipient, access: HostedAccess) async throws {
        _ = try await request("DELETE", path: [access.id, "recipients", recipient.id], access: access)
    }

    /// Keeps a keepsake longer (never past its kind's lifetime from now). Returns the updated access.
    func extend(_ access: HostedAccess, days: Int) async throws -> HostedAccess {
        struct Reply: Decodable { let expires: Int }
        let reply = try await decode(Reply.self, method: "POST", path: [access.id, "extend"], access: access,
                                     body: JSONEncoder().encode(["days": days]))
        return HostedAccess(id: access.id, ownerToken: access.ownerToken, revision: access.revision,
                            expires: reply.expires, sourceRoomID: access.sourceRoomID)
    }

    func delete(_ access: HostedAccess) async throws {
        _ = try await request("DELETE", path: [access.id], access: access)
    }

    /// Issues a new recovery code for a capsule this phone owns. It replaces any earlier code
    /// and cancels a prepared transfer. The service only returns the code here.
    func issueRecovery(_ access: HostedAccess) async throws -> String {
        let reply = try await decode([String: String].self, method: "POST", path: [access.id, "owner-recovery"], access: access)
        guard let code = reply["recoveryCode"] else { throw URLError(.badServerResponse) }
        return code
    }

    func disableRecovery(_ access: HostedAccess) async throws {
        _ = try await request("DELETE", path: [access.id, "owner-recovery"], access: access)
    }

    /// On a replacement phone: trades the capsule ID and recovery code for a new owner token.
    /// The token does nothing until `confirmRecovery` succeeds; the old owner keeps access until then.
    func prepareRecovery(capsule: String, code: String) async throws -> PendingOwnerRecovery {
        struct Reply: Decodable { let ownerToken: String; let confirmBefore: Int }
        let reply = try await decode(Reply.self, method: "POST", path: [capsule, "owner-recovery", "prepare"],
                                     body: JSONEncoder().encode(["recoveryCode": code]))
        return PendingOwnerRecovery(id: capsule, ownerToken: reply.ownerToken, confirmBefore: reply.confirmBefore)
    }

    /// Activates the prepared token and consumes the code. Safe to repeat with the same token.
    func confirmRecovery(_ pending: PendingOwnerRecovery) async throws {
        _ = try await request("POST", path: [pending.id, "owner-recovery", "confirm"], access: pending.access)
    }

    func download(_ asset: HostedAsset, access: HostedAccess) async throws -> Data {
        try await request("GET", path: [access.id, "asset", asset.id], access: access)
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type, method: String, path: [String], access: HostedAccess? = nil, body: Data? = nil,
        headers: [String: String] = [:]
    ) async throws -> Value {
        let response = try await request(method, path: path, access: access, body: body, headers: headers)
        return try JSONDecoder().decode(type, from: response)
    }

    private func request(
        _ method: String, path: [String], access: HostedAccess?, body: Data? = nil, headers: [String: String] = [:]
    ) async throws -> Data {
        let root = origin.appendingPathComponent("api/v1/hosted")
        let url = path.reduce(root) { $0.appendingPathComponent($1) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpShouldHandleCookies = false
        request.httpMethod = method
        request.httpBody = body
        if let access { request.setValue("Bearer " + access.ownerToken, forHTTPHeaderField: "Authorization") }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (header, value) in headers { request.setValue(value, forHTTPHeaderField: header) }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if !(200..<300).contains(http.statusCode) {
            let error = try? JSONDecoder().decode([String: String].self, from: data)
            throw RoomFailure(status: http.statusCode, code: error?["error"] ?? "keepsake_unavailable")
        }
        return data
    }

    private struct Creation: Codable {
        let kind: String
        let template: String
        let title: String
        let cues: [String]
        let unlockAt: Int?
        let retain: Bool
        /// Seconds to keep the keepsake, up to the service's limit for its kind. Omitted keeps the default.
        let ttl: Int?
    }

    private struct RoomExport: Codable {
        let roomId: String
        let roomToken: String
        let includeFilm: Bool
    }
}

extension PendingOwnerRecovery {
    /// The prepared token as a bearer. Revision and expiry come from the snapshot after confirmation.
    var access: HostedAccess { HostedAccess(id: id, ownerToken: ownerToken, revision: "", expires: confirmBefore) }
}

/// Prepare → save to Keychain → confirm → read the capsule → keep it as a recovered capsule.
enum OwnerRecoveryFlow {
    @MainActor
    static func recover(capsule: String, code: String) async throws -> RecoveredCapsule {
        let pending = try await HostedKeepsake().prepareRecovery(capsule: capsule, code: code)
        try HostedKeychain.savePendingRecovery(pending)
        return try await finish(pending)
    }

    @MainActor
    static func finish(_ pending: PendingOwnerRecovery) async throws -> RecoveredCapsule {
        let service = HostedKeepsake()
        try await service.confirmRecovery(pending)
        let current = try await service.snapshot(pending.access)
        let recovered = RecoveredCapsule(
            access: HostedAccess(id: pending.id, ownerToken: pending.ownerToken, revision: current.revision,
                                 expires: current.expires ?? pending.confirmBefore),
            title: current.title, unlockAt: current.unlockAt)
        try HostedKeychain.saveRecovered(recovered)
        HostedKeychain.clearPendingRecovery(pending.id)
        return recovered
    }

    /// Finishes transfers whose confirmation response was lost (app quit, network dropped).
    /// Drops ones the service no longer accepts once their window has passed.
    @MainActor
    static func resumePending() async {
        let now = Int(Date.now.timeIntervalSince1970)
        for pending in HostedKeychain.pendingRecoveries() {
            do { _ = try await finish(pending) }
            catch let failure as RoomFailure where failure.status == 404 && pending.confirmBefore <= now {
                HostedKeychain.clearPendingRecovery(pending.id)
            } catch {}
        }
    }
}

enum HostedKeychain {
    static func savePendingRecovery(_ pending: PendingOwnerRecovery) throws {
        try save(pendingRecoveries().filter { $0.id != pending.id } + [pending], account: "owner-recovery-pending")
    }

    static func pendingRecoveries() -> [PendingOwnerRecovery] {
        load([PendingOwnerRecovery].self, account: "owner-recovery-pending") ?? []
    }

    static func clearPendingRecovery(_ id: String) {
        try? save(pendingRecoveries().filter { $0.id != id }, account: "owner-recovery-pending")
    }

    static func saveRecovered(_ capsule: RecoveredCapsule) throws {
        try save(recoveredCapsules().filter { $0.id != capsule.id } + [capsule], account: "recovered-capsules")
    }

    static func recoveredCapsules() -> [RecoveredCapsule] {
        load([RecoveredCapsule].self, account: "recovered-capsules") ?? []
    }

    static func deleteRecovered(_ id: String) {
        try? save(recoveredCapsules().filter { $0.id != id }, account: "recovered-capsules")
    }

    static func store(_ access: HostedAccess, project: UUID, kind: String) throws {
        try save(access, account: account(project, kind))
    }

    static func load(_ project: UUID, kind: String) -> HostedAccess? {
        load(HostedAccess.self, account: account(project, kind))
    }

    static func delete(_ project: UUID, kind: String) {
        SecItemDelete(identity(account(project, kind)) as CFDictionary)
    }

    static func storeRecipients(_ recipients: [HostedRecipient], for access: HostedAccess) throws {
        try save(recipients, account: "recipients:" + access.id)
    }

    static func recipients(for access: HostedAccess) -> [HostedRecipient] {
        load([HostedRecipient].self, account: "recipients:" + access.id) ?? []
    }

    static func deleteRecipients(for access: HostedAccess) {
        SecItemDelete(identity("recipients:" + access.id) as CFDictionary)
    }

    private static func save<Value: Encodable>(_ value: Value, account: String) throws {
        let bytes = try JSONEncoder().encode(value)
        var query = identity(account)
        let existing = SecItemUpdate(query as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if existing == errSecSuccess { return }
        guard existing == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(existing)) }
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecValueData as String] = bytes
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    private static func load<Value: Decodable>(_ type: Value.Type, account: String) -> Value? {
        var query = identity(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let bytes = value as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: bytes)
    }

    private static func account(_ project: UUID, _ kind: String) -> String { project.uuidString + ":" + kind }

    private static func identity(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Pirikura Hosted", kSecAttrAccount as String: account]
    }
}
