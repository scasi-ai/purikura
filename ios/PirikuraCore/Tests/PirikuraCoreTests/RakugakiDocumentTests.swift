import Foundation
import Testing
@testable import PirikuraCore

private let me = UUID()
private let friend = UUID()

@Test func addMoveAndUndoAreMine() {
    var doc = RakugakiDocument()
    let heart = doc.add(.sticker("💖"), to: 0, by: me)
    let r1 = doc.transform(heart.id, on: 0, center: Point(x: 0.2, y: 0.3), scale: 2, rotation: 15, by: me)
    #expect(r1)
    #expect(doc.items(on: 0).first?.scale == 2)
    doc.undo(me)
    #expect(doc.items(on: 0).first?.center == .center)
    #expect(doc.items(on: 0).first?.scale == 1)
    doc.undo(me)
    #expect(doc.items(on: 0).isEmpty)
    doc.redo(me)
    #expect(doc.items(on: 0).count == 1)
}

@Test func undoOnlyTakesBackYourOwnChanges() {
    var doc = RakugakiDocument()
    _ = doc.add(.stroke(pen: .neon, colour: 0x2EF2FF, width: 6, points: [Point(x: 0, y: 0), Point(x: 1, y: 1)]), to: 1, by: me)
    _ = doc.add(.text("BFF", style: "outline"), to: 1, by: friend)
    doc.undo(me)
    #expect(doc.items(on: 1).count == 1)
    if case .text = doc.items(on: 1)[0].content {} else { Issue.record("the friend's text should stay") }
    #expect(!doc.canUndo(me))
    #expect(doc.canUndo(friend))
}

@Test func deleteAndRelayerCanBeUndone() {
    var doc = RakugakiDocument()
    let a = doc.add(.sticker("⭐️"), to: 0, by: me)
    let b = doc.add(.sticker("🌸"), to: 0, by: me)
    doc.sendToBack(b.id, on: 0, by: me)
    #expect(doc.items(on: 0).map(\.id) == [b.id, a.id])
    doc.undo(me)
    #expect(doc.items(on: 0).map(\.id) == [a.id, b.id])
    doc.delete(a.id, on: 0, by: friend)
    #expect(doc.items(on: 0).map(\.id) == [b.id])
    doc.undo(friend)
    #expect(doc.items(on: 0).map(\.id) == [a.id, b.id])
}

@Test func copyToAllShotsIsOneUndoStep() {
    var doc = RakugakiDocument()
    let frame = doc.add(.sticker("frame.hearts"), to: 2, by: me)
    doc.copyToAllShots(frame.id, from: 2, shotCount: 6, by: me)
    for shot in 0..<6 { #expect(doc.items(on: shot).count == 1) }
    doc.undo(me)
    #expect(doc.items(on: 2).count == 1)
    #expect(doc.items(on: 0).isEmpty && doc.items(on: 5).isEmpty)
}

@Test func whoeverHoldsAStickerHasIt() {
    var doc = RakugakiDocument()
    let s = doc.add(.sticker("🦄"), to: 0, by: me)
    let r2 = doc.grab(s.id, by: friend)
    #expect(r2)
    let r3 = doc.grab(s.id, by: me)
    #expect(!r3)
    let r4 = doc.transform(s.id, on: 0, center: Point(x: 0.9, y: 0.9), scale: 1, rotation: 0, by: me)
    #expect(!r4)
    doc.delete(s.id, on: 0, by: me)
    #expect(doc.items(on: 0).count == 1)
    let r5 = doc.transform(s.id, on: 0, center: Point(x: 0.1, y: 0.1), scale: 1, rotation: 0, by: friend)
    #expect(r5)
    doc.release(s.id, by: friend)
    let r6 = doc.grab(s.id, by: me)
    #expect(r6)
}

@Test func backgroundsSwapPerShotAndUndo() {
    var doc = RakugakiDocument()
    doc.setBackground("world.beach", on: 3, by: me)
    doc.setBackground("theme.neon", on: 3, by: me)
    #expect(doc.backgrounds[3] == "theme.neon")
    doc.undo(me)
    #expect(doc.backgrounds[3] == "world.beach")
    #expect(doc.backgrounds[0] == nil)
}

@Test func remoteOpsApplyWithoutTouchingMyUndo() {
    var doc = RakugakiDocument()
    let item = RakugakiDocument.Item(id: UUID(), author: friend, content: .sticker("✨"), center: .center, scale: 1, rotation: 0, z: 1, faceAnchor: nil)
    doc.applyRemote([.add(shot: 0, item: item), .add(shot: 0, item: item)])
    #expect(doc.items(on: 0).count == 1)
    #expect(!doc.canUndo(me))
    #expect(doc.decorationCounts[0] == 1)
}

@Test func theLastLocalEditIsReadyToSend() {
    var doc = RakugakiDocument()
    let a = doc.add(.sticker("💖"), to: 0, by: me)
    if case .add(let shot, let item) = doc.lastOps.first { #expect(shot == 0 && item.id == a.id) } else { Issue.record("add") }
    var other = RakugakiDocument()
    other.applyRemote(doc.lastOps)
    #expect(other.items(on: 0).map(\.id) == [a.id])
}

@Test func stylesApplyPerShotOrToAllAndUndo() {
    var doc = RakugakiDocument()
    doc.setStyle("anime", on: 1, by: me)
    #expect(doc.styles[1] == "anime")
    doc.setStyleOnAllShots("sketch", shotCount: 6, by: me)
    #expect((0..<6).allSatisfy { doc.styles[$0] == "sketch" })
    doc.undo(me)
    #expect(doc.styles[1] == "anime" && doc.styles[0] == nil)
}

// MARK: 3D stickers (boards 7.4e)

@Test func a3DStickerTurnsOnThreeAxesAndUndoes() {
    var doc = RakugakiDocument()
    let crown = doc.add(.model3D("pack:crown:kawaii"), to: 0, by: me)
    #expect(doc.items(on: 0)[0].orientation == nil)
    let r120 = doc.orient(crown.id, on: 0, to: .init(pitch: 20, yaw: -40, roll: 5), by: me)
    #expect(r120)
    #expect(doc.items(on: 0)[0].orientation == .init(pitch: 20, yaw: -40, roll: 5))
    doc.orient(crown.id, on: 0, to: .init(pitch: 20, yaw: 200, roll: 5), by: me)
    #expect(doc.items(on: 0)[0].orientation?.yaw == -160)
    doc.undo(me)
    #expect(doc.items(on: 0)[0].orientation == .init(pitch: 20, yaw: -40, roll: 5))
    doc.undo(me)
    #expect(doc.items(on: 0)[0].orientation == nil)
    doc.redo(me)
    #expect(doc.items(on: 0)[0].orientation?.pitch == 20)
}

@Test func snappingToAFaceIsOneUndoStepAndMovingUnsnaps() {
    var doc = RakugakiDocument()
    let heart = doc.add(.model3D("pack:heart:kawaii"), to: 1, by: me)
    doc.snap(heart.id, on: 1, toFace: 1, center: Point(x: 0.7, y: 0.25), scale: 1.4, rotation: -8,
             orientation: .init(pitch: 0, yaw: 30, roll: 0), by: me)
    var item = doc.items(on: 1)[0]
    #expect(item.faceAnchor == 1 && item.center == Point(x: 0.7, y: 0.25) && item.scale == 1.4 && item.orientation?.yaw == 30)
    doc.transform(heart.id, on: 1, center: Point(x: 0.2, y: 0.2), scale: 1.4, rotation: -8, by: me)
    #expect(doc.items(on: 1)[0].faceAnchor == nil)
    doc.undo(me)
    #expect(doc.items(on: 1)[0].faceAnchor == 1)
    doc.undo(me)
    item = doc.items(on: 1)[0]
    #expect(item.faceAnchor == nil && item.center == .center && item.scale == 1 && item.orientation == nil)
}

@Test func matchingTheLightIsUndoableAndCopiesWithTheSticker() {
    var doc = RakugakiDocument()
    let star = doc.add(.model3D("pack:star:neon"), to: 0, by: me)
    doc.setMatchesLight(true, for: star.id, on: 0, by: me)
    doc.orient(star.id, on: 0, to: .init(pitch: 5, yaw: 10, roll: 15), by: me)
    doc.copyToAllShots(star.id, from: 0, shotCount: 3, by: me)
    #expect(doc.items(on: 2)[0].matchesLight == true && doc.items(on: 2)[0].orientation?.roll == 15)
    doc.undo(me); doc.undo(me); doc.undo(me)
    #expect(doc.items(on: 0)[0].matchesLight == nil)
}

@Test func someoneElseHoldingA3DStickerBlocksTurningIt() {
    var doc = RakugakiDocument()
    let bow = doc.add(.model3D("pack:bow:sakura"), to: 0, by: me)
    doc.grab(bow.id, by: friend)
    let r163 = doc.orient(bow.id, on: 0, to: .standard, by: me)
    #expect(!r163)
    #expect(doc.items(on: 0)[0].orientation == nil)
}

@Test func itemsSavedBefore3DFieldsStillDecode() throws {
    let item = RakugakiDocument.Item(id: UUID(), author: me, content: .model3D("pack:cake:kawaii"), center: .center, scale: 1,
                                     rotation: 0, z: 1, faceAnchor: 2, orientation: .init(pitch: 1, yaw: 2, roll: 3), matchesLight: true)
    let data = try JSONEncoder().encode(item)
    #expect(try JSONDecoder().decode(RakugakiDocument.Item.self, from: data) == item)
    var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["orientation"] = nil
    json["matchesLight"] = nil
    let old = try JSONDecoder().decode(RakugakiDocument.Item.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old.orientation == nil && old.matchesLight == nil && old.faceAnchor == 2)
}

@Test func threeDOpsTravelToFriends() throws {
    var doc = RakugakiDocument()
    let crown = doc.add(.model3D("pack:crown:kawaii"), to: 0, by: me)
    var other = RakugakiDocument()
    other.applyRemote(doc.lastOps)
    doc.snap(crown.id, on: 0, toFace: 0, center: Point(x: 0.4, y: 0.2), scale: 2, rotation: 0, orientation: .standard, by: me)
    let wire = try JSONDecoder().decode([RakugakiDocument.Op].self, from: JSONEncoder().encode(doc.lastOps))
    other.applyRemote(wire)
    #expect(other.items(on: 0)[0].faceAnchor == 0 && other.items(on: 0)[0].orientation == .standard)
}

@Test func motionAndArtSurviveUndoAndAllShots() {
    var doc = RakugakiDocument()
    let bird = doc.add(.image("ref"), to: 0, by: me, motion: "bob", art: "budgies/greenFly/none")
    #expect(doc.items(on: 0)[0].motion == "bob" && doc.items(on: 0)[0].art == "budgies/greenFly/none")
    doc.copyToAllShots(bird.id, from: 0, shotCount: 3, by: me)
    for shot in 1..<3 {
        #expect(doc.items(on: shot).first?.motion == "bob")
        #expect(doc.items(on: shot).first?.art == "budgies/greenFly/none")
    }
    doc.delete(bird.id, on: 0, by: me)
    #expect(doc.items(on: 0).isEmpty)
    doc.undo(me)
    #expect(doc.items(on: 0).first?.motion == "bob")
    doc.undo(me)
    doc.redo(me)
    #expect(doc.items(on: 2).first?.art == "budgies/greenFly/none")
    let plain = doc.add(.sticker("💖"), to: 1, by: me)
    #expect(plain.motion == nil && plain.art == nil)
}

@Test func itemsWithoutMotionStillDecode() throws {
    let item = RakugakiDocument.Item(id: UUID(), author: me, content: .sticker("⭐️"), center: .center, scale: 1, rotation: 0, z: 1,
                                     faceAnchor: nil, motion: "spin", art: nil)
    let data = try JSONEncoder().encode(item)
    #expect(try JSONDecoder().decode(RakugakiDocument.Item.self, from: data) == item)
    var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["motion"] = nil
    json["art"] = nil
    let old = try JSONDecoder().decode(RakugakiDocument.Item.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old.motion == nil && old.art == nil)
}

@Test func motionTravelsToFriends() throws {
    var doc = RakugakiDocument()
    _ = doc.add(.text("YAY", style: "bubble"), to: 0, by: me, motion: "wiggle")
    let wire = try JSONDecoder().decode([RakugakiDocument.Op].self, from: JSONEncoder().encode(doc.lastOps))
    var other = RakugakiDocument()
    other.applyRemote(wire)
    #expect(other.items(on: 0).first?.motion == "wiggle")
}

@Test func undoAndRedoAreReadyToSendToo() {
    var doc = RakugakiDocument()
    var other = RakugakiDocument()
    let heart = doc.add(.sticker("💖"), to: 0, by: me)
    other.applyRemote(doc.takeLastOps())
    doc.transform(heart.id, on: 0, center: Point(x: 0.2, y: 0.3), scale: 2, rotation: 15, by: me)
    other.applyRemote(doc.takeLastOps())

    doc.undo(me)
    other.applyRemote(doc.takeLastOps())
    #expect(other.items(on: 0).first?.center == .center && other.items(on: 0).first?.scale == 1)
    doc.undo(me)
    other.applyRemote(doc.takeLastOps())
    #expect(other.items(on: 0).isEmpty)
    doc.redo(me)
    other.applyRemote(doc.takeLastOps())
    #expect(other.items(on: 0).map(\.id) == [heart.id])
}

@Test func anEditThatChangesNothingSendsNothing() {
    var doc = RakugakiDocument()
    let heart = doc.add(.sticker("💖"), to: 0, by: me)
    _ = doc.takeLastOps()
    doc.grab(heart.id, by: friend)
    doc.delete(heart.id, on: 0, by: me)   // refused: the friend holds it
    #expect(doc.takeLastOps().isEmpty)
    #expect(doc.items(on: 0).count == 1)
}

@Test func aStyleOnSomeShotsIsOneUndoStep() {
    var doc = RakugakiDocument()
    doc.setStyle("playgroundAnimation", onShots: [0, 2], by: me)
    #expect(doc.styles == [0: "playgroundAnimation", 2: "playgroundAnimation"])
    doc.undo(me)
    #expect(doc.styles.isEmpty)
}
