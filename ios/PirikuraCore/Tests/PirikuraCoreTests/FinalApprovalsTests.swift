import Foundation
import Testing
@testable import PirikuraCore

private func finalSnapshot(approvals: String, claims: String = "[]") throws -> RoomSnapshot {
    try JSONDecoder().decode(RoomSnapshot.self, from: Data("""
        {"roomId":"room","memberId":"host","revision":"r1","locked":false,
         "members":[{"id":"host","name":"Aoi","status":"host"},{"id":"mika","name":"Mika","status":"approved"},
                    {"id":"jun","name":"Jun","status":"approved"}],
         "previews":[{"id":"a2","slot":1,"subject":"frame-two","regions":{},"participants":["host","jun"]},
                     {"id":"a1","slot":0,"subject":"frame-one","regions":{},"participants":["host","mika"]}],
         "approvals":\(approvals),
         "layers":[{"id":"l1","author":"mika","version":"mika-caption","kind":"text",
                    "x":0.5,"y":0.5,"scale":1,"rotation":0,"z":0,"color":"#784363","text":"Hi"}],
         "faceClaims":\(claims),"finalized":false,"finalAvailable":false}
        """.utf8))
}

private func grant(_ member: String, _ subject: String, _ purpose: String, granted: Int = 1) -> String {
    #"{"subject":"\#(subject)","purpose":"\#(purpose)","audience":"room","granted":\#(granted),"member":"\#(member)"}"#
}

@Test func finalizeListsEveryApprovalTheServiceStillNeeds() throws {
    let snapshot = try finalSnapshot(approvals: "[" + [
        grant("host", "frame-one", "preview"), grant("host", "frame-one", "download"),
        grant("host", "frame-two", "preview"), grant("host", "frame-two", "download"),
        grant("mika", "frame-one", "preview"),
        grant("jun", "frame-two", "preview", granted: 0),
    ].joined(separator: ",") + "]")
    let pending = FinalApprovals.pending(in: snapshot)
    #expect(pending == [
        PendingApproval(member: "mika", kind: .frameDownload, slot: 0),
        PendingApproval(member: "jun", kind: .framePreview, slot: 1),
        PendingApproval(member: "jun", kind: .frameDownload, slot: 1),
        PendingApproval(member: "mika", kind: .layer),
    ])
    #expect(FinalApprovals.waitingMembers(in: snapshot).map(\.name) == ["Mika", "Jun"])
}

@Test func finalizeIsClearWhenEveryoneApprovedIncludingFaceLooks() throws {
    let all = [
        grant("host", "frame-one", "preview"), grant("host", "frame-one", "download"),
        grant("host", "frame-two", "preview"), grant("host", "frame-two", "download"),
        grant("mika", "frame-one", "preview"), grant("mika", "frame-one", "download"),
        grant("jun", "frame-two", "preview"), grant("jun", "frame-two", "download"),
        grant("mika", "mika-caption", "download"),
    ]
    let claim = #"[{"subject":"a2:face1","member":"jun","look":"y2k","approvalSubject":"jun-look"}]"#
    let waiting = try finalSnapshot(approvals: "[" + all.joined(separator: ",") + "]", claims: claim)
    #expect(FinalApprovals.pending(in: waiting) == [PendingApproval(member: "jun", kind: .faceLook, slot: 1)])
    let done = try finalSnapshot(approvals: "[" + (all + [grant("jun", "jun-look", "download")]).joined(separator: ",") + "]",
                                 claims: claim)
    #expect(FinalApprovals.pending(in: done).isEmpty)
    #expect(FinalApprovals.waitingMembers(in: done).isEmpty)
}

@Test func needsReviewPlaceholderIsNotAFrame() throws {
    // Codex's host snapshot after a guest removed their appearance from slot 2: the placeholder keeps
    // the withdrawn asset ID, with no face regions or participants.
    let snapshot = try JSONDecoder().decode(RoomSnapshot.self, from: Data("""
        {"roomId":"room","memberId":"host","revision":"r2","locked":false,
         "members":[{"id":"host","name":"Aoi","status":"host"}],
         "previews":[{"id":"a1","slot":0,"subject":"frame-one","regions":{},"participants":["host"],"needsReview":false},
                     {"id":"gone","slot":2,"subject":"gone","regions":{},"participants":[],"needsReview":true}],
         "approvals":[\(grant("host", "frame-one", "preview")),\(grant("host", "frame-one", "download"))],
         "layers":[],"faceClaims":[],"finalized":false,"finalAvailable":false}
        """.utf8))
    #expect(snapshot.admittedPreviews.map(\.id) == ["a1"])
    #expect(snapshot.slotsNeedingReview == [2])
    #expect(FinalApprovals.pending(in: snapshot).isEmpty)
}

@Test func olderSnapshotsWithoutNeedsReviewStillDecode() throws {
    let snapshot = try finalSnapshot(approvals: "[]")
    #expect(snapshot.admittedPreviews.count == 2)
    #expect(snapshot.slotsNeedingReview.isEmpty)
}
