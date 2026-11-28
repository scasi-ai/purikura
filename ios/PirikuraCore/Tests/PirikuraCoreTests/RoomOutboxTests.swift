import Foundation
import Testing
@testable import PirikuraCore

@Test @MainActor
func delayedAcknowledgementPreservesEditsFromAReopenedRoom() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("old-room.json")
    let original = RoomOutbox(file: file)
    let reopened = RoomOutbox(file: file)
    let first = RoomEdit(layerId: "first-layer", baseRevision: "revision", layer: nil)
    let later = RoomEdit(layerId: "second-layer", baseRevision: "revision", layer: nil)

    #expect(try original.enqueue(first).map(\.operationId) == [first.operationId])
    #expect(try reopened.pending().map(\.operationId) == [first.operationId])
    #expect(try reopened.enqueue(later).map(\.operationId) == [first.operationId, later.operationId])
    #expect(try original.acknowledge(first.operationId).map(\.operationId) == [later.operationId])
    #expect(try reopened.acknowledge(first.operationId).map(\.operationId) == [later.operationId])

    let newRoom = RoomOutbox(file: root.appendingPathComponent("new-room.json"))
    #expect(try newRoom.enqueue(later).count == 1)
    try reopened.clear()
    #expect(try original.acknowledge(later.operationId).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(try newRoom.pending().map(\.operationId) == [later.operationId])
}
