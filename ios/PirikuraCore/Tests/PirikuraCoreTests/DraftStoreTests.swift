import Foundation
import Testing
@testable import PirikuraCore

@Test func seasonalPackVersionsAndSettingsSurviveAProjectRoundTrip() throws {
    let decoder = JSONDecoder()
    let originalPack = try decoder.decode(ThemeReference.self, from: Data(#"{"theme":"newYear","version":1}"#.utf8))
    #expect(originalPack.version == 1)
    #expect(ThemeReference(theme: .newYear).version == 2)
    var project = Project(language: .japanese)
    project.design.theme = ThemeReference(theme: .newYear)
    project.design.layout = .postcard
    project.mediaPlan = MediaPlan()
    project.mediaPlan?.seasonalMotion = true
    let greeting = try #require(project.design.theme.theme.greeting(for: project.design.language))
    project.design.layers = [Layer(content: .text(greeting))]

    let reopened = try decoder.decode(Project.self, from: JSONEncoder().encode(project))
    #expect(reopened == project)
    #expect(reopened.design.layers.first?.content == .text("あけましておめでとうございます"))
}

@Test func selectiveRetakeAndRecoveryPreserveOriginals() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try DraftStore(root: root)
    var project = Project(language: .japanese)
    let first = try await store.importMedia(Data([1, 2]), as: .jpg, project: project.id)
    let second = try await store.importMedia(Data([3, 4]), as: .jpg, project: project.id)
    try project.setShot(CapturedShot(image: first), for: project.slots[0].id)
    try project.setShot(CapturedShot(image: second), for: project.slots[1].id)
    project.design.layers.append(Layer(content: .text("明けましておめでとう")))
    try await store.save(project)
    let original = project
    let retake = try await store.importMedia(Data([5, 6]), as: .jpg, project: project.id)
    try project.setShot(CapturedShot(image: retake), for: project.slots[0].id)
    try await store.save(project)
    let loaded = try await store.load(project.id)
    #expect(loaded.slots[1] == original.slots[1])
    #expect(loaded.design == original.design)
    try await store.removeOrphanedMedia(in: project.id, openProjects: [])
    let originalFile = await store.mediaURL(first, project: project.id)
    #expect(try Data(contentsOf: originalFile) == Data([1, 2]))
    let directory = root.appendingPathComponent(project.id.uuidString.lowercased())
    try Data("bad data".utf8).write(to: directory.appendingPathComponent("Project.json"))
    #expect(try await store.load(project.id) == original)
}

@Test func duplicateOwnsIndependentMedia() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try DraftStore(root: root)
    var project = Project(language: .korean)
    let image = try await store.importMedia(Data([1, 3]), as: .png, project: project.id)
    try project.setShot(CapturedShot(image: image), for: project.slots[2].id)
    try await store.save(project)
    let copy = try await store.duplicate(project.id)
    try await store.delete(project.id)
    #expect(copy.id != project.id)
    #expect(try await store.load(copy.id).slots == project.slots)
    let copyImage = await store.mediaURL(image, project: copy.id)
    #expect(try Data(contentsOf: copyImage) == Data([1, 3]))
}

@Test func savedRoomOutputsReopenIndependentlyOfTheRoomAndDraftRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try DraftStore(root: root)
    var project = Project()
    try await store.save(project)
    let projectID = project.id
    let image = Data([0xff, 0xd8, 0xff] + Array(repeating: 0, count: 12))
    let movie = Data([0, 0, 0, 16]) + Data("ftypisom".utf8)
    let imageHash = String(repeating: "a", count: 64)
    let movieHash = String(repeating: "c", count: 64)
    async let first = store.keepRoomOutput(image, kind: .strip, sha256: imageHash, in: projectID)
    async let second = store.keepRoomOutput(image, kind: .strip, sha256: imageHash, in: projectID)
    let (strip, retry) = try await (first, second)
    #expect(strip == retry)
    let frame = try await store.keepRoomOutput(image, kind: .frame(2), sha256: imageHash, in: project.id)
    let clip = try await store.keepRoomOutput(movie, kind: .livingStrip, sha256: movieHash, in: project.id)
    await #expect(throws: ProjectError.invalidManifest) {
        try await store.keepRoomOutput(movie, kind: .frame(2), sha256: movieHash, in: project.id)
    }

    let copy = try await store.duplicate(project.id)
    #expect(try await store.roomOutputs(in: copy.id).isEmpty)
    let original = project
    project.design.theme = ThemeReference(theme: .newYear)
    try await store.save(project)
    let directory = root.appendingPathComponent(project.id.uuidString.lowercased())
    let partial = directory.appendingPathComponent("RoomDownloads/." + UUID().uuidString)
    try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: false)
    try await store.removeOrphanedMedia(in: project.id, openProjects: [])
    #expect(!FileManager.default.fileExists(atPath: partial.path))
    try Data("bad draft manifest".utf8).write(to: directory.appendingPathComponent("Project.json"))

    let offline = try DraftStore(root: root)
    #expect(try await offline.load(project.id) == original)
    let reopened = try await offline.roomOutputs(in: project.id)
    #expect(Set(reopened.map(\.id)) == Set([strip.id, frame.id, clip.id]))
    let videoFile = try await offline.roomOutputURL(clip, in: project.id)
    #expect(try Data(contentsOf: videoFile) == movie)
    let frameFile = try await offline.roomOutputURL(frame, in: project.id)
    #expect(frameFile.lastPathComponent == "Pirikura-Frame-3.jpg")
    #expect(try Data(contentsOf: frameFile) == image)
    try await offline.removeRoomOutput(frame, in: project.id)
    #expect(try await offline.roomOutputs(in: project.id).count == 2)
    #expect(!FileManager.default.fileExists(atPath: frameFile.path))
}
