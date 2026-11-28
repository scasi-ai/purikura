import Foundation

/// One approval the room still needs before the host can finalize, mirroring the service's
/// `final_requirements`: every participant of every visible frame approves its preview and download,
/// every layer author approves their layer's download, and every non-original face look is approved.
public struct PendingApproval: Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case framePreview, frameDownload, layer, faceLook
    }

    public let member: String
    public let kind: Kind
    /// The strip frame (0-based) for frame approvals and face looks, when known.
    public let slot: Int?

    public init(member: String, kind: Kind, slot: Int? = nil) {
        self.member = member
        self.kind = kind
        self.slot = slot
    }
}

public enum FinalApprovals {
    public static func pending(in snapshot: RoomSnapshot) -> [PendingApproval] {
        func granted(_ member: String, _ subject: String, _ purpose: String) -> Bool {
            snapshot.approvals.contains {
                $0.member == member && $0.subject == subject && $0.purpose == purpose && $0.granted == 1
            }
        }
        var missing: [PendingApproval] = []
        for preview in snapshot.admittedPreviews.sorted(by: { $0.slot < $1.slot }) {
            for member in preview.participants {
                if !granted(member, preview.subject, "preview") {
                    missing.append(PendingApproval(member: member, kind: .framePreview, slot: preview.slot))
                }
                if !granted(member, preview.subject, "download") {
                    missing.append(PendingApproval(member: member, kind: .frameDownload, slot: preview.slot))
                }
            }
        }
        for layer in snapshot.layers where !granted(layer.author, layer.version, "download") {
            missing.append(PendingApproval(member: layer.author, kind: .layer))
        }
        let slots = Dictionary(snapshot.admittedPreviews.map { ($0.id, $0.slot) }, uniquingKeysWith: { first, _ in first })
        for claim in snapshot.faceClaims where claim.look != "original" {
            guard let subject = claim.approvalSubject, !granted(claim.member, subject, "download") else { continue }
            let asset = claim.subject.split(separator: ":").first.map(String.init)
            missing.append(PendingApproval(member: claim.member, kind: .faceLook, slot: asset.flatMap { slots[$0] }))
        }
        var seen = Set<PendingApproval>()
        return missing.filter { seen.insert($0).inserted }
    }

    /// Members who still owe at least one approval, in room order.
    public static func waitingMembers(in snapshot: RoomSnapshot) -> [RoomMember] {
        let owing = Set(pending(in: snapshot).map(\.member))
        return snapshot.members.filter { owing.contains($0.id) }
    }
}
