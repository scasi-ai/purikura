import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct RoomAccess: Codable, Equatable, Sendable {
    public let roomId: String
    public let memberId: String
    public let token: String
    public let expires: Int
    public let revision: String
}

/// A host's invite link, `https://<origin>/join#<room>.<secret>`, as scanned from the QR or pasted.
public struct RoomInviteLink: Equatable, Sendable {
    public let url: URL
    public let roomId: String
    public let secret: String

    public init?(_ text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" || url.scheme == "http", url.path == "/join", let fragment = url.fragment else { return nil }
        let parts = fragment.split(separator: ".", maxSplits: 1).map(String.init)
        let hex = Set("0123456789abcdef")
        guard parts.count == 2, parts[0].count == 32, parts[0].allSatisfy(hex.contains),
              (40...64).contains(parts[1].count),
              parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        self.url = url
        roomId = parts[0]
        secret = parts[1]
    }

    /// Only exchange invites for the service this app talks to, so a lookalike link can't collect the secret.
    public func belongs(to origin: URL) -> Bool {
        url.scheme == origin.scheme && url.host?.lowercased() == origin.host?.lowercased() && url.port == origin.port
    }
}

/// What a native guest sees while polling: `pending` until the host approves, then `approved`.
public struct GuestRoomStatus: Decodable, Equatable, Sendable {
    public let status: String?
    public let remote: RemoteRound?
    public let finalized: Bool?
}

public struct RoomInvite: Codable, Equatable, Sendable {
    public let inviteId: String
    public let expires: Int
    public let url: URL
}

public struct RoomMember: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let status: String
}

public struct RoomAsset: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let slot: Int
    public let subject: String
    public let regions: [String: [Double]]
    public let participants: [String]
    /// Hosts only: `true` marks a placeholder for a slot a guest's safety action blocked
    /// (left, deleted their data, removed their appearance). It has no readable image.
    public let needsReview: Bool?
}

public struct RoomApproval: Codable, Equatable, Sendable {
    public let subject: String
    public let purpose: String
    public let audience: String
    public let granted: Int
    public let member: String
}

public struct RoomFaceClaim: Codable, Equatable, Sendable {
    public let subject: String
    public let member: String
    public let look: String
    public let approvalSubject: String?
}

public struct RoomLayerPayload: Codable, Sendable, Equatable {
    public let kind: String
    public let x: Double
    public let y: Double
    public let scale: Double
    public let rotation: Double
    public let z: Int
    public let color: String
    public let asset: String?
    public let fillsCanvas: Bool?
    public let text: String?
    public let points: [[Double]]?

    public init(kind: String, layer: Layer, asset: String? = nil, text: String? = nil, points: [[Double]]? = nil) {
        self.kind = kind
        x = layer.transform.position.x
        y = layer.transform.position.y
        scale = layer.transform.scale
        rotation = layer.transform.rotation
        z = max(-500, min(500, layer.transform.z))
        color = layer.color
        self.asset = asset
        fillsCanvas = kind == "asset" && layer.category == .background ? true : nil
        self.text = text
        self.points = points
    }
}

public struct RoomEdit: Codable, Sendable {
    public let operationId: String
    public let layerId: String
    public let baseRevision: String
    public let action: String
    public let layer: RoomLayerPayload?
    public let sourceAsset: String?

    public init(
        operationId: String = UUID().uuidString, layerId: String, baseRevision: String,
        layer: RoomLayerPayload?, sourceAsset: String? = nil
    ) {
        self.operationId = operationId
        self.layerId = layerId
        self.baseRevision = baseRevision
        self.action = layer == nil ? "delete" : "put"
        self.layer = layer
        self.sourceAsset = sourceAsset
    }
}

public struct RoomEditBatch: Encodable, Sendable {
    public let applyId: String
    public let baseRevision: String
    public let edits: [RoomEdit]
    public let takes: [RoomTakeEdit]?

    public init(applyId: String = UUID().uuidString, baseRevision: String, edits: [RoomEdit], takes: [RoomTakeEdit] = []) {
        self.applyId = applyId
        self.baseRevision = baseRevision
        self.edits = edits
        self.takes = takes.isEmpty ? nil : takes
    }
}

public struct RoomTakeEdit: Encodable, Equatable, Sendable {
    public let takeId: String
    public var duration: Double?
    public var muted: Bool

    public init(takeId: String, duration: Double?, muted: Bool) {
        self.takeId = takeId
        self.duration = duration
        self.muted = muted
    }

    private enum CodingKeys: String, CodingKey { case takeId, duration, muted }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(takeId, forKey: .takeId)
        try values.encode(duration, forKey: .duration)
        try values.encode(muted, forKey: .muted)
    }
}

public struct RoomEditAgent: Codable, Equatable, Sendable {
    public let destination: String
    public let languages: [String]
}

public struct RoomEditAgentSpeech: Codable, Equatable, Sendable {
    public let destination: String
    public let languages: [String]
    public let formats: [String]
    public let maxSeconds: Int
    public let maxBytes: Int
}

/// DeepThought's answer to an editing request. `plan` carries an exact batch to confirm after review;
/// `clarify`, `select` and `compare` point at targets; `undo`, `redo` ask for the participant's own history;
/// `prepare` (restyles) and `unsupported` are left to the on-device editor.
public struct RoomAgentPlan: Sendable {
    public struct Action: Decodable, Sendable, Equatable {
        public let operation: String
        public let targetId: String
        public let style: String?
    }

    public struct LayerChange: Decodable, Sendable {
        public let layerId: String
        public let before: RoomLayerPayload?
        public let after: RoomLayerPayload?
    }

    public let outcome: String
    public let targets: [String]
    public let actions: [Action]
    /// The exact batch JSON returned by the service; it is sent back unchanged with the preview ID.
    public let batch: Data?
    public let previewId: String?
    public let changes: [LayerChange]

    private struct Wire: Decodable {
        struct Preview: Decodable { let previewId: String; let layers: [LayerChange]? }
        let outcome: String
        let targets: [String]?
        let actions: [Action]?
        let preview: Preview?
    }

    public init(json: Data) throws {
        let wire = try JSONDecoder().decode(Wire.self, from: json)
        outcome = wire.outcome
        targets = wire.targets ?? []
        actions = wire.actions ?? []
        previewId = wire.preview?.previewId
        changes = wire.preview?.layers ?? []
        if let object = try JSONSerialization.jsonObject(with: json) as? [String: Any], let raw = object["batch"] {
            batch = try JSONSerialization.data(withJSONObject: raw)
        } else {
            batch = nil
        }
    }
}

public struct RoomEditReceipt: Decodable, Sendable {
    public let revision: String
    public let applied: [Edit]
    public let takes: [Take]?

    public struct Edit: Decodable, Sendable {
        public let version: String
    }

    public struct Take: Decodable, Sendable {
        public let id: String
        public let version: String
    }
}

public struct RoomAssetReceipt: Codable, Sendable {
    public let assetId: String
    public let subject: String
}

public struct RoomLayer: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let author: String
    public let version: String
    public let kind: String
    public let x: Double
    public let y: Double
    public let scale: Double
    public let rotation: Double
    public let z: Int
    public let color: String
    public let asset: String?
    public let fillsCanvas: Bool?
    public let assetSubject: String?
    public let canRestyleAsset: Bool?
    public let text: String?
    public let points: [[Double]]?
}

public struct RoomSnapshot: Codable, Equatable, Sendable {
    public let roomId: String
    public let memberId: String
    public let revision: String
    public let locked: Bool
    public let members: [RoomMember]
    public let previews: [RoomAsset]
    public let approvals: [RoomApproval]
    public let layers: [RoomLayer]
    public let faceClaims: [RoomFaceClaim]
    public let finalized: Bool
    public let finalAvailable: Bool
    public let externalAvailable: Bool?
    public let externalSilentFilmAvailable: Bool?
    public let externalFilms: [RoomExternalFilm]?
    public let remote: RemoteRound?
    public let motion: [SharedTake]?
    public let stickerSounds: [SharedStickerSound]?
    public let stickerFilmCues: [RoomStickerFilmCue]?
    public let filmAvailable: Bool?
    public let remixAvailable: Bool?
    public let remixRhythmic: Bool?
    public let freezeViewpoints: Int?
    public let world: RoomWorld?
    public let activeInviteIds: [String]?
    /// Host only: seconds since each guest last fetched the room.
    public let seen: [String: Int]?
    public let presentation: RoomPresentation?
    /// Present when the room offers DeepThought's editing interpreter.
    public let editAgent: RoomEditAgent?
    /// Present when the room offers DeepThought transcription of push-to-talk requests.
    public let editAgentSpeech: RoomEditAgentSpeech?
}

extension RoomSnapshot {
    /// Frames that are really in the room. Excludes `needsReview` placeholders.
    public var admittedPreviews: [RoomAsset] { previews.filter { $0.needsReview != true } }

    /// Slots a guest's safety action emptied. The host must review a fresh copy or retake them.
    public var slotsNeedingReview: [Int] {
        let admitted = Set(admittedPreviews.map(\.slot))
        return Set(previews.filter { $0.needsReview == true }.map(\.slot)).subtracting(admitted).sorted()
    }
}

public struct RoomPresentation: Codable, Equatable, Sendable {
    public let theme: Theme
    public let version: Int
    public let layout: Layout

    public init(theme: ThemeReference, layout: Layout) {
        self.theme = theme.theme
        self.version = theme.version
        self.layout = layout
    }
}

public enum RoomFilmMode: String, Sendable {
    case living, remix, freeze, world
}

public struct RoomExternalFilm: Codable, Equatable, Identifiable, Sendable {
    public let subject: String
    public let includeSound: Bool
    public let approved: Bool
    public var id: String { subject }
}

public struct RoomWorld: Codable, Equatable, Sendable {
    public let subject: String
    public let reviewers: [String]
    public let downloadApproved: Bool
}

public struct SharedStickerSound: Codable, Identifiable, Equatable, Sendable {
    public let layerId: String
    public let subject: String
    public let author: String
    public let shared: Bool
    public var id: String { layerId }

    public func filmSubject(offsetMs: Int) -> String { "sticker:\(subject):\(offsetMs)" }
}

public struct RoomStickerFilmCue: Codable, Identifiable, Equatable, Sendable {
    public let subject: String
    public let soundSubject: String
    public let layerId: String?
    public let offsetMs: Int
    public let author: String
    public let downloadApproved: Bool
    public var id: String { subject }
}

public struct SharedTake: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let subject: String
    public let slot: Int
    public let kind: String
    public let author: String
    public let participants: [String]
    public let mime: String
    public let downloadApproved: Bool
    public let version: String?
    public let duration: Double?
    public let muted: Bool?
}

public struct RemoteRound: Codable, Equatable, Sendable {
    public let roundId: String
    public let firstShotAt: Int64
    public let serverTime: Int64
    public let interval: Int64
    public let optedIn: Bool
    public let frames: [RemoteFrame]
    public let ownFrames: [RemoteFrame]?
    public let downloadApproved: Bool
    public let contactEdition: String?
    /// Display names of everyone who has joined this round (newer services only).
    public let ready: [String]?

    public var contactVersion: String? {
        guard !frames.isEmpty else { return nil }
        return contactEdition ?? ([roundId] + frames.map(\.id)).joined(separator: ".")
    }
}

public struct RemoteFrame: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let subject: String
    public let slot: Int
    public let member: String
    public let synchronized: Bool
    public let freezeEligible: Bool?
    public let downloadApproved: Bool?
    public let previewShared: Bool?
}

public struct RoomFailure: Error, Equatable, Sendable {
    public let status: Int
    public let code: String

    public init(status: Int, code: String) {
        self.status = status
        self.code = code
    }
}

public struct RoomClient: Sendable {
    public static let publicOrigin = URL(string: "https://pirikura.mediaglyphics.com:24404")!
    private let origin: URL
    private let session: URLSession

    public init(origin: URL = Self.publicOrigin, session: URLSession = .shared) {
        self.origin = origin
        self.session = session
    }

    public func create(name: String, presentation: RoomPresentation? = nil) async throws -> RoomAccess {
        try await send("POST", path: ["rooms"], body: CreateBody(name: name, presentation: presentation))
    }

    /// True when the service lets the app join rooms as a guest (`GET /capabilities`). False on any error.
    public func supportsNativeGuests() async -> Bool {
        struct Capabilities: Decodable { let nativeGuests: Bool? }
        guard let data = try? await request("GET", path: ["capabilities"]),
              let capabilities = try? JSONDecoder().decode(Capabilities.self, from: data) else { return false }
        return capabilities.nativeGuests == true
    }

    /// Exchanges a scanned or pasted invite for a pending guest membership and its room bearer.
    /// Sends no `Origin` header (URLSession doesn't add one), as the native join requires.
    public func joinAsGuest(_ link: RoomInviteLink, name: String) async throws -> RoomAccess {
        guard link.belongs(to: origin) else { throw RoomFailure(status: 400, code: "foreign_invite") }
        struct Body: Encodable { let invite: String; let name: String }
        struct Reply: Decodable { let roomId: String; let memberId: String; let token: String }
        let data = try await request("POST", path: ["rooms", link.roomId, "join"],
                                     body: JSONEncoder().encode(Body(invite: link.secret, name: name)),
                                     headers: ["Content-Type": "application/json", "X-Pirikura-Client": "ios-guest"])
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return RoomAccess(roomId: reply.roomId, memberId: reply.memberId, token: reply.token, expires: 0, revision: "")
    }

    /// A guest's lightweight poll: works while pending, when the full snapshot has no media yet.
    public func guestStatus(_ access: RoomAccess) async throws -> GuestRoomStatus {
        try await send("GET", path: room(access), access: access)
    }

    /// The guest leaves and withdraws their approvals.
    public func leave(_ access: RoomAccess) async throws {
        _ = try await request("POST", path: room(access) + ["leave"], access: access)
    }

    /// The guest erases their contributions, appearances and alias from the room.
    public func eraseMyData(_ access: RoomAccess) async throws {
        _ = try await request("DELETE", path: room(access) + ["members", "me", "data"], access: access)
    }

    public func snapshot(_ access: RoomAccess) async throws -> RoomSnapshot {
        try await send("GET", path: room(access), access: access)
    }

    public func sendPresence(_ access: RoomAccess) async throws {
        _ = try await request("PUT", path: room(access) + ["presence"], access: access, timeout: 5)
    }

    public func setPresentation(_ presentation: RoomPresentation, revision: String, in access: RoomAccess) async throws {
        let _: [String: String] = try await send(
            "PUT", path: room(access) + ["presentation"], access: access,
            body: PresentationBody(revision: revision, presentation: presentation)
        )
    }

    public func invite(_ access: RoomAccess) async throws -> RoomInvite {
        try await send("POST", path: room(access) + ["invites"], access: access)
    }

    public func revoke(_ invite: RoomInvite, in access: RoomAccess) async throws {
        _ = try await request("DELETE", path: room(access) + ["invites", invite.inviteId], access: access)
    }

    public func setLocked(_ locked: Bool, in access: RoomAccess) async throws {
        let _: [String: Bool] = try await send("PUT", path: room(access) + ["enrollment"], access: access, body: ["locked": locked])
    }

    public func change(_ member: RoomMember, status: String, in access: RoomAccess) async throws {
        let _: [String: String] = try await send(
            "PUT", path: room(access) + ["members", member.id], access: access, body: ["status": status]
        )
    }

    public func localPreviewReview(
        subject: String, member: RoomMember, granted: Bool, purpose: String = "preview", in access: RoomAccess
    ) async throws {
        let approval = ApprovalBody(subject: subject, purpose: purpose, audience: "room", granted: granted, memberId: member.id)
        let _: [String: Bool] = try await send("PUT", path: room(access) + ["local-review"], access: access, body: approval)
    }

    public func consent(subject: String, purpose: String, audience: String, granted: Bool, in access: RoomAccess) async throws {
        let body = ApprovalBody(subject: subject, purpose: purpose, audience: audience, granted: granted, memberId: nil)
        let _: [String: Bool] = try await send("PUT", path: room(access) + ["approvals"], access: access, body: body)
    }

    public func uploadPreview(
        _ jpeg: Data, digest: String, slot: Int, participants: [RoomMember],
        regions: [String: [Double]] = [:], in access: RoomAccess
    ) async throws {
        let encoder = JSONEncoder()
        let headers = [
            "Content-Type": "image/jpeg",
            "X-Pirikura-Slot": String(slot),
            "X-Pirikura-SHA256": digest,
            "X-Pirikura-Participants": String(decoding: try encoder.encode(participants.map(\.id)), as: UTF8.self),
            "X-Pirikura-Face-Regions": String(decoding: try encoder.encode(regions), as: UTF8.self),
        ]
        _ = try await request("POST", path: room(access) + ["previews"], access: access, body: jpeg, headers: headers)
    }

    public func uploadLayerAsset(
        _ png: Data, digest: String, in access: RoomAccess
    ) async throws -> RoomAssetReceipt {
        let bytes = try await request("POST", path: room(access) + ["layer-assets"], access: access, body: png, headers: [
            "Content-Type": "image/png", "X-Pirikura-SHA256": digest, "X-Pirikura-Use-Approved": "yes",
        ])
        return try JSONDecoder().decode(RoomAssetReceipt.self, from: bytes)
    }

    public func uploadSharedTake(
        _ bytes: Data, digest: String, slot: Int, voice: Bool, members: [RoomMember], in access: RoomAccess
    ) async throws {
        let values = try JSONEncoder().encode(members.map(\.id))
        let headers = [
            "Content-Type": voice ? "audio/mp4" : "video/mp4",
            "X-Pirikura-SHA256": digest,
            "X-Pirikura-Participants": String(decoding: values, as: UTF8.self),
        ]
        _ = try await request("PUT", path: room(access) + ["motion", voice ? "voice" : "motion", String(slot)],
                              access: access, body: bytes, headers: headers)
    }

    public func uploadStickerSound(_ audio: Data, digest: String, layer: RoomLayer, in access: RoomAccess) async throws {
        _ = try await request("PUT", path: room(access) + ["sticker-sounds", layer.id], access: access, body: audio, headers: [
            "Content-Type": "audio/mp4", "X-Pirikura-SHA256": digest,
            "X-Pirikura-Use-Approved": "yes", "X-Pirikura-Layer-Version": layer.version,
        ])
    }

    public func stickerSound(_ sound: SharedStickerSound, in access: RoomAccess) async throws -> Data {
        try await request("GET", path: room(access) + ["sticker-sounds", sound.layerId], access: access,
                          query: [URLQueryItem(name: "edition", value: sound.subject)])
    }

    public func putEdit(_ edit: RoomEdit, in access: RoomAccess) async throws {
        let _: [String: String] = try await send("POST", path: room(access) + ["edits"], access: access, body: edit)
    }

    public func apply(_ batch: RoomEditBatch, in access: RoomAccess) async throws -> RoomEditReceipt {
        try await send("POST", path: room(access) + ["edit-batches"], access: access, body: batch)
    }

    /// Sends a reviewed request to DeepThought (only after the participant consents to sending it).
    public func planEdit(
        _ message: String, locale: String, baseRevision: String, selectedId: String?, in access: RoomAccess
    ) async throws -> RoomAgentPlan {
        var body: [String: Any] = ["message": message, "locale": locale, "baseRevision": baseRevision, "serverConsent": true]
        if let selectedId { body["selectedId"] = selectedId }
        let data = try await request("POST", path: room(access) + ["edit-agent", "plan"], access: access,
                                     body: JSONSerialization.data(withJSONObject: body),
                                     headers: ["Content-Type": "application/json"], timeout: 60)
        return try RoomAgentPlan(json: data)
    }

    /// Applies an exact batch that the participant reviewed, with its preview ID.
    public func confirmEdit(_ batch: Data, previewId: String, in access: RoomAccess) async throws -> RoomEditReceipt {
        guard var object = try JSONSerialization.jsonObject(with: batch) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        object["previewId"] = previewId
        object["confirmed"] = true
        let data = try await request("POST", path: room(access) + ["edit-batches", "confirm"], access: access,
                                     body: JSONSerialization.data(withJSONObject: object),
                                     headers: ["Content-Type": "application/json"])
        return try JSONDecoder().decode(RoomEditReceipt.self, from: data)
    }

    /// Sends one push-to-talk clip to DeepThought and returns the transcript for the participant to review.
    public func transcribeEdit(_ audio: Data, mime: String, locale: String, in access: RoomAccess) async throws -> String {
        struct Reply: Decodable { let transcript: String }
        let data = try await request("POST", path: room(access) + ["edit-agent", "transcribe"], access: access, body: audio,
                                     headers: ["Content-Type": mime, "X-Pirikura-Locale": locale,
                                               "X-Pirikura-Speech-Consent": "yes"], timeout: 60)
        return try JSONDecoder().decode(Reply.self, from: data).transcript
    }

    public func finish(_ snapshot: RoomSnapshot, layout: Layout, in access: RoomAccess) async throws {
        let linked = snapshot.layers.filter { $0.kind == "asset" }.compactMap(\.asset)
        let assets = Set(snapshot.admittedPreviews.map(\.id) + linked).sorted()
        let selectedLayout = snapshot.presentation?.layout ?? (layout == .grid ? .grid : .strip)
        let body = FinalBody(revision: snapshot.revision, assets: assets, layout: selectedLayout.rawValue)
        let _: [String: String] = try await send("POST", path: room(access) + ["finalize"], access: access, body: body)
    }

    public func asset(_ id: String, in access: RoomAccess) async throws -> Data {
        try await request("GET", path: room(access) + ["assets", id], access: access)
    }

    public func final(_ access: RoomAccess) async throws -> Data {
        try await request("GET", path: room(access) + ["final"], access: access)
    }

    public func finalFrame(_ slot: Int, in access: RoomAccess) async throws -> Data {
        try await request("GET", path: room(access) + ["final", "frames", String(slot)], access: access)
    }

    public func download(_ kind: RoomOutputKind, in access: RoomAccess) async throws -> Data {
        switch kind {
        case .strip: try await final(access)
        case .frame(let slot): try await finalFrame(slot, in: access)
        case .livingStrip: try await finalFilm(access)
        }
    }

    public func externalStill(_ access: RoomAccess) async throws -> Data {
        try await request("GET", path: room(access) + ["final", "external"], access: access)
    }

    public func prepareExternalFilm(revision: String, includeSound: Bool, in access: RoomAccess) async throws {
        let _: [String: String] = try await send(
            "POST", path: room(access) + ["final", "external-film"], access: access,
            body: ExternalFilmRequest(revision: revision, includeSound: includeSound), timeout: 35
        )
    }

    public func externalFilm(_ subject: String, review: Bool = false, in access: RoomAccess) async throws -> Data {
        var edition = [URLQueryItem(name: "edition", value: subject)]
        if review { edition.append(URLQueryItem(name: "review", value: "1")) }
        return try await request("GET", path: room(access) + ["final", "external-film"], access: access, query: edition)
    }

    public func finishFilm(
        assets: [String], revision: String, mode: RoomFilmMode = .living, slot: Int? = nil,
        animateDoodles: Bool = true, stickerCues: [String] = [], in access: RoomAccess
    ) async throws {
        let _: [String: String] = try await send(
            "POST", path: room(access) + ["final", "film"], access: access,
            body: FilmRequest(revision: revision, assets: assets, mode: mode.rawValue, animate: animateDoodles, slot: slot,
                              stickerCues: stickerCues.isEmpty ? nil : stickerCues)
        )
    }

    public func finalFilm(_ access: RoomAccess, mode: RoomFilmMode = .living, review: Bool = false) async throws -> Data {
        var query = mode == .living ? [] : [URLQueryItem(name: "mode", value: mode.rawValue)]
        if review { query.append(URLQueryItem(name: "review", value: "1")) }
        return try await request("GET", path: room(access) + ["final", "film"], access: access, query: query)
    }

    public func close(_ access: RoomAccess) async throws {
        _ = try await request("DELETE", path: room(access), access: access)
    }

    public func scheduleRemote(_ access: RoomAccess) async throws {
        _ = try await request("POST", path: room(access) + ["remote"], access: access)
    }

    public func setRemoteParticipation(_ enabled: Bool, round: RemoteRound, access: RoomAccess) async throws {
        let _: [String: Bool] = try await send(
            "PUT", path: room(access) + ["remote", "participation"], access: access,
            body: RemoteParticipation(roundId: round.roundId, enabled: enabled)
        )
    }

    public func sendRemoteFrame(
        _ data: Data, digest: String, slot: Int, captured: Int64?, uncertainty: Int64? = nil, round: RemoteRound, access: RoomAccess
    ) async throws {
        var headers = ["Content-Type": "image/jpeg", "X-Pirikura-Use-Approved": "yes", "X-Pirikura-SHA256": digest]
        if let captured { headers["X-Pirikura-Captured-At"] = String(captured) }
        if let uncertainty { headers["X-Pirikura-Capture-Uncertainty-Ms"] = String(uncertainty) }
        _ = try await request("PUT", path: room(access) + ["remote", round.roundId, "frames", String(slot)],
                              access: access, body: data, headers: headers)
    }

    public func contactSheet(_ access: RoomAccess, download: Bool, edition: String? = nil) async throws -> Data {
        var query = download ? [URLQueryItem(name: "download", value: "1")] : []
        if let edition { query.append(URLQueryItem(name: "edition", value: edition)) }
        return try await request("GET", path: room(access) + ["remote", "contact"], access: access, query: query)
    }

    private func room(_ access: RoomAccess) -> [String] { ["rooms", access.roomId] }

    private func send<Result: Decodable, Body: Encodable>(
        _ method: String, path: [String], access: RoomAccess? = nil, body: Body, timeout: TimeInterval = 20
    ) async throws -> Result {
        let data = try await request(method, path: path, access: access, body: JSONEncoder().encode(body),
                                     headers: ["Content-Type": "application/json"], timeout: timeout)
        return try JSONDecoder().decode(Result.self, from: data)
    }

    private func send<Result: Decodable>(
        _ method: String, path: [String], access: RoomAccess? = nil
    ) async throws -> Result {
        let data = try await request(method, path: path, access: access)
        return try JSONDecoder().decode(Result.self, from: data)
    }

    private func request(
        _ method: String, path: [String], access: RoomAccess? = nil,
        body: Data? = nil, headers: [String: String] = [:], query: [URLQueryItem] = [], timeout: TimeInterval = 20
    ) async throws -> Data {
        let base = origin.appendingPathComponent("api").appendingPathComponent("v1")
        let endpoint = path.reduce(base) { $0.appendingPathComponent($1) }
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        if !query.isEmpty { components.queryItems = (components.queryItems ?? []) + query }
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        if let access { request.setValue("Bearer " + access.token, forHTTPHeaderField: "Authorization") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(response.statusCode) else {
            let problem = try? JSONDecoder().decode([String: String].self, from: data)
            throw RoomFailure(status: response.statusCode, code: problem?["error"] ?? "unavailable")
        }
        return data
    }

    private struct ApprovalBody: Encodable {
        var subject: String
        var purpose: String
        var audience: String
        var granted: Bool
        var memberId: String?
    }

    private struct CreateBody: Encodable {
        let name: String
        let presentation: RoomPresentation?
        let reportsPresence = true
    }

    private struct PresentationBody: Encodable {
        let revision: String
        let presentation: RoomPresentation
    }

    private struct FinalBody: Encodable {
        var revision: String
        var assets: [String]
        var layout: String
    }

    private struct RemoteParticipation: Encodable {
        var roundId: String
        var enabled: Bool
    }

    private struct FilmRequest: Encodable {
        var revision: String
        var assets: [String]
        var mode: String
        var animate: Bool
        var slot: Int?
        var stickerCues: [String]?
    }

    private struct ExternalFilmRequest: Encodable {
        let revision: String
        let includeSound: Bool
    }
}
