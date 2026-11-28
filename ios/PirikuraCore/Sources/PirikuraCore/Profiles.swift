import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Unique names (@handles) follow the service rules: 3–20 of a–z, 0–9, dots or underscores,
/// starting and ending with a letter or digit, with no doubled dots or underscores.
public enum Handle {
    public static func normalize(_ raw: String) -> String? {
        var value = raw.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("@") { value.removeFirst() }
        guard (3...20).contains(value.count), !value.contains(".."), !value.contains("__") else { return nil }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._")
        let edges = Set("abcdefghijklmnopqrstuvwxyz0123456789")
        guard value.allSatisfy(allowed.contains), let first = value.first, let last = value.last,
              edges.contains(first), edges.contains(last) else { return nil }
        return value
    }
}

public struct ProfileAvatar: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case photo, sticker, letter }
    public var kind: Kind
    /// A sticker name or a letter. Photos stay on the device, so their value is always empty here.
    public var value: String

    public init(kind: Kind, value: String = "") {
        self.kind = kind
        self.value = kind == .photo ? "" : String(value.prefix(64))
    }
}

public struct Profile: Codable, Equatable, Sendable {
    public var handle: String
    public var displayName: String
    public var findable: Bool
    public var avatar: ProfileAvatar
    public var hasRecoveryCode: Bool

    public init(handle: String, displayName: String, findable: Bool = true, avatar: ProfileAvatar, hasRecoveryCode: Bool = false) {
        self.handle = handle
        self.displayName = displayName
        self.findable = findable
        self.avatar = avatar
        self.hasRecoveryCode = hasRecoveryCode
    }
}

public struct HandleCheck: Codable, Equatable, Sendable {
    public let handle: String
    public let available: Bool
    public let reason: String?
    public let suggestions: [String]

    public init(handle: String, available: Bool, reason: String? = nil, suggestions: [String] = []) {
        self.handle = handle
        self.available = available
        self.reason = reason
        self.suggestions = suggestions
    }
}

public struct DeviceCredential: Codable, Equatable, Sendable {
    public let deviceId: String
    public let token: String

    public init(deviceId: String, token: String) {
        self.deviceId = deviceId
        self.token = token
    }
}

public struct RecoveredDevice: Decodable, Sendable {
    public let deviceId: String
    public let token: String
    public let profile: Profile

    public var credential: DeviceCredential { DeviceCredential(deviceId: deviceId, token: token) }
}

public struct ProfileFailure: Error, Equatable, Sendable {
    public let status: Int
    public let code: String
    public let suggestions: [String]

    public init(status: Int, code: String, suggestions: [String] = []) {
        self.status = status
        self.code = code
        self.suggestions = suggestions
    }

    /// The device token was revoked (for example after the name moved to another phone).
    public var deviceRevoked: Bool { status == 401 }
}

/// Talks to the device-bound profile endpoints. No cookies, no account: a device token from `register`.
public struct ProfileClient: Sendable {
    private let origin: URL
    private let session: URLSession

    public init(origin: URL = RoomClient.publicOrigin, session: URLSession = .shared) {
        self.origin = origin
        self.session = session
    }

    /// Registers this install. The install ID must be a UUID the app created and keeps in the Keychain.
    public func register(installId: UUID) async throws -> DeviceCredential {
        try await send("POST", ["devices"], body: ["installId": installId.uuidString.lowercased()])
    }

    /// Checks a unique name. Names that fail local rules are answered locally without a request.
    public func check(_ raw: String, credential: DeviceCredential) async throws -> HandleCheck {
        guard let handle = Handle.normalize(raw) else { return HandleCheck(handle: raw, available: false, reason: "invalid") }
        return try await send("GET", ["handles", handle], credential: credential)
    }

    public func load(_ credential: DeviceCredential) async throws -> Profile? {
        do {
            return try await send("GET", ["profile"], credential: credential) as Profile
        } catch let failure as ProfileFailure where failure.code == "profile_missing" {
            return nil
        }
    }

    public func save(_ profile: Profile, credential: DeviceCredential) async throws -> Profile {
        try await send("PUT", ["profile"], credential: credential, body: SaveBody(profile))
    }

    /// Claims or renames, also returning the restore secret the service issues on the first claim. Keep that secret
    /// in a synchronised Keychain item; it is never shown again.
    public func claim(_ profile: Profile, credential: DeviceCredential) async throws -> (profile: Profile, restoreSecret: String?) {
        struct Secret: Decodable { let restoreSecret: String? }
        let data = try await request("PUT", ["profile"], credential: credential, body: JSONEncoder().encode(SaveBody(profile)))
        return (try JSONDecoder().decode(Profile.self, from: data), try? JSONDecoder().decode(Secret.self, from: data).restoreSecret)
    }

    /// A new iPhone (or an iPad on the same Apple Account) joins the same person with the synced restore secret.
    public func restore(secret: String, installId: UUID) async throws -> (credential: DeviceCredential, profile: Profile) {
        struct Reply: Decodable { let deviceId: String; let token: String; let profile: Profile }
        let reply: Reply = try await send("POST", ["devices", "restore"], body: ["restoreSecret": secret, "installId": installId.uuidString.lowercased()])
        return (DeviceCredential(deviceId: reply.deviceId, token: reply.token), reply.profile)
    }

    public func delete(_ credential: DeviceCredential) async throws {
        _ = try await request("DELETE", ["profile"], credential: credential)
    }

    /// Makes a new recovery code (any older code stops working). It is returned only this once.
    public func makeRecoveryCode(_ credential: DeviceCredential) async throws -> String {
        let reply: [String: String] = try await send("POST", ["profile", "recovery"], credential: credential)
        guard let code = reply["recoveryCode"] else { throw URLError(.cannotParseResponse) }
        return code
    }

    /// Moves a unique name to this install with its recovery code. The old phone loses the name.
    public func recover(handle: String, code: String, installId: UUID) async throws -> RecoveredDevice {
        guard let normalized = Handle.normalize(handle) else { throw ProfileFailure(status: 404, code: "recovery_failed") }
        return try await send("POST", ["devices", "recover"], body: [
            "handle": normalized, "recoveryCode": code, "installId": installId.uuidString.lowercased(),
        ])
    }

    private struct SaveBody: Encodable {
        let handle: String
        let displayName: String
        let findable: Bool
        let avatar: ProfileAvatar

        init(_ profile: Profile) {
            handle = profile.handle
            displayName = profile.displayName
            findable = profile.findable
            avatar = profile.avatar
        }
    }

    private struct Problem: Decodable {
        let error: String
        let suggestions: [String]?
    }

    private func send<Result: Decodable>(_ method: String, _ path: [String], credential: DeviceCredential? = nil) async throws -> Result {
        try JSONDecoder().decode(Result.self, from: await request(method, path, credential: credential))
    }

    private func send<Result: Decodable, Body: Encodable>(
        _ method: String, _ path: [String], credential: DeviceCredential? = nil, body: Body
    ) async throws -> Result {
        let data = try await request(method, path, credential: credential, body: JSONEncoder().encode(body))
        return try JSONDecoder().decode(Result.self, from: data)
    }

    func makeRequest(_ method: String, _ path: [String], credential: DeviceCredential?, body: Data?) -> URLRequest {
        let base = origin.appendingPathComponent("api").appendingPathComponent("v1")
        var request = URLRequest(url: path.reduce(base) { $0.appendingPathComponent($1) },
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let credential { request.setValue("Bearer " + credential.token, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func request(_ method: String, _ path: [String], credential: DeviceCredential? = nil, body: Data? = nil) async throws -> Data {
        let (data, response) = try await session.data(for: makeRequest(method, path, credential: credential, body: body))
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(response.statusCode) else {
            let problem = try? JSONDecoder().decode(Problem.self, from: data)
            throw ProfileFailure(status: response.statusCode, code: problem?.error ?? "unavailable",
                                 suggestions: problem?.suggestions ?? [])
        }
        return data
    }
}

/// A profile saved on the phone. `claimed` is false while the unique name still has to reach the service
/// (for example after setting up offline); the app retries the claim when it can.
public struct LocalProfile: Codable, Equatable, Sendable {
    public var profile: Profile
    public var claimed: Bool

    public init(profile: Profile, claimed: Bool) {
        self.profile = profile
        self.claimed = claimed
    }
}
