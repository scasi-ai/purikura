import Foundation
import Testing
@testable import PirikuraCore

@Test func hostAgentPreviewsAndBatchesOnlyOwnedLayers() throws {
    let snapshot = try roomAgentSnapshot()
    let draft = RoomAgentDraft(snapshot, layout: .strip)
    let caption = try #require(draft.items.first)
    #expect(draft.items.map(\.id) == ["host-caption", "host-decoration"])
    let request = "キャプションを「春の写真」に変更して小さく"
    guard case let .proposal(operations) = EditingAgent.interpret(request, project: draft.project, selectedLayer: caption.layer.id) else {
        Issue.record("The host's caption should be editable in Japanese")
        return
    }
    #expect(operations.count == 2)
    let changes = try draft.changes(for: operations)
    let preview = draft.preview(changes)
    #expect(preview.design.layers[0].content == .text("春の写真"))
    #expect(draft.project.design.layers[0].content == .text("Original"))
    let batch = try draft.batch(for: changes, uploaded: [:])
    let edit = try #require(batch.edits.first)
    #expect(batch.baseRevision == snapshot.revision && batch.edits.count == 1)
    #expect(edit.layerId == caption.id && edit.layer?.text == "春の写真")
    let scale = try #require(edit.layer?.scale)
    #expect(abs(scale - 0.82) < 0.000001)
    let undo = try draft.batch(for: changes.map(\.reversed), uploaded: [:])
    #expect(undo.edits.first?.layer?.text == "Original")
    #expect(throws: ProjectError.invalidManifest) { try draft.changes(for: [.setTheme(.christmas)]) }
}

@Test func sharedRestyleKeepsTheSourceAssociationAndRejectsUnapprovedDecorations() throws {
    let snapshot = try roomAgentSnapshot()
    let draft = RoomAgentDraft(snapshot, layout: .strip)
    let item = try #require(draft.items.last)
    #expect(item.layer.category == .background)
    let image = MediaReference(format: .png)
    let changes = try draft.changes(for: [.replaceAsset(item.layer.id, image)], renderedAssets: [image])
    #expect(throws: ProjectError.missingMedia) { try draft.batch(for: changes, uploaded: [:]) }
    let batch = try draft.batch(for: changes, uploaded: [image: "new-asset-id"])
    #expect(batch.edits.first?.sourceAsset == "original-asset")
    #expect(batch.edits.first?.layer?.asset == "new-asset-id")
    #expect(batch.edits.first?.layer?.fillsCanvas == true)
    let inverse = changes.map { $0.recordingUploads([image: "new-asset-id"]).reversed }
    let undo = try draft.batch(for: inverse, uploaded: [:])
    #expect(undo.edits.first?.sourceAsset == nil)
    #expect(undo.edits.first?.layer?.asset == "original-asset")
    let revoked = try roomAgentSnapshot(includeArtwork: false)
    #expect(revoked.revision == snapshot.revision && !draft.matches(revoked))
}

private func roomAgentSnapshot(includeArtwork: Bool = true) throws -> RoomSnapshot {
    try JSONDecoder().decode(RoomSnapshot.self, from: Data("""
        {"roomId":"private-room","memberId":"host-member","revision":"current-revision",
         "locked":false,"members":[],"previews":[],"approvals":[],"faceClaims":[],
         "finalized":false,"finalAvailable":false,"layers":[
           {"id":"host-caption","author":"host-member","version":"host-version","kind":"text",
            "x":0.5,"y":0.5,"scale":1,"rotation":0,"z":0,"color":"#784363","text":"Original"},
           {"id":"guest-caption","author":"guest-member","version":"guest-version","kind":"text",
            "x":0.5,"y":0.5,"scale":1,"rotation":0,"z":0,"color":"#784363","text":"Guest caption"}
          \(includeArtwork ? "," : "")
          \(includeArtwork ? """
           {"id":"host-decoration","author":"host-member","version":"image-version","kind":"asset",
            "x":0.5,"y":0.5,"scale":1,"rotation":0,"z":0,"color":"#784363",
            "asset":"original-asset","fillsCanvas":true,"canRestyleAsset":true}
          """ : "")
         ]}
        """.utf8))
}

@Test func hostTakeEditUsesOwnedClipAndEncodesAReversibleBatch() throws {
    let base = try roomAgentSnapshot()
    let encoded = try JSONEncoder().encode(base)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    object["motion"] = [
        ["id": "room-host-recording", "subject": "approved-recording", "slot": 0, "kind": "voice",
         "author": "host-member", "participants": ["host-member"], "mime": "audio/mp4", "downloadApproved": true],
        ["id": "room-guest-recording", "subject": "other-recording", "slot": 0, "kind": "voice",
         "author": "guest-member", "participants": ["guest-member"], "mime": "audio/mp4", "downloadApproved": true],
    ]
    let snapshot = try JSONDecoder().decode(RoomSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
    let draft = RoomAgentDraft(snapshot, layout: .strip)
    let take = try #require(draft.ownedTakes.first)
    #expect(draft.ownedTakes.count == 1)
    let command = "1.25秒にトリムしてミュート"
    let proposal = EditingAgent.interpret(command, project: draft.project, selectedLayer: nil, selectedRoomTake: take)
    #expect(proposal == .proposal([.mute(0), .trim(0, 1.25)]))
    let operations: [EditorOperation] = [.mute(0), .trim(0, 1.25)]
    #expect(throws: ProjectError.invalidManifest) { try draft.takeChange(for: operations, selected: "room-guest-recording") }
    let candidate = try draft.takeChange(for: operations, selected: take.id)
    let change = try #require(candidate)
    let caption = try draft.changes(for: [.putCaption("Spring")])
    let batch = try draft.batch(for: caption, take: change, uploaded: [:])
    #expect(batch.edits.count == 1)
    #expect(batch.takes == [.init(takeId: take.id, duration: 1.25, muted: true)])
    let undo = try draft.batch(for: [], take: change.reversed, uploaded: [:])
    let wire = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(undo)) as? [String: Any])
    let takes = try #require(wire["takes"] as? [[String: Any]])
    #expect(takes.first?["duration"] is NSNull)
    #expect(takes.first?["muted"] as? Bool == false)
}

@Test func deepThoughtPlansKeepTheExactBatchAndPreview() throws {
    let json = Data("""
    {"outcome":"plan","actions":[{"operation":"scale","targetId":"L1"}],
     "batch":{"applyId":"a1","baseRevision":"r1","edits":[{"layerId":"L1","operationId":"o1","action":"put",
       "layer":{"kind":"sticker","x":0.5,"y":0.5,"scale":1.4,"rotation":0,"z":0,"color":"#784363","asset":"star"}}],"takes":[]},
     "preview":{"previewId":"p1","baseRevision":"r1","expires":9,"takes":[],
       "layers":[{"layerId":"L1",
         "before":{"kind":"sticker","x":0.5,"y":0.5,"scale":1,"rotation":0,"z":0,"color":"#784363","asset":"star"},
         "after":{"kind":"sticker","x":0.5,"y":0.5,"scale":1.4,"rotation":0,"z":0,"color":"#784363","asset":"star"}}]}}
    """.utf8)
    let plan = try RoomAgentPlan(json: json)
    #expect(plan.outcome == "plan" && plan.previewId == "p1")
    #expect(plan.actions == [.init(operation: "scale", targetId: "L1", style: nil)])
    #expect(plan.changes.first?.after?.scale == 1.4)
    let batch = try #require(plan.batch)
    let object = try #require(try JSONSerialization.jsonObject(with: batch) as? [String: Any])
    #expect(object["applyId"] as? String == "a1" && (object["edits"] as? [Any])?.count == 1)

    let clarify = try RoomAgentPlan(json: Data(#"{"outcome":"clarify","targets":["L1","L2"]}"#.utf8))
    #expect(clarify.targets == ["L1", "L2"] && clarify.batch == nil && clarify.previewId == nil)
}
