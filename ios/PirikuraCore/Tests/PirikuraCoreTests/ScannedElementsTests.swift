import Foundation
import Testing
@testable import PirikuraCore

@Test func scannedVariantsReuseOneRecordingOnlyWhenSelected() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = ScannedElements(root: root)
    let original = Data([1, 2, 3])
    let mask = Data([4, 5, 6])
    let anime = Data([7, 8, 9])
    let clipArt = Data([10, 11, 12])
    let bell = ElementSound(data: Data([15, 16]), caption: "Bell")
    let element = try await library.save(original: original, mask: mask, variants: [.anime: anime, .clipArt: clipArt], sound: bell)
    let reopened = ScannedElements(root: root)
    let first = try await reopened.selection(element.id, style: .anime, includeSound: true)
    let second = try await reopened.selection(element.id, style: .clipArt, includeSound: true)
    let visual = try await reopened.selection(element.id, style: .anime, includeSound: false)
    #expect(first.artwork == anime && second.artwork == clipArt && visual.artwork == anime)
    #expect(first.sound?.data == bell.data && second.sound?.data == bell.data && visual.sound == nil)
    let existing = try #require(element.sound)
    let folder = root.appendingPathComponent(element.id.uuidString)
    try await reopened.replaceSound(ElementSound(data: Data([17, 18]), caption: "Second bell"), of: element.id)
    #expect(try Data(contentsOf: folder.appendingPathComponent(existing.reference.filename)) == bell.data)
    try await reopened.removeSound(from: element.id)
    #expect(try await reopened.sound(element.id) == nil)
    #expect(try await reopened.artwork(element.id, style: .clipArt) == clipArt)
    #expect(try Data(contentsOf: folder.appendingPathComponent("Original")) == original)
    #expect(try Data(contentsOf: folder.appendingPathComponent("Mask.png")) == mask)
}

@Test func legacyElementManifestAndDraftSoundDecodeWithSilentDefaults() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let id = UUID()
    let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let legacy = Data("""
        {"id":"\(id.uuidString)","dates":0,"styles":["anime","clipArt"]}
        """.utf8)
    try legacy.write(to: folder.appendingPathComponent("Object.json"))
    let library = ScannedElements(root: root)
    let object = try #require(try await library.list().first)
    #expect(object.styles == [.anime, .clipArt] && object.sound == nil)

    let layer = Layer(content: .sticker("★"))
    let reference = MediaReference(format: .m4a)
    var plan = MediaPlan(stickerSounds: [layer.id: StickerSound(reference: reference)])
    #expect(plan.filmSounds(for: [layer]).isEmpty)
    plan.stickerSounds[layer.id]?.includedInFilm = true
    plan.stickerSounds[layer.id]?.offset = 1.25
    #expect(plan.filmSounds(for: [layer]).map(\.offset) == [1.25])
    #expect(plan.filmSounds(for: []).isEmpty)
    plan.stickerSounds[layer.id]?.muted = true
    #expect(plan.filmSounds(for: [layer]).isEmpty && plan.auxiliaryMedia == [reference])
}

@Test func deletingASavedObjectRemovesEveryStyleAndOnlyThatObject() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = ScannedElements(root: root)
    let keep = try await library.save(original: Data([1]), mask: Data([2]), variants: [.sketch: Data([3])])
    let drop = try await library.save(original: Data([4]), mask: Data([5]), variants: [.anime: Data([6]), .clay: Data([7])],
                                      sound: ElementSound(data: Data([8]), caption: "Pop"))
    try await library.delete(drop.id)
    #expect(try await library.list().map(\.id) == [keep.id])
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(drop.id.uuidString).path))
    await #expect(throws: (any Error).self) { try await library.delete(drop.id) }
}
