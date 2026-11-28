import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The identity, circles, Take turns and push API (docs/identity-circles.md on claude/identity-circles). Pictures and
/// comments travel as ciphertext the app seals end to end; the server only stores and forwards bytes.
public struct Card: Codable, Equatable, Sendable, Identifiable {
    public let personId: String
    public let handle: String
    public let displayName: String
    public let avatar: ProfileAvatar
    /// Present when the person has an encrypted photo avatar; a new hash means fetch it again.
    public let avatarBlob: AvatarBlob?
    public var id: String { personId }
}

public struct AvatarBlob: Codable, Equatable, Sendable { public let sha256: String }

public struct CircleInfo: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let members: Int
    public let owner: Bool

    public init(id: String, name: String, members: Int, owner: Bool) {
        self.id = id
        self.name = name
        self.members = members
        self.owner = owner
    }

    /// The server sends version 1's `role` and `memberCount` (docs/identity-circles.md §3); older shapes sent
    /// `owner` and `members`. Either decodes.
    private enum CodingKeys: String, CodingKey { case id, name, members, owner, role, memberCount }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        if let count = try c.decodeIfPresent(Int.self, forKey: .memberCount) {
            members = count
        } else {
            members = (try? c.decodeIfPresent(Int.self, forKey: .members)) ?? 0
        }
        if let role = try c.decodeIfPresent(String.self, forKey: .role) {
            owner = role == "owner"
        } else {
            owner = try c.decodeIfPresent(Bool.self, forKey: .owner) ?? false
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(members, forKey: .memberCount)
        try c.encode(owner ? "owner" : "member", forKey: .role)
    }
}

public struct CircleInviteLink: Codable, Equatable, Sendable { public let code: String; public let link: String; public let expires: Int }

public struct Ring: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let circle: String
    public let from: Card
    public let sessionCode: String
    public let link: String
    public let expires: Int
}

public struct FeedPost: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let circle: String
    public let author: Card
    public let mine: Bool
    public let sheet: String
    public let contentHash: String?
    public let reactions: [String: Int]
    public let myReaction: String?
    public let comments: Int
    public let allowComments: Bool
    public let created: Int
    public let expires: Int
}

public struct FeedComment: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let author: Card
    public let mine: Bool
    public let parent: String?
    public let ciphertext: String
    public let created: Int
}

public struct Approval: Codable, Equatable, Sendable, Identifiable {
    public struct Pictured: Codable, Equatable, Sendable { public let person: Card; public let decision: String }
    public struct CircleRef: Codable, Equatable, Sendable { public let id: String; public let name: String }
    public let id: String
    public let circle: CircleRef
    public let author: Card
    public let mine: Bool
    public let contentHash: String
    public let status: String
    public let pictured: [Pictured]
}

public struct TurnSession: Codable, Equatable, Sendable, Identifiable {
    public struct Participant: Codable, Equatable, Sendable {
        public let personId: String
        public let handle: String
        public let displayName: String
        public let position: Int
        public let ready: Bool
        public let collected: Bool
    }
    public let id: String
    public let style: String
    /// The circle it was started with, if any.
    public let circle: String?
    public let host: String
    public let mine: Bool
    public let phase: String
    public let holder: String?
    public let participants: [Participant]
    public let pieces: Int
    public let seq: Int
    public let created: Int?
    public let expires: Int
    public let code: String?
    public let link: String?
}

public struct TurnPiece: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let author: String
    public let seq: Int
    public let kind: String
    public let size: Int
    public let created: Int
}

public struct DeviceKey: Codable, Equatable, Sendable {
    public let deviceId: String
    public let suite: String
    public let publicKey: String
    public let keyId: String

    public init(deviceId: String, suite: String, publicKey: String, keyId: String) {
        self.deviceId = deviceId
        self.suite = suite
        self.publicKey = publicKey
        self.keyId = keyId
    }
}

public struct PersonKeys: Codable, Equatable, Sendable { public let personId: String; public let devices: [DeviceKey] }

public struct SocialClient: Sendable {
    private let origin: URL
    private let session: URLSession
    private let credential: DeviceCredential

    public init(credential: DeviceCredential, origin: URL = RoomClient.publicOrigin, session: URLSession = .shared) {
        self.credential = credential
        self.origin = origin
        self.session = session
    }

    // MARK: Profile extras

    public func restoreSecret() async throws -> String {
        let reply: [String: String] = try await json("POST", ["profile", "restore-secret"])
        guard let secret = reply["restoreSecret"] else { throw ProfileFailure(status: 0, code: "unavailable") }
        return secret
    }

    public func cardPass() async throws -> String {
        struct Reply: Decodable { let cardPass: String }
        let reply: Reply = try await json("POST", ["profile", "card-pass"])
        return reply.cardPass
    }

    public func card(pass: String) async throws -> Card { try await json("GET", ["cards", pass]) }
    public func card(person: String) async throws -> Card { try await json("GET", ["people", person, "card"]) }

    public func publishKey(suite: String, publicKey: Data) async throws {
        let _: DeviceKey = try await json("PUT", ["devices", "me", "key"], body: ["suite": suite, "publicKey": publicKey.base64EncodedString()])
    }

    /// A photo avatar travels sealed to everyone who shares a circle or Take turns session with this person.
    public func uploadAvatar(ciphertext: Data) async throws {
        _ = try await raw("PUT", ["profile", "avatar-blob"], body: ciphertext, contentType: "application/octet-stream")
    }

    public func deleteAvatar() async throws { _ = try await raw("DELETE", ["profile", "avatar-blob"]) }
    public func avatarBlob(_ person: String) async throws -> Data { try await raw("GET", ["people", person, "avatar-blob"]) }

    /// One person's device keys, for someone who shares a circle or Take turns session with this person.
    public func personKeys(_ person: String) async throws -> PersonKeys { try await json("GET", ["people", person, "keys"]) }

    public func circleKeys(_ circle: String) async throws -> [PersonKeys] {
        struct Reply: Decodable { let people: [PersonKeys] }
        return try await json("GET", ["circles", circle, "keys"], as: Reply.self).people
    }

    public func turnKeys(_ turn: String) async throws -> [PersonKeys] {
        struct Reply: Decodable { let people: [PersonKeys] }
        return try await json("GET", ["turns", turn, "keys"], as: Reply.self).people
    }

    public func registerPush(token: String, sandbox: Bool) async throws {
        _ = try await raw("PUT", ["devices", "me", "push"], body: try JSONEncoder().encode(["token": token, "environment": sandbox ? "sandbox" : "production"]))
    }

    // MARK: Circles

    public func circles() async throws -> [CircleInfo] {
        struct Reply: Decodable { let circles: [CircleInfo] }
        return try await json("GET", ["circles"], as: Reply.self).circles
    }

    public func createCircle(name: String) async throws -> CircleInfo { try await json("POST", ["circles"], body: ["name": name]) }
    public func invite(to circle: String) async throws -> CircleInviteLink { try await json("POST", ["circles", circle, "invites"]) }
    public func joinCircle(code: String) async throws -> CircleInfo { try await json("POST", ["circles", "join"], body: ["code": code]) }
    public func leaveCircle(_ circle: String) async throws { _ = try await raw("DELETE", ["circles", circle, "membership"]) }
    /// The owner can't leave; they delete the circle with everything in it.
    public func deleteCircle(_ circle: String) async throws { _ = try await raw("DELETE", ["circles", circle]) }

    public func members(_ circle: String) async throws -> [Card] {
        struct Reply: Decodable { let members: [Card] }
        return try await json("GET", ["circles", circle, "members"], as: Reply.self).members
    }

    public func ring(_ circle: String, sessionCode: String) async throws -> Ring {
        try await json("POST", ["circles", circle, "rings"], body: ["sessionCode": sessionCode])
    }

    public func rings() async throws -> [Ring] {
        struct Reply: Decodable { let rings: [Ring] }
        return try await json("GET", ["rings"], as: Reply.self).rings
    }

    public func endRing(_ id: String) async throws { _ = try await raw("DELETE", ["rings", id]) }

    // MARK: Feed

    public func feed(_ circle: String) async throws -> [FeedPost] {
        struct Reply: Decodable { let posts: [FeedPost] }
        return try await json("GET", ["circles", circle, "feed"], as: Reply.self).posts
    }

    public func post(_ circle: String, ciphertext: Data, group: Bool, approval: String?) async throws -> FeedPost {
        var headers = ["X-Pirikura-Sheet": group ? "group" : "solo", "X-Pirikura-Expires-Days": "30", "X-Pirikura-Allow-Comments": "1"]
        if let approval { headers["X-Pirikura-Approval"] = approval }
        let data = try await raw("POST", ["circles", circle, "posts"], body: ciphertext, contentType: "application/octet-stream", headers: headers)
        return try JSONDecoder().decode(FeedPost.self, from: data)
    }

    public func postBlob(_ id: String) async throws -> Data { try await raw("GET", ["posts", id, "blob"]) }
    public func deletePost(_ id: String) async throws { _ = try await raw("DELETE", ["posts", id]) }

    public func react(_ id: String, _ reaction: String?) async throws -> FeedPost {
        if let reaction { return try await json("PUT", ["posts", id, "reaction"], body: ["reaction": reaction]) }
        return try JSONDecoder().decode(FeedPost.self, from: try await raw("DELETE", ["posts", id, "reaction"]))
    }

    public func comments(_ post: String) async throws -> [FeedComment] {
        struct Reply: Decodable { let comments: [FeedComment] }
        return try await json("GET", ["posts", post, "comments"], as: Reply.self).comments
    }

    public func comment(_ post: String, ciphertext: Data) async throws -> FeedComment {
        try await json("POST", ["posts", post, "comments"], body: ["ciphertext": ciphertext.base64EncodedString()])
    }

    // MARK: Approvals

    public func askApproval(circle: String, contentHash: String, pictured: [String]) async throws -> Approval {
        struct Body: Encodable { let contentHash: String; let pictured: [String] }
        return try await json("POST", ["circles", circle, "approvals"], encodable: Body(contentHash: contentHash, pictured: pictured))
    }

    public func approvals() async throws -> [Approval] {
        struct Reply: Decodable { let approvals: [Approval] }
        return try await json("GET", ["approvals"], as: Reply.self).approvals
    }

    /// The author attaches the sheet, sealed to the pictured people's device keys (and their own), so they can see it.
    public func addPreview(circle: String, approval: String, ciphertext: Data) async throws {
        _ = try await raw("POST", ["circles", circle, "approvals", approval, "preview"], body: ciphertext, contentType: "application/octet-stream")
    }

    public func approval(_ id: String) async throws -> Approval { try await json("GET", ["approvals", id]) }

    public func preview(_ approval: String) async throws -> Data { try await raw("GET", ["approvals", approval, "preview"]) }

    public func decide(_ approval: String, approve: Bool, contentHash: String) async throws -> Approval {
        try await json("PUT", ["approvals", approval], body: ["decision": approve ? "approve" : "decline", "contentHash": contentHash])
    }

    // MARK: Take turns

    public func startTurns(style: String, circle: String?) async throws -> TurnSession {
        struct Body: Encodable { let style: String; let circleId: String? }
        return try await json("POST", ["turns"], encodable: Body(style: style, circleId: circle))
    }

    public func joinTurns(code: String) async throws -> TurnSession { try await json("POST", ["turns", "join"], body: ["code": code]) }
    public func turns(_ id: String) async throws -> TurnSession { try await json("GET", ["turns", id]) }

    public func myTurns() async throws -> [TurnSession] {
        struct Reply: Decodable { let turns: [TurnSession] }
        return try await json("GET", ["turns"], as: Reply.self).turns
    }

    public func addPiece(_ turn: String, kind: String, ciphertext: Data) async throws -> TurnPiece {
        let data = try await raw("POST", ["turns", turn, "pieces"], body: ciphertext, contentType: "application/octet-stream",
                                 headers: ["X-Pirikura-Piece": kind])
        return try JSONDecoder().decode(TurnPiece.self, from: data)
    }

    public func pieces(_ turn: String, after seq: Int = 0) async throws -> [TurnPiece] {
        struct Reply: Decodable { let pieces: [TurnPiece] }
        return try await json("GET", ["turns", turn, "pieces"], query: ["after": "\(seq)"], as: Reply.self).pieces
    }

    public func piece(_ turn: String, _ id: String) async throws -> Data { try await raw("GET", ["turns", turn, "pieces", id]) }
    public func ready(_ turn: String) async throws { _ = try await raw("POST", ["turns", turn, "ready"]) }
    /// Passes a relay on: to the next person in join order, or to `person` (a participant's person id).
    public func pass(_ turn: String, to person: String? = nil) async throws {
        _ = try await raw("POST", ["turns", turn, "pass"], body: try person.map { try JSONEncoder().encode(["to": $0]) })
    }
    public func finish(_ turn: String) async throws { _ = try await raw("POST", ["turns", turn, "finish"]) }
    public func collected(_ turn: String) async throws { _ = try await raw("POST", ["turns", turn, "collected"]) }
    public func endTurns(_ turn: String) async throws { _ = try await raw("DELETE", ["turns", turn]) }

    // MARK: Transport

    private struct Problem: Decodable { let error: String; let suggestions: [String]? }

    private func json<R: Decodable>(_ method: String, _ path: [String], body: [String: String]? = nil, query: [String: String] = [:],
                                    as type: R.Type = R.self) async throws -> R {
        let data = try await raw(method, path, body: try body.map { try JSONEncoder().encode($0) }, query: query)
        return try JSONDecoder().decode(R.self, from: data)
    }

    private func json<R: Decodable, B: Encodable>(_ method: String, _ path: [String], encodable: B) async throws -> R {
        try JSONDecoder().decode(R.self, from: try await raw(method, path, body: JSONEncoder().encode(encodable)))
    }

    func makeRequest(_ method: String, _ path: [String], body: Data?, query: [String: String] = [:],
                     contentType: String = "application/json", headers: [String: String] = [:]) -> URLRequest {
        let base = origin.appendingPathComponent("api").appendingPathComponent("v1")
        var url = path.reduce(base) { $0.appendingPathComponent($1) }
        if !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            url = components.url ?? url
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + credential.token, forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        return request
    }

    private func raw(_ method: String, _ path: [String], body: Data? = nil, query: [String: String] = [:],
                     contentType: String = "application/json", headers: [String: String] = [:]) async throws -> Data {
        let request = makeRequest(method, path, body: body, query: query, contentType: contentType, headers: headers)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let problem = try? JSONDecoder().decode(Problem.self, from: data)
            throw ProfileFailure(status: http.statusCode, code: problem?.error ?? "unavailable", suggestions: problem?.suggestions ?? [])
        }
        return data
    }
}
