import Foundation

/// Messages to and from the session signalling service (docs/session-signal.md on claude/session-signal).
/// Every message is one JSON object with a `type`. Only connection setup goes through it; media and booth state go
/// phone to phone.
public enum SignalOut: Equatable, Sendable {
    case create
    case join(code: String)
    case resume(token: String)
    case signal(to: String, data: SignalData)
    case turn
    case newCode
    case lock(Bool)
    case remove(participantId: String)
    case leave

    public func json() throws -> Data {
        var object: [String: Any]
        switch self {
        case .create: object = ["type": "create"]
        case .join(let code): object = ["type": "join", "code": JoinCode.normalise(code) ?? code]
        case .resume(let token): object = ["type": "resume", "token": token]
        case .signal(let to, let data): object = ["type": "signal", "to": to, "data": data.object]
        case .turn: object = ["type": "turn"]
        case .newCode: object = ["type": "new-code"]
        case .lock(let locked): object = ["type": "lock", "locked": locked]
        case .remove(let id): object = ["type": "remove", "participantId": id]
        case .leave: object = ["type": "leave"]
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

public enum SignalData: Equatable, Sendable {
    case offer(sdp: String)
    case answer(sdp: String)
    case candidate(candidate: String, sdpMid: String?, sdpMLineIndex: Int?, usernameFragment: String?)

    var object: [String: Any] {
        switch self {
        case .offer(let sdp): return ["kind": "offer", "sdp": sdp]
        case .answer(let sdp): return ["kind": "answer", "sdp": sdp]
        case .candidate(let c, let mid, let index, let frag):
            var inner: [String: Any] = ["candidate": c]
            inner["sdpMid"] = mid ?? NSNull()
            inner["sdpMLineIndex"] = index ?? NSNull()
            inner["usernameFragment"] = frag ?? NSNull()
            return ["kind": "candidate", "candidate": inner]
        }
    }

    init?(object: [String: Any]) {
        switch object["kind"] as? String {
        case "offer": guard let sdp = object["sdp"] as? String else { return nil }; self = .offer(sdp: sdp)
        case "answer": guard let sdp = object["sdp"] as? String else { return nil }; self = .answer(sdp: sdp)
        case "candidate":
            guard let inner = object["candidate"] as? [String: Any], let c = inner["candidate"] as? String else { return nil }
            self = .candidate(candidate: c, sdpMid: inner["sdpMid"] as? String, sdpMLineIndex: inner["sdpMLineIndex"] as? Int,
                              usernameFragment: inner["usernameFragment"] as? String)
        default: return nil
        }
    }
}

public struct TurnServer: Equatable, Sendable, Codable {
    public let username: String
    public let credential: String
    public let uris: [String]
    public let expires: Int
}

public enum SignalIn: Equatable, Sendable {
    case created(participantId: String, token: String, code: String, joinUrl: String, maxParticipants: Int, turn: TurnServer)
    case joined(participantId: String, token: String, hostId: String, turn: TurnServer)
    case resumed(participantId: String, isHost: Bool, hostId: String, peers: [String], code: String?, turn: TurnServer)
    case peerJoined(participantId: String, resumed: Bool)
    case peerAway(participantId: String)
    case peerLeft(participantId: String, reason: String)
    case hostAway
    case hostBack
    case signal(from: String, data: SignalData)
    case turnCredentials(TurnServer)
    case code(code: String, joinUrl: String)
    case codeExpired
    case locked(Bool)
    case sessionEnded(reason: String)
    case error(code: String, retryAfter: Int?)

    public static func parse(_ data: Data) -> SignalIn? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let type = o["type"] as? String else { return nil }
        func turn() -> TurnServer? {
            guard let t = o["turn"], let raw = try? JSONSerialization.data(withJSONObject: t) else { return nil }
            return try? JSONDecoder().decode(TurnServer.self, from: raw)
        }
        let s = { (key: String) in o[key] as? String }
        switch type {
        case "created":
            guard let p = s("participantId"), let t = s("token"), let c = s("code"), let u = s("joinUrl"), let turn = turn() else { return nil }
            return .created(participantId: p, token: t, code: c, joinUrl: u, maxParticipants: o["maxParticipants"] as? Int ?? 6, turn: turn)
        case "joined":
            guard let p = s("participantId"), let t = s("token"), let h = s("hostId"), let turn = turn() else { return nil }
            return .joined(participantId: p, token: t, hostId: h, turn: turn)
        case "resumed":
            guard let p = s("participantId"), let h = s("hostId"), let turn = turn() else { return nil }
            return .resumed(participantId: p, isHost: s("role") == "host", hostId: h, peers: o["peers"] as? [String] ?? [], code: s("code"), turn: turn)
        case "peer-joined":
            guard let p = s("participantId") else { return nil }
            return .peerJoined(participantId: p, resumed: o["resumed"] as? Bool ?? false)
        case "peer-away": return s("participantId").map { .peerAway(participantId: $0) }
        case "peer-left":
            guard let p = s("participantId") else { return nil }
            return .peerLeft(participantId: p, reason: s("reason") ?? "left")
        case "host-away": return .hostAway
        case "host-back": return .hostBack
        case "signal":
            guard let from = s("from"), let d = o["data"] as? [String: Any], let data = SignalData(object: d) else { return nil }
            return .signal(from: from, data: data)
        case "turn-credentials": return turn().map { .turnCredentials($0) }
        case "code":
            guard let c = s("code"), let u = s("joinUrl") else { return nil }
            return .code(code: c, joinUrl: u)
        case "code-expired": return .codeExpired
        case "locked": return .locked(o["locked"] as? Bool ?? false)
        case "session-ended": return .sessionEnded(reason: s("reason") ?? "host_left")
        case "error": return .error(code: s("code") ?? "unknown", retryAfter: o["retryAfter"] as? Int)
        default: return nil
        }
    }
}

/// Why a guest couldn't get into a booth (boards 7.2+ "Can't join"), from the signalling service's error codes
/// (docs/session-signal.md, Errors). The service answers `invalid_code` for wrong and expired codes alike, so a typed
/// code that fails reads as wrong, and one from a link, QR, nearby booth or ring reads as expired.
public enum JoinProblem: String, Equatable, Sendable, CaseIterable {
    case full, wrongCode, expired, shooting, ended, tooManyTries, offline, other

    public static func from(errorCode: String, typed: Bool) -> JoinProblem {
        switch errorCode {
        case "session_full": return .full
        case "invalid_code": return typed ? .wrongCode : .expired
        // The host locks the booth when the shoot starts, so a locked booth is one that is already shooting.
        case "session_locked": return .shooting
        case "resume_unavailable": return .ended
        case "rate_limited": return .tooManyTries
        default: return .other
        }
    }

    /// A session that ends before the guest is in (`session-ended` while joining).
    public static func from(endReason: String) -> JoinProblem { .ended }
}

/// Join codes: 6 characters from an unambiguous alphabet, shown as "ABC 234", typed with or without a space or hyphen,
/// and carried in a link's fragment (`/s#ABC234`).
public enum JoinCode {
    public static let alphabet = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    public static func normalise(_ raw: String) -> String? {
        let cleaned = raw.uppercased().filter { !" -".contains($0) }
        guard cleaned.count == 6, cleaned.allSatisfy(alphabet.contains) else { return nil }
        return cleaned
    }

    public static func display(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    /// Reads the code from a join link: `https://…/s#ABC234` or `…/s#ABC-234`.
    public static func fromLink(_ url: URL) -> String? {
        guard url.path == "/s" || url.path == "/s/", let fragment = url.fragment else { return nil }
        return normalise(fragment)
    }
}

/// Booth messages between phones over the data channel (JSON). The host is authoritative: guests send intents, and
/// the host sends state.
public enum BoothWire: Codable, Equatable, Sendable {
    /// Clock ping and reply (guest → host → guest), see ClockSync.
    case ping(sent: Double)
    case pong(sent: Double, hostReceived: Double, hostSent: Double)
    /// Who's here, in arrival order (host → all).
    case roster([Participant])
    /// The guest's name, beauty-free (guest → host on joining).
    case hello(Participant)
    case settings(BoothSettings)
    case theme(String)
    /// Phase changes, by name so older builds can ignore new ones.
    case phase(String, shot: Int?)
    case shutter(ShutterPlan)
    /// A full-resolution still for shot N, in chunks (guest → host). PNG with alpha: the cut-out only, never the room.
    case stillChunk(shot: Int, index: Int, count: Int, data: Data)
    /// A composited group shot, in chunks (host → all).
    case shotChunk(shot: Int, index: Int, count: Int, data: Data)
    case rakugaki([RakugakiDocument.Op])
    /// Where each person is in the scene (host → all), and a request to move (guest → host).
    case place(id: UUID, x: Double?, front: Bool?)
    case redoRequest(shot: Int)
    case extend
    case mute(UUID, Bool)
    case speaking(UUID, Bool)
    case sameRoom(UUID, Bool)
    case leaving(UUID)
    /// Where someone is decorating (boards 7.4 "Rakugaki (group)"): the shot they're on and their finger, 0…1, or nil
    /// when it's lifted. About 10 a second while moving, plus a heartbeat; the host relays it to everyone.
    case presence(id: UUID, shot: Int, x: Double?, y: Double?)
    /// A stroke while it's being drawn (boards 7.4a step 2): the points from index `from` on, about 10 a second. The
    /// finished stroke follows as an ordinary `.rakugaki` add with the same id. The host relays it to everyone.
    case liveStroke(id: UUID, author: UUID, shot: Int, pen: RakugakiDocument.Pen, colour: UInt32, width: Double, from: Int, points: [Point])
    /// Someone picked up or let go of an object (boards 7.4f "Two people, one sticker"): while they hold it, it shows
    /// their name and no one else can grab it. The host relays it to everyone.
    case hold(id: UUID, item: UUID, holding: Bool)
    /// Who the booth's guidance names right now, and what to do (host → all); nil clears it.
    case guidance(UUID?, FramingHint?)
    /// A shot waiting briefly for late photos (host → all, boards "Waiting for a late photo"); an empty list clears it.
    case stillWait(shot: Int, late: [UUID], seconds: Int)
    /// One person's connection is slow (host → all, boards "Slow connection"), so every phone can name and fade them.
    case slow(UUID, Bool)
    /// When group rakugaki began, on the host's clock (host → all), so every phone counts down together.
    case rakugakiStart(at: Double)
    /// What the booth makes, `sheet` or `postcard` (host → all): a postcard booth takes one shot.
    case output(String)
    /// The sheet template someone is looking at in the chooser (boards 7.5 "see what friends are choosing"). The host
    /// relays it to everyone.
    case sheetChoice(id: UUID, template: String)
    /// The host's phone is warm or low on battery (host → all): the live preview slows to 20 a second.
    case warm(Bool)
    /// An image a decoration or background refers to (a sticker, handwriting, a scan, an AI result), in chunks, sent
    /// before the edit that uses it so friends can draw it. The host relays it to everyone.
    case imageChunk(ref: String, index: Int, count: Int, data: Data)
    /// A guest who arrived or came back during rakugaki asks the host for everything so far (guest → host).
    case catchUp(UUID)
    /// The whole decoration so far, in parts (host → that guest, after the shots and images). The guest replaces its
    /// own copy once every part is in.
    case rakugakiSnapshot(part: Int, count: Int, ops: [RakugakiDocument.Op])
    /// The rest of catching up (host → that guest, after the snapshot): how long rakugaki has been running and
    /// whether the host added +30 s, so the guest's timer matches; and who holds which object (object → person).
    case rakugakiState(elapsed: Double?, extended: Bool, holds: [UUID: UUID])

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }
    public static func decode(_ data: Data) -> BoothWire? { try? JSONDecoder().decode(BoothWire.self, from: data) }

    /// Data channels deliver messages up to about 16 KiB reliably across implementations.
    public static let chunkSize = 12_000

    public static func imageChunks(_ data: Data, ref: String) -> [BoothWire] {
        chunks(data, shot: 0) { _, index, count, part in .imageChunk(ref: ref, index: index, count: count, data: part) }
    }

    /// The whole decoration as snapshot messages, each about one chunk in size (a single big stroke gets its own part).
    public static func snapshot(_ ops: [RakugakiDocument.Op]) -> [BoothWire] {
        var parts: [[RakugakiDocument.Op]] = []
        var current: [RakugakiDocument.Op] = []
        var size = 0
        for op in ops {
            let opSize = (try? JSONEncoder().encode(op).count) ?? chunkSize
            if !current.isEmpty, size + opSize > chunkSize {
                parts.append(current)
                current = []
                size = 0
            }
            current.append(op)
            size += opSize
        }
        parts.append(current)
        return parts.enumerated().map { .rakugakiSnapshot(part: $0.offset, count: parts.count, ops: $0.element) }
    }

    /// An AI style's picture of a shot travels as an image under this ref.
    public static func styleImageRef(shot: Int, style: String) -> String { "style:\(shot):\(style)" }

    public static func styleImage(from ref: String) -> (shot: Int, style: String)? {
        let parts = ref.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "style", let shot = Int(parts[1]), !parts[2].isEmpty else { return nil }
        return (shot, String(parts[2]))
    }

    public static func chunks(_ data: Data, shot: Int, make: (Int, Int, Int, Data) -> BoothWire) -> [BoothWire] {
        let count = max(1, Int((Double(data.count) / Double(chunkSize)).rounded(.up)))
        return (0..<count).map { i in
            let start = i * chunkSize
            return make(shot, i, count, data.subdata(in: start..<min(data.count, start + chunkSize)))
        }
    }
}

/// Puts chunked stills back together.
public struct ChunkAssembler: Sendable {
    private var parts: [String: [Int: Data]] = [:]
    public init() {}

    public mutating func add(key: String, index: Int, count: Int, data: Data) -> Data? {
        parts[key, default: [:]][index] = data
        guard let got = parts[key], got.count == count else { return nil }
        parts[key] = nil
        return (0..<count).reduce(into: Data()) { $0.append(got[$1] ?? Data()) }
    }
}

