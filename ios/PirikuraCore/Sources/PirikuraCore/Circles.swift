import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct PrivateCircle: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Known only after the circle's detail is loaded.
    public var members: Int?
    public let owner: Bool
    /// This profile's membership in the circle.
    public let memberId: String

    public init(id: String, name: String, members: Int? = nil, owner: Bool, memberId: String) {
        self.id = id
        self.name = name
        self.members = members
        self.owner = owner
        self.memberId = memberId
    }

    private enum Keys: String, CodingKey { case id, name, role, memberId, members }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        memberId = try container.decode(String.self, forKey: .memberId)
        owner = (try container.decodeIfPresent(String.self, forKey: .role)) == "owner"
        members = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(memberId, forKey: .memberId)
        try container.encode(owner ? "owner" : "member", forKey: .role)
    }
}

public struct CirclePerson: Codable, Equatable, Hashable, Sendable {
    public let handle: String?
    public let displayName: String
    public let avatar: ProfileAvatar

    public init(handle: String? = nil, displayName: String, avatar: ProfileAvatar) {
        self.handle = handle
        self.displayName = displayName
        self.avatar = avatar
    }

    static let unknown = CirclePerson(displayName: "?", avatar: ProfileAvatar(kind: .letter))
}

extension ProfileAvatar: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(value)
    }
}

/// A strip published to a circle. Posts come from finished private rooms that everyone in them approved.
public struct CirclePost: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let circle: String
    public let author: CirclePerson
    public let mine: Bool
    public let caption: String
    public let sha256: String
    public var likes: Int
    public var liked: Bool
    public let comments: Int
    public let allowComments: Bool
    public let allowSaving: Bool
    public let created: Int
    public let expires: Int

    public init(id: String, circle: String, author: CirclePerson, mine: Bool = false, caption: String = "", sha256: String,
                likes: Int = 0, liked: Bool = false, comments: Int = 0, allowComments: Bool, allowSaving: Bool,
                created: Int, expires: Int) {
        self.id = id
        self.circle = circle
        self.author = author
        self.mine = mine
        self.caption = caption
        self.sha256 = sha256
        self.likes = likes
        self.liked = liked
        self.comments = comments
        self.allowComments = allowComments
        self.allowSaving = allowSaving
        self.created = created
        self.expires = expires
    }
}

public struct CircleComment: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let author: CirclePerson
    public let mine: Bool
    public let parent: String?
    public let text: String
    public let created: Int
}

public struct CircleInvite: Codable, Equatable, Sendable {
    public let code: String
    public let expires: Int
}

/// Options chosen when posting a strip to a circle.
public struct CirclePostOptions: Equatable, Sendable {
    public var caption: String
    public var days: Int
    public var allowComments: Bool
    public var allowSaving: Bool
    /// The poster confirms everyone pictured approved sharing.
    public var everyoneApproved: Bool

    public init(caption: String = "", days: Int = 30, allowComments: Bool = true, allowSaving: Bool = false, everyoneApproved: Bool) {
        self.caption = caption
        self.days = [1, 7, 30].contains(days) ? days : 30
        self.allowComments = allowComments
        self.allowSaving = allowSaving
        self.everyoneApproved = everyoneApproved
    }
}

/// Private circles of profiles on the Pirikura service: create, invite (owner), join with a code, leave or close,
/// and read the feed with reactions and comments. Matches the service's `/api/v1/circles` API.
public struct CirclesClient: Sendable {
    private let origin: URL
    private let session: URLSession

    public init(origin: URL = RoomClient.publicOrigin, session: URLSession = .shared) {
        self.origin = origin
        self.session = session
    }

    private struct CircleList: Decodable { let circles: [PrivateCircle] }
    private struct Joined: Decodable { let id: String }
    private struct Detail: Decodable { struct Member: Decodable { let id: String }; let members: [Member] }
    private struct Invite: Decodable { let invite: String; let expires: Int }
    private struct Display: Decodable { let displayName: String; let avatar: ProfileAvatar }
    private struct FeedPost: Decodable {
        let id: String
        let sha256: String
        let comments: Bool
        let saving: Bool
        let expires: Int
        let published: Int?
        let author: Display?
    }
    private struct FeedPage: Decodable { let posts: [FeedPost] }
    private struct Reaction: Decodable { let reaction: String; let count: Int; let mine: Bool }
    private struct PostDetail: Decodable { let reactions: [Reaction] }
    private struct ServiceComment: Decodable { let id: String; let author: Display?; let parent: String?; let body: String; let created: Int }
    private struct CommentPage: Decodable { let comments: [ServiceComment] }

    public func circles(_ credential: DeviceCredential) async throws -> [PrivateCircle] {
        try await json("GET", ["circles"], credential).decoded(CircleList.self).circles
    }

    /// The circle with its member count.
    public func detail(_ circle: PrivateCircle, credential: DeviceCredential) async throws -> PrivateCircle {
        var updated = circle
        updated.members = try await json("GET", ["circles", circle.id], credential).decoded(Detail.self).members.count
        return updated
    }

    public func create(name: String, credential: DeviceCredential) async throws -> PrivateCircle {
        var circle = try await json("POST", ["circles"], credential, body: ["name": name]).decoded(PrivateCircle.self)
        circle.members = 1
        return circle
    }

    /// A one-time invite code (owners only). It works for 15 minutes.
    public func invite(_ circle: String, credential: DeviceCredential) async throws -> CircleInvite {
        let invite = try await json("POST", ["circles", circle, "invites"], credential).decoded(Invite.self)
        return CircleInvite(code: invite.invite, expires: invite.expires)
    }

    public func join(code: String, credential: DeviceCredential) async throws -> PrivateCircle {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let joined = try await json("POST", ["circles", "join"], credential, body: ["invite": cleaned]).decoded(Joined.self)
        guard let circle = try await circles(credential).first(where: { $0.id == joined.id }) else {
            throw ProfileFailure(status: 404, code: "circle_unavailable")
        }
        return circle
    }

    /// Members leave; the owner closes the circle for everyone.
    public func leave(_ circle: PrivateCircle, credential: DeviceCredential) async throws {
        _ = try await json("DELETE", circle.owner ? ["circles", circle.id] : ["circles", circle.id, "membership"], credential)
    }

    public func feed(_ circle: String, credential: DeviceCredential) async throws -> [CirclePost] {
        let page = try await json("GET", ["circles", circle, "posts"], credential).decoded(FeedPage.self)
        var posts = page.posts.map { item in
            CirclePost(id: item.id, circle: circle, author: item.author.map { CirclePerson(displayName: $0.displayName, avatar: $0.avatar) } ?? .unknown,
                       sha256: item.sha256, allowComments: item.comments, allowSaving: item.saving,
                       created: item.published ?? 0, expires: item.expires)
        }
        for index in posts.indices {
            if let detail = try? await json("GET", ["circles", circle, "posts", posts[index].id], credential).decoded(PostDetail.self) {
                let likes = detail.reactions.first { $0.reaction == "like" }
                posts[index].likes = likes?.count ?? 0
                posts[index].liked = likes?.mine ?? false
            }
        }
        return posts
    }

    public func image(_ post: CirclePost, credential: DeviceCredential) async throws -> Data {
        try await send(makeRequest("GET", ["circles", post.circle, "posts", post.id, "media"], credential: credential))
    }

    /// Posting a single phone's strip isn't offered by the service: circle posts come from finished private rooms.
    public func post(_ jpeg: Data, to circle: String, options: CirclePostOptions, credential: DeviceCredential) async throws -> CirclePost {
        throw ProfileFailure(status: 405, code: "circle_posts_from_rooms_only")
    }

    public func like(_ post: CirclePost, _ liked: Bool, credential: DeviceCredential) async throws -> CirclePost {
        _ = try await json("PUT", ["circles", post.circle, "posts", post.id, "reactions", "like"], credential, body: ["active": liked])
        var updated = post
        updated.likes = max(0, post.likes + (liked == post.liked ? 0 : (liked ? 1 : -1)))
        updated.liked = liked
        return updated
    }

    public func comments(_ post: CirclePost, credential: DeviceCredential) async throws -> [CircleComment] {
        try await json("GET", ["circles", post.circle, "posts", post.id, "comments"], credential).decoded(CommentPage.self).comments.map {
            CircleComment(id: $0.id, author: $0.author.map { CirclePerson(displayName: $0.displayName, avatar: $0.avatar) } ?? .unknown,
                          mine: false, parent: $0.parent, text: $0.body, created: $0.created)
        }
    }

    public func comment(_ text: String, on post: CirclePost, replyingTo parent: String? = nil, credential: DeviceCredential) async throws {
        var body: [String: Any] = ["body": text]
        if let parent { body["parent"] = parent }
        _ = try await json("POST", ["circles", post.circle, "posts", post.id, "comments"], credential, body: body)
    }

    public func deleteComment(_ comment: CircleComment, on post: CirclePost, credential: DeviceCredential) async throws {
        _ = try await json("DELETE", ["circles", post.circle, "posts", post.id, "comments", comment.id], credential)
    }

    public func deletePost(_ post: CirclePost, credential: DeviceCredential) async throws {
        _ = try await json("DELETE", ["circles", post.circle, "posts", post.id], credential)
    }

    /// Reports a post to the circle (privacy, consent, harassment or other).
    public func report(_ post: CirclePost, reason: String, credential: DeviceCredential) async throws {
        _ = try await json("POST", ["circles", post.circle, "posts", post.id, "reports"], credential, body: ["reason": reason])
    }

    func makeRequest(_ method: String, _ path: [String], credential: DeviceCredential) -> URLRequest {
        let base = origin.appendingPathComponent("api").appendingPathComponent("v1")
        var request = URLRequest(url: path.reduce(base) { $0.appendingPathComponent($1) },
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + credential.token, forHTTPHeaderField: "Authorization")
        return request
    }

    private struct Reply {
        let data: Data
        func decoded<Value: Decodable>(_ type: Value.Type) throws -> Value { try JSONDecoder().decode(type, from: data) }
    }

    private func json(_ method: String, _ path: [String], _ credential: DeviceCredential, body: [String: Any]? = nil) async throws -> Reply {
        var request = makeRequest(method, path, credential: credential)
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return Reply(data: try await send(request))
    }

    private struct Problem: Decodable { let error: String }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(response.statusCode) else {
            throw ProfileFailure(status: response.statusCode,
                                 code: (try? JSONDecoder().decode(Problem.self, from: data))?.error ?? "unavailable")
        }
        return data
    }
}
