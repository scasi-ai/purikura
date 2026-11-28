import AVFoundation
import AudioToolbox
import CryptoKit
import ImageIO
import Observation
import Photos
import PirikuraCore
import SwiftUI
import UniformTypeIdentifiers

@Observable @MainActor
final class BoothModel {
    private let store: DraftStore
    private var undoDesigns: [EditableState] = []
    private var redoDesigns: [EditableState] = []
    private var saveTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private(set) var media: [MediaReference: Data] = [:]
    private(set) var projects: [Project] = []
    private(set) var roomOutputProjects: Set<UUID> = []
    private(set) var project: Project?
    private(set) var storageBytes: Int64 = 0
    private(set) var countdown: Int?
    private(set) var activeShot: Int?
    /// Blink or soft-focus warnings per frame index, from the on-device check after each shot.
    private(set) var frameWarnings: [Int: ShotQuality.Warning] = [:]
    /// Face sticker set chosen in the camera; applied to each new shot.
    var faceSet: FaceStickerSet?
    private(set) var capturing = false
    private(set) var savingToPhotos = false
    var message: LocalizedStringKey?
    var selectedSlot = 0
    var quiet = true
    var prompts = true
    var together = false
    /// Set when the editor should open straight into the editing agent (Ask Pirikura on any photo).
    var openAgentOnEdit = false
    /// Countdown length in seconds before each shot (3, 5 or 10).
    var countdownSeconds = UserDefaults.standard.object(forKey: "countdownSeconds") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(countdownSeconds, forKey: "countdownSeconds") }
    }

    private struct EditableState {
        let design: StripDesign
        let mediaPlan: MediaPlan?
        let capturedSlots: [ShotSlot]

        init(_ project: Project) {
            design = project.design
            mediaPlan = project.mediaPlan
            capturedSlots = project.slots
        }

        func restore(into project: inout Project) {
            project.design = design
            project.restoreMediaPlan(mediaPlan, from: capturedSlots)
        }
    }

    init(store: DraftStore) { self.store = store }

    func refresh() async {
        var drafts = (try? await store.list()) ?? []
        var withRoomOutputs: Set<UUID> = []
        for draft in drafts where (try? await store.roomOutputs(in: draft.id).isEmpty) == false {
            withRoomOutputs.insert(draft.id)
        }
        // Opening the camera and leaving without a shot used to leave an empty "0 shots" draft in the album.
        // Remove drafts that hold nothing at all, except the one that is open right now.
        let blank = drafts.filter { $0.isBlank && $0.id != project?.id && !withRoomOutputs.contains($0.id) }
        for draft in blank { try? await store.delete(draft.id) }
        if !blank.isEmpty { drafts = (try? await store.list()) ?? [] }
        projects = drafts
        roomOutputProjects = withRoomOutputs
        storageBytes = (try? await store.allocatedBytes()) ?? 0
    }

    func roomOutputs(in project: UUID) async throws -> [SavedRoomOutput] {
        try await store.roomOutputs(in: project)
    }

    func keepRoomOutput(_ bytes: Data, kind: RoomOutputKind, in project: UUID) async throws -> SavedRoomOutput {
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let output = try await store.keepRoomOutput(bytes, kind: kind, sha256: digest, in: project)
        roomOutputProjects.insert(project)
        return output
    }

    func roomOutputURL(_ output: SavedRoomOutput, in project: UUID) async throws -> URL {
        try await store.roomOutputURL(output, in: project)
    }

    func removeRoomOutput(_ output: SavedRoomOutput, in project: UUID) async throws {
        try await store.removeRoomOutput(output, in: project)
        if try await store.roomOutputs(in: project).isEmpty { roomOutputProjects.remove(project) }
    }

    func saveRoomOutputToPhotos(_ output: SavedRoomOutput, in project: UUID) async throws {
        let file = try await roomOutputURL(output, in: project)
        if output.kind == .livingStrip {
            await saveMovie(file)
        } else {
            await savePhoto(try Data(contentsOf: file))
        }
    }

    func create(together: Bool, capsuleSource: UUID? = nil, poseCues: [String] = []) async -> Bool {
        let language = StudioLanguage(preferredLanguage: Locale.preferredLanguages.first ?? "en")
        var new = Project(language: language)
        new.madeTogether = together
        new.capsuleSource = capsuleSource
        if capsuleSource != nil {
            let captions = Dictionary(uniqueKeysWithValues: zip(new.slots.map(\.id), poseCues))
            new.mediaPlan = MediaPlan(captions: captions)
        }
        do {
            await saveTask?.value
            try await store.save(new)
            self.together = together
            load(new, media: [:])
            return true
        } catch {
            message = "error.draft"
            return false
        }
    }

    /// A downsampled cover of a draft's first captured frame, for the album and home screen.
    func cover(of project: Project, side: CGFloat = 360) async -> UIImage? {
        guard let shot = project.slots.lazy.compactMap(\.shot).first else { return nil }
        let url = await store.mediaURL(shot.image, project: project.id)
        let mirrored = shot.mirrored
        return await Task.detached(priority: .utility) { () -> UIImage? in
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            return UIImage(cgImage: image, scale: 1, orientation: mirrored ? .upMirrored : .up)
        }.value
    }

    func open(_ id: UUID) async -> Bool {
        do {
            let restored = try await store.load(id)
            var assets: [MediaReference: Data] = [:]
            for reference in restored.media where [.jpg, .png, .heic].contains(reference.format) {
                let url = await store.mediaURL(reference, project: id)
                assets[reference] = try Data(contentsOf: url)
            }
            load(restored, media: assets)
            return true
        } catch {
            message = "error.draft"
            return false
        }
    }

    func duplicate(_ id: UUID) async -> Bool {
        do {
            let duplicated = try await store.duplicate(id)
            await refresh()
            return await open(duplicated.id)
        } catch {
            message = "error.draft"
            return false
        }
    }

    func delete(_ id: UUID) async {
        do {
            try await store.delete(id)
            await refresh()
        } catch { message = "error.draft" }
    }

    func cleanClosedDrafts() async {
        do {
            let open = project.map { Set([$0.id]) } ?? []
            for draft in projects where !open.contains(draft.id) {
                try await store.removeOrphanedMedia(in: draft.id, openProjects: open)
            }
            await refresh()
        } catch { message = "error.draft" }
    }

    func capture(
        using camera: CameraController, sequence: Bool, mirror: Bool, haptic: Bool, delay: Bool = true
    ) {
        guard countdownTask == nil, !capturing, let project else { return }
        let targets = sequence ? Array(project.slots.indices) : [selectedSlot]
        capturing = true
        countdownTask = Task {
            defer { capturing = false; countdown = nil; activeShot = nil; countdownTask = nil }
            do {
                for index in targets {
                    activeShot = index
                    selectedSlot = index
                    if delay {
                        for pulse in (1...max(1, countdownSeconds)).reversed() {
                            countdown = pulse
                            if !quiet { AudioServicesPlaySystemSound(1104) }
                            if haptic { UISelectionFeedbackGenerator().selectionChanged() }
                            try await Task.sleep(for: .seconds(1))
                        }
                    }
                    countdown = nil
                    try Task.checkCancellation()
                    let original = try await camera.capture()
                    if haptic { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
                    try await persistShot(original, at: index, mirror: mirror)
                    let shotIndex = index
                    Task.detached(priority: .utility) {
                        let warning = ShotQuality.check(original)
                        await MainActor.run { self.frameWarnings[shotIndex] = warning }
                    }
                    if let faceSet { addFaceStickers(faceSet, slots: [index]) }
                }
            } catch is CancellationError {
            } catch {
                message = "error.capture"
            }
        }
    }

    func stopCapture() { countdownTask?.cancel() }

    /// Where a new sticker or object goes: the middle of the selected photo, so it lands where people are looking.
    func placement() -> PirikuraCore.Point {
        guard let slots = project?.design.layout.slots, slots.indices.contains(selectedSlot) else { return .center }
        let slot = slots[selectedSlot]
        return PirikuraCore.Point(x: slot.x + slot.width / 2, y: slot.y + slot.height / 2)
    }

    /// Places a face sticker set on every face in the given frames (all frames with photos by default).
    func addFaceStickers(_ set: FaceStickerSet, slots: [Int]? = nil) {
        guard let draft = project else { return }
        var added: [Layer] = []
        for index in slots ?? Array(draft.slots.indices) where draft.slots.indices.contains(index) {
            guard let frame = StripRenderer.frame(draft.slots[index], in: draft, media: media)?.cgImage else { continue }
            added += FaceStickers.layers(set, slotIndex: index, in: draft, frame: frame)
        }
        if added.isEmpty { message = "editor.noFace"; return }
        edit { $0.layers += added }
    }

    func importPhoto(_ data: Data) async {
        do { try await persistShot(data, at: selectedSlot, mirror: false) }
        catch { message = "error.import" }
    }

    /// Imports up to four photos: the first goes into the selected frame, the rest into the next empty frames.
    func importPhotos(_ photos: [Data]) async {
        guard let draft = project else { return }
        var targets = [selectedSlot]
        targets += draft.slots.indices.filter { $0 != selectedSlot && draft.slots[$0].shot == nil }
        for (data, index) in zip(photos.prefix(4), targets) {
            do { try await persistShot(data, at: index, mirror: false) }
            catch { message = "error.import"; return }
        }
        if let next = project?.slots.indices.first(where: { project?.slots[$0].shot == nil }) { selectedSlot = next }
    }

    var capturedCount: Int { project?.slots.compactMap(\.shot).count ?? 0 }

    func insert(_ data: Data, category: Layer.Category, sound: ElementSound? = nil, effect: StickerEffect = .none, z: Int? = nil) async {
        guard let id = project?.id else { return }
        do {
            let reference = try await store.importMedia(data, as: .png, project: id)
            let attached: StickerSound?
            if let sound {
                let audio = try await store.importMedia(sound.data, as: .m4a, project: id)
                attached = StickerSound(reference: audio, caption: sound.caption)
            } else { attached = nil }
            guard var draft = project, draft.id == id else { return }
            let previous = EditableState(draft)
            var layer = Layer(category: category, content: .image(reference),
                              transform: LayerTransform(position: category == .background || z != nil ? .center : placement(),
                                                        z: z ?? (category == .background ? -1 : 0)))
            layer.stickerEffect = effect
            media[reference] = data
            draft.design.layers.append(layer)
            if let attached {
                var plan = draft.mediaPlan ?? MediaPlan()
                plan.stickerSounds[layer.id] = attached
                draft.mediaPlan = plan
            }
            record(previous)
            publish(draft)
        } catch { message = "error.import" }
    }

    func insertSpatial(
        preset: SpatialPresets, flattened: Data, geometry: Data?, category: Layer.Category, replacing: UUID? = nil
    ) async {
        guard let id = project?.id else { return }
        do {
            let image = try await store.importMedia(flattened, as: .png, project: id)
            var edited = preset
            edited.flattened = image
            if let geometry { edited.model = try await store.importMedia(geometry, as: .usdz, project: id) }
            guard project?.id == id else { return }
            media[image] = flattened
            let spot = category == .background ? PirikuraCore.Point.center : placement()
            edit {
                if let replacing, let index = $0.layers.firstIndex(where: { $0.id == replacing && !$0.locked }) {
                    $0.layers[index].content = .spatial(edited)
                } else if replacing == nil {
                    $0.layers.append(Layer(category: category, content: .spatial(edited),
                                           transform: LayerTransform(position: spot, z: category == .background ? -1 : 0)))
                }
            }
        } catch { message = "error.import" }
    }

    func reorderFrame(_ index: Int, by shift: Int) {
        guard var draft = project, draft.slots.indices.contains(index), draft.slots.indices.contains(index + shift) else { return }
        draft.slots.swapAt(index, index + shift)
        selectedSlot = index + shift
        publish(draft)
    }

    func fileURL(_ media: MediaReference, project: UUID) async -> URL {
        await store.mediaURL(media, project: project)
    }

    func mediaScene(for slot: ShotSlot, in draft: Project) async -> MediaComposer.Segment? {
        guard let playback = draft.playback(for: slot.id), let image = StripRenderer.frame(slot, in: draft, media: media) else { return nil }
        let video = if let motion = playback.motion { await fileURL(motion, project: draft.id) } else { nil as URL? }
        let recording = if let sound = playback.recording { await fileURL(sound, project: draft.id) } else { nil as URL? }
        return .init(image: image, video: video, sound: recording, carrySourceAudio: playback.includesSound,
                     caption: draft.mediaPlan?.captions[slot.id], durationLimit: playback.durationLimit)
    }

    func attach(_ bytes: Data, format: MediaReference.Format, to slot: UUID, sound: Bool) async {
        guard let id = project?.id, bytes.count <= 32 * 1024 * 1024 else { message = "error.import"; return }
        do {
            let reference = try await store.importMedia(bytes, as: format, project: id)
            guard var draft = project, draft.id == id,
                  let index = draft.slots.firstIndex(where: { $0.id == slot }),
                  var take = draft.slots[index].shot else { return }
            if sound { take.sound = reference } else { take.motion = reference }
            try draft.setShot(take, for: slot)
            publish(draft)
        } catch { message = "error.import" }
    }

    func setCaption(_ value: String, slot: UUID) {
        guard var draft = project else { return }
        var plan = draft.mediaPlan ?? MediaPlan()
        plan.captions[slot] = value
        draft.mediaPlan = plan
        publish(draft)
    }

    func allowSound(_ allowed: Bool, slot: UUID) {
        guard var draft = project else { return }
        var plan = draft.mediaPlan ?? MediaPlan()
        if allowed { plan.audibleSlots.insert(slot) } else { plan.audibleSlots.remove(slot) }
        draft.mediaPlan = plan
        publish(draft)
    }

    func setSeasonalMotion(_ enabled: Bool) {
        guard var draft = project else { return }
        var plan = draft.mediaPlan ?? MediaPlan()
        plan.seasonalMotion = enabled
        draft.mediaPlan = plan
        publish(draft)
    }

    func attachStickerSound(_ bytes: Data, layer: UUID, caption: String) async {
        guard let project, project.design.layers.contains(where: { $0.id == layer }),
              bytes.count <= 2 * 1024 * 1024 else { return }
        do {
            let audio = try await store.importMedia(bytes, as: .m4a, project: project.id)
            guard var draft = self.project, draft.id == project.id,
                  draft.design.layers.contains(where: { $0.id == layer }) else { return }
            let previous = EditableState(draft)
            var plan = draft.mediaPlan ?? MediaPlan()
            plan.stickerSounds[layer] = StickerSound(reference: audio, caption: String(caption.prefix(200)))
            draft.mediaPlan = plan
            record(previous)
            publish(draft)
        } catch { message = "error.import" }
    }

    func editStickerSound(_ layer: UUID, _ update: (inout StickerSound) -> Void) {
        guard var draft = project, var plan = draft.mediaPlan, var sound = plan.stickerSounds[layer] else { return }
        let previous = EditableState(draft)
        update(&sound)
        guard sound != plan.stickerSounds[layer] else { return }
        plan.stickerSounds[layer] = sound
        draft.mediaPlan = plan
        record(previous)
        publish(draft)
    }

    func removeStickerSound(_ layer: UUID) {
        guard var draft = project, var plan = draft.mediaPlan, plan.stickerSounds.removeValue(forKey: layer) != nil else { return }
        let previous = EditableState(draft)
        draft.mediaPlan = plan
        record(previous)
        publish(draft)
    }

    func saveMovie(_ url: URL) async {
        guard !savingToPhotos else { return }
        savingToPhotos = true
        defer { savingToPhotos = false }
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else { message = "error.photosPermission"; return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
            message = "status.photosSaved"
        } catch { message = "error.photosSave" }
    }

    func edit(_ update: (inout StripDesign) -> Void) {
        guard var draft = project else { return }
        let previous = EditableState(draft)
        update(&draft.design)
        guard previous.design != draft.design else { return }
        if var plan = draft.mediaPlan {
            let layers = Set(draft.design.layers.map(\.id))
            plan.stickerSounds = plan.stickerSounds.filter { layers.contains($0.key) }
            draft.mediaPlan = plan
        }
        record(previous)
        publish(draft)
    }

    func applyAgent(_ proposal: [EditorOperation], expected: Project, newAssets: [MediaReference: Data]) async throws {
        guard let draft = project, draft == expected else { throw ProjectError.invalidManifest }
        if proposal == [.undo] { undo(); return }
        if proposal == [.redo] { redo(); return }
        let updated = try EditingAgent.apply(proposal, to: draft)
        for (reference, bytes) in newAssets {
            try await store.storeMedia(bytes, reference: reference, project: draft.id)
        }
        guard project == expected else { throw ProjectError.invalidManifest }
        for (reference, bytes) in newAssets { media[reference] = bytes }
        record(EditableState(draft))
        publish(updated)
    }

    private func record(_ previous: EditableState) {
        undoDesigns.append(previous)
        if undoDesigns.count > 60 { undoDesigns.removeFirst() }
        redoDesigns = []
    }

    var canUndo: Bool { !undoDesigns.isEmpty }
    var canRedo: Bool { !redoDesigns.isEmpty }

    func undo() {
        guard var draft = project, let previous = undoDesigns.popLast() else { return }
        redoDesigns.append(EditableState(draft))
        previous.restore(into: &draft)
        publish(draft)
    }

    func redo() {
        guard var draft = project, let next = redoDesigns.popLast() else { return }
        undoDesigns.append(EditableState(draft))
        next.restore(into: &draft)
        publish(draft)
    }

    func savePhoto(_ bytes: Data) async {
        guard !savingToPhotos else { return }
        savingToPhotos = true
        defer { savingToPhotos = false }
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            message = "error.photosPermission"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: bytes, options: nil)
            }
            message = "status.photosSaved"
        } catch { message = "error.photosSave" }
    }

    private func persistShot(_ data: Data, at index: Int, mirror: Bool) async throws {
        guard let id = project?.id,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = details[kCGImagePropertyPixelWidth] as? Int,
              let height = details[kCGImagePropertyPixelHeight] as? Int,
              data.count <= 64 * 1024 * 1024, width <= 12_000, height <= 12_000 else { throw CameraFailure.invalidPhoto }
        let format: MediaReference.Format = switch type {
        case UTType.jpeg.identifier: .jpg
        case UTType.png.identifier: .png
        case UTType.heic.identifier, UTType.heif.identifier: .heic
        default: throw CameraFailure.invalidPhoto
        }
        let orientation = (details[kCGImagePropertyOrientation] as? Int).flatMap(ImageOrientation.init(rawValue:)) ?? .up
        let image = try await store.importMedia(data, as: format, project: id)
        guard var draft = project, draft.id == id, draft.slots.indices.contains(index) else { return }
        try draft.setShot(CapturedShot(image: image, orientation: orientation, mirrored: mirror), for: draft.slots[index].id)
        draft.modifiedAt = .now
        await saveTask?.value
        try await store.save(draft)
        media[image] = data
        project = draft
    }

    private func load(_ draft: Project, media: [MediaReference: Data]) {
        project = draft
        together = draft.madeTogether == true
        self.media = media
        selectedSlot = 0
        undoDesigns = []
        redoDesigns = []
    }

    private func publish(_ draft: Project) {
        var updated = draft
        updated.modifiedAt = .now
        project = updated
        let preceding = saveTask
        saveTask = Task {
            await preceding?.value
            do { try await store.save(updated) }
            catch { message = "error.draft" }
        }
    }
}

extension Project {
    /// True for a draft with no shots, no layers and nothing tying it to a room or time capsule.
    var isBlank: Bool {
        slots.allSatisfy { $0.shot == nil } && design.layers.isEmpty && madeTogether != true
            && capsuleSource == nil && mediaPlan == nil
    }
}
