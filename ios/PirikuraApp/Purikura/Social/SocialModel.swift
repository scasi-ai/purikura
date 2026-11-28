import Foundation
import PirikuraCore
import SwiftUI

/// Circles, rings, the encrypted feed, approvals and Take turns for this person (owner decisions on identity and
/// circles). Everything picture-shaped is sealed on the phone before it leaves.
@Observable @MainActor
final class SocialModel {
    private(set) var circles: [CircleInfo] = []
    private(set) var rings: [Ring] = []
    private(set) var approvals: [Approval] = []
    private(set) var turns: [TurnSession] = []
    private(set) var feeds: [String: [FeedPost]] = [:]
    private(set) var sheets: [String: UIImage] = [:]
    private(set) var problem: LocalizedStringKey?
    /// Opened photo avatars by person, with the hash they were opened from.
    private(set) var avatars: [String: (sha: String, image: UIImage)] = [:]
    /// Members by circle, as last fetched (avatars on rows, the ring sheet, finding people pictured in a sheet).
    private(set) var circleMembers: [String: [Card]] = [:]
    /// The newest post per circle, for the "Mei posted a sheet" line under each circle.
    private(set) var latestPost: [String: FeedPost] = [:]
    /// Opened comments by post.
    private(set) var comments: [String: [OpenComment]] = [:]
    /// This person's @username without the @, to tell "you" apart in lists.
    var myHandle: String { profile.handle }
    /// Content keys of posts opened on this phone; a post's comments are sealed with a key derived from it.
    @ObservationIgnored private var postKeys: [String: Data] = [:]
    /// Group sheets waiting for approval: the exact bytes whose hash everyone approves, posted once they all do.
    @ObservationIgnored private var outgoing: [String: (circle: String, jpeg: Data)] = [:]
    @ObservationIgnored private let profile: ProfileModel
    @ObservationIgnored private var client: SocialClient?
    @ObservationIgnored private var keyPublished = false

    init(profile: ProfileModel) {
        self.profile = profile
        PushDelegate.credential = { [profile] in try await profile.deviceCredential() }
    }

    private func api() async throws -> SocialClient {
        if let client { return client }
        let credential = try await profile.deviceCredential()
        let made = SocialClient(credential: credential, origin: PirikuraEndpoint.origin)
        client = made
        if !keyPublished {
            try? await made.publishKey(suite: "x25519", publicKey: DeviceKeys.publicKey)
            keyPublished = true
        }
        return made
    }

    private func run(_ work: (SocialClient) async throws -> Void) async {
        do { problem = nil; try await work(try await api()) } catch { problem = "pk.social.offline" }
    }

    func refresh() async {
        await run { api in
            circles = try await api.circles()
            rings = (try? await api.rings()) ?? []
            approvals = (try? await api.approvals()) ?? []
            turns = (try? await api.myTurns()) ?? []
        }
        // A group sheet everyone has approved goes up as soon as this phone notices.
        for approval in approvals where approval.mine && approval.status == "approved" && outgoing[approval.id] != nil {
            _ = await postApproved(approval.id)
        }
        await shareAvatar()
    }

    // MARK: Photo avatars

    /// Seals this person's photo avatar to every device of everyone who shares a circle or Take turns session with
    /// them, again whenever that set of keys or the photo changes. Sticker and letter avatars need nothing.
    private func shareAvatar() async {
        let defaults = UserDefaults.standard
        guard profile.avatar.kind == .photo, let photo = ProfilePhoto.load(), let jpeg = Self.avatarJPEG(photo) else {
            if defaults.string(forKey: "pk.avatar.sealedFor") != nil {
                await run { try? await $0.deleteAvatar() }
                defaults.removeObject(forKey: "pk.avatar.sealedFor")
            }
            return
        }
        await run { api in
            var keys: [DeviceKey] = []
            for circle in circles { keys += (try? await api.circleKeys(circle.id).flatMap(\.devices)) ?? [] }
            for turn in turns { keys += (try? await api.turnKeys(turn.id).flatMap(\.devices)) ?? [] }
            var seen = Set<String>()
            keys = keys.filter { seen.insert($0.keyId).inserted }
            guard !keys.isEmpty else { return }
            let fingerprint = Envelope.hash(jpeg) + "|" + keys.map(\.keyId).sorted().joined(separator: ",")
            guard defaults.string(forKey: "pk.avatar.sealedFor") != fingerprint else { return }
            let me = try await api.card(pass: api.cardPass()).personId
            try await api.uploadAvatar(ciphertext: Envelope.seal(jpeg, to: keys, context: "pirikura/avatar/\(me)"))
            defaults.set(fingerprint, forKey: "pk.avatar.sealedFor")
        }
    }

    /// Small enough for the 512 KiB limit once sealed.
    private static func avatarJPEG(_ image: UIImage) -> Data? {
        let side: CGFloat = 320
        let scale = side / max(min(image.size.width, image.size.height), 1)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        return square.jpegData(compressionQuality: 0.8)
    }

    /// Fetches and opens a person's photo avatar when their card says there's a new one.
    func loadAvatar(_ card: Card) async {
        guard card.avatar.kind == .photo, let blob = card.avatarBlob, avatars[card.personId]?.sha != blob.sha256,
              let data = try? await api().avatarBlob(card.personId),
              let plain = try? Envelope.open(data, context: "pirikura/avatar/\(card.personId)"),
              let image = UIImage(data: plain) else { return }
        avatars[card.personId] = (blob.sha256, image)
    }

    // MARK: Circles

    /// The emoji travels at the front of the name, so every member sees the same one (the server keeps only a name).
    func create(name: String, emoji: String) async {
        let full = String((emoji + " " + name.trimmingCharacters(in: .whitespaces)).prefix(48))
        await run { _ = try await $0.createCircle(name: full) }
        await refresh()
        await PushDelegate.ask()
    }

    func join(code: String) async { await run { _ = try await $0.joinCircle(code: code) }; await refresh(); await PushDelegate.ask() }

    /// Members leave; the owner can't, so for them this deletes the circle with everything in it.
    func leave(_ circle: CircleInfo) async {
        await run { api in
            if circle.owner { try await api.deleteCircle(circle.id) } else { try await api.leaveCircle(circle.id) }
        }
        await refresh()
    }

    func invite(_ circle: CircleInfo) async -> CircleInviteLink? {
        var link: CircleInviteLink?
        await run { link = try await $0.invite(to: circle.id) }
        return link
    }

    func members(_ circle: CircleInfo) async -> [Card] {
        var cards: [Card] = []
        await run { cards = try await $0.members(circle.id) }
        if !cards.isEmpty { circleMembers[circle.id] = cards }
        return cards
    }

    /// The newest post in each circle (metadata only; nothing is opened) for the line under each circle.
    func loadActivity() async {
        await run { api in
            for circle in circles {
                if let newest = try? await api.feed(circle.id).first { latestPost[circle.id] = newest }
                if circleMembers[circle.id] == nil, let cards = try? await api.members(circle.id) { circleMembers[circle.id] = cards }
            }
        }
    }

    /// An open Take turns session started with this circle, if any.
    func turn(for circle: CircleInfo) -> TurnSession? { turns.first { $0.circle == circle.id && $0.phase != "finished" } }

    /// Ring a circle to a live booth: members get a notification and join with one tap.
    func ring(_ circle: CircleInfo, code: String) async -> Bool {
        var ok = false
        await run { _ = try await $0.ring(circle.id, sessionCode: code); ok = true }
        return ok
    }

    /// Finds the people pictured in a booth sheet by their @username among everyone this person shares a circle or
    /// Take turns session with (a live roster carries handles, not person ids). Unmatched people are left out.
    func resolve(_ people: [Participant]) async -> [UUID: Card] {
        await refresh()
        for circle in circles where circleMembers[circle.id] == nil { _ = await members(circle) }
        var byHandle: [String: Card] = [:]
        for card in circleMembers.values.flatMap({ $0 }) { byHandle[Self.normal(card.handle)] = card }
        var out: [UUID: Card] = [:]
        var fromTurns: [String: String] = [:]
        for turn in turns { for p in turn.participants { fromTurns[Self.normal(p.handle)] = p.personId } }
        for person in people {
            guard let handle = person.handle.map(Self.normal), !handle.isEmpty else { continue }
            if let card = byHandle[handle] {
                out[person.id] = card
            } else if let id = fromTurns[handle], let card = try? await api().card(person: id) {
                out[person.id] = card
            }
        }
        return out
    }

    static func normal(_ handle: String) -> String {
        (handle.hasPrefix("@") ? String(handle.dropFirst()) : handle).lowercased()
    }

    // MARK: Feed

    func loadFeed(_ circle: CircleInfo) async {
        await run { api in
            let posts = try await api.feed(circle.id)
            feeds[circle.id] = posts
            if let newest = posts.first { latestPost[circle.id] = newest }
            for post in posts where sheets[post.id] == nil {
                guard let blob = try? await api.postBlob(post.id),
                      let opened = try? Envelope.openWithKey(blob, context: "pirikura/post/\(circle.id)") else { continue }
                // A group sheet is shown only if it's exactly the sheet everyone approved.
                if let hash = post.contentHash, Envelope.hash(opened.plaintext) != hash { continue }
                postKeys[post.id] = opened.key
                sheets[post.id] = UIImage(data: opened.plaintext)
            }
        }
    }

    /// Whether this phone can read and write a post's comments (it has opened the post).
    func canComment(on post: FeedPost) -> Bool { post.allowComments && postKeys[post.id] != nil }

    func loadComments(_ post: FeedPost) async {
        guard let key = postKeys[post.id] else { return }
        await run { api in
            comments[post.id] = try await api.comments(post.id).map { comment in
                let text = Data(base64Encoded: comment.ciphertext).flatMap { Envelope.openComment($0, postKey: key, post: post.id) }
                return OpenComment(comment: comment, text: text)
            }
        }
    }

    func addComment(_ text: String, to post: FeedPost, in circle: CircleInfo) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let key = postKeys[post.id],
              let sealed = try? Envelope.sealComment(String(trimmed.prefix(280)), postKey: key, post: post.id),
              sealed.count <= 2048 else { return false }
        var ok = false
        await run { _ = try await $0.comment(post.id, ciphertext: sealed); ok = true }
        await loadComments(post)
        await loadFeed(circle)
        return ok
    }

    /// Posts a Solo sheet straight away.
    func post(_ image: UIImage, to circle: CircleInfo) async -> Bool {
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return false }
        return await post(jpeg: jpeg, circle: circle.id, approval: nil)
    }

    private func post(jpeg: Data, circle: String, approval: String?) async -> Bool {
        var ok = false
        await run { api in
            let keys = try await api.circleKeys(circle).flatMap(\.devices)
            let sealed = try Envelope.seal(jpeg, to: keys, context: "pirikura/post/\(circle)")
            _ = try await api.post(circle, ciphertext: sealed, group: approval != nil, approval: approval)
            ok = true
        }
        return ok
    }

    /// Asks everyone pictured to approve this exact sheet (its hash). The bytes are kept so the post, once everyone
    /// approves, is exactly what they saw.
    func askApproval(for image: UIImage, circle: CircleInfo, pictured: [String]) async -> Approval? {
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return nil }
        var approval: Approval?
        await run { api in
            let asked = try await api.askApproval(circle: circle.id, contentHash: Envelope.hash(jpeg), pictured: pictured)
            approval = asked
            outgoing[asked.id] = (circle.id, jpeg)
            // A preview so the people asked can see what they approve, sealed only to them and to this person. People
            // pictured needn't be in the circle, so their keys come one person at a time.
            var keys: [DeviceKey] = []
            for person in Set(pictured + [asked.author.personId]) {
                keys += (try? await api.personKeys(person).devices) ?? []
            }
            if let small = Self.previewJPEG(image), !keys.isEmpty {
                try? await api.addPreview(circle: circle.id, approval: asked.id,
                                          ciphertext: Envelope.seal(small, to: keys, context: "pirikura/preview/\(asked.id)"))
            }
        }
        await refresh()
        return approval
    }

    /// Reads one approval again; posts the sheet when everyone has approved it. Returns the latest approval.
    func postApproved(_ id: String) async -> Approval? {
        var latest: Approval?
        await run { latest = try await $0.approval(id) }
        guard let approval = latest else { return nil }
        if approval.status == "approved", let waiting = outgoing[id] {
            if await post(jpeg: waiting.jpeg, circle: waiting.circle, approval: id) {
                outgoing[id] = nil
                await run { latest = try await $0.approval(id) }
            }
        }
        return latest
    }

    /// Whether this phone still holds the sheet for an approval (it is posted automatically when approved).
    func isWaiting(_ approval: Approval) -> Bool { outgoing[approval.id] != nil }

    /// The preview is a smaller copy (the server takes up to 4 MiB); its hash isn't the sheet's, so approvers check
    /// what they see, and the decision stays bound to the full sheet's hash.
    private static func previewJPEG(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let small = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        for quality in [0.8, 0.6, 0.4] {
            if let data = small.jpegData(compressionQuality: quality), data.count < 3_800_000 { return data }
        }
        return nil
    }

    /// Opens the sealed preview of a sheet this person is asked to approve. Nil when there is none or it can't open.
    func preview(for approval: Approval) async -> UIImage? {
        guard let blob = try? await api().preview(approval.id),
              let plain = try? Envelope.open(blob, context: "pirikura/preview/\(approval.id)") else { return nil }
        return UIImage(data: plain)
    }

    /// Approves or declines the sheet the author asked about. The decision is bound to that sheet's hash, so it can't
    /// be reused for a different image.
    func decide(_ approval: Approval, approve: Bool) async {
        await run { _ = try await $0.decide(approval.id, approve: approve, contentHash: approval.contentHash) }
        await refresh()
    }

    func react(_ post: FeedPost, _ reaction: String?, in circle: CircleInfo) async {
        await run { _ = try await $0.react(post.id, reaction) }
        await loadFeed(circle)
    }

    // MARK: Take turns

    func startTurns(style: String, circle: CircleInfo?) async -> TurnSession? {
        var session: TurnSession?
        await run { session = try await $0.startTurns(style: style, circle: circle?.id) }
        await refresh()
        await PushDelegate.ask()
        return session
    }

    func joinTurns(code: String) async -> TurnSession? {
        var session: TurnSession?
        await run { session = try await $0.joinTurns(code: code) }
        await refresh()
        return session
    }

    /// Adds an encrypted piece (cut-out, composite, decoration ops or sheet) for everyone taking part.
    func addPiece(_ data: Data, kind: String, to turn: TurnSession) async -> Bool {
        var ok = false
        await run { api in
            let keys = try await api.turnKeys(turn.id).flatMap(\.devices)
            _ = try await api.addPiece(turn.id, kind: kind, ciphertext: Envelope.seal(data, to: keys, context: "pirikura/turn/\(turn.id)/\(kind)"))
            ok = true
        }
        return ok
    }

    func pieces(of turn: TurnSession, kind: String) async -> [(TurnPiece, Data)] {
        var out: [(TurnPiece, Data)] = []
        await run { api in
            for piece in try await api.pieces(turn.id) where piece.kind == kind {
                if let blob = try? await api.piece(turn.id, piece.id),
                   let plain = try? Envelope.open(blob, context: "pirikura/turn/\(turn.id)/\(kind)") { out.append((piece, plain)) }
            }
        }
        return out
    }

    func ready(_ turn: TurnSession) async { await run { try await $0.ready(turn.id) }; await refresh() }
    func pass(_ turn: TurnSession, to person: String? = nil) async { await run { try await $0.pass(turn.id, to: person) }; await refresh() }
    func finish(_ turn: TurnSession) async { await run { try await $0.finish(turn.id) }; await refresh() }
    func collected(_ turn: TurnSession) async { await run { try await $0.collected(turn.id) }; await refresh() }
    func end(_ turn: TurnSession) async { await run { try await $0.endTurns(turn.id) }; await refresh() }
    func reload(_ turn: TurnSession) async -> TurnSession? {
        var fresh: TurnSession?
        await run { fresh = try await $0.turns(turn.id) }
        return fresh
    }

    /// Piece metadata only (who added what, and when), without downloading anything.
    func pieceList(of turn: TurnSession) async -> [TurnPiece] {
        var out: [TurnPiece] = []
        await run { out = try await $0.pieces(turn.id) }
        return out
    }
}

/// A comment with its text opened on this phone (nil when it can't be opened here).
struct OpenComment: Identifiable {
    let comment: FeedComment
    let text: String?
    var id: String { comment.id }
}
