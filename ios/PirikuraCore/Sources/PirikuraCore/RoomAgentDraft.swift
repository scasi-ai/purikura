import Foundation

/// Projects the host's editable room layers into the same editor used by a solo draft.
public struct RoomAgentDraft: Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public let id: String
        public let version: String?
        public let layer: Layer
        public let asset: String?
        public let canRestyleAsset: Bool

        fileprivate var image: MediaReference? {
            guard case let .image(reference) = layer.content else { return nil }
            return reference
        }

        fileprivate func payload(uploaded: [MediaReference: String]) throws -> RoomLayerPayload {
            switch layer.content {
            case let .text(value):
                return .init(kind: "text", layer: layer, text: value)
            case let .sticker(glyph):
                guard let name = RoomAgentDraft.stickers.first(where: { $0.value == glyph })?.key else {
                    throw ProjectError.invalidManifest
                }
                return .init(kind: "sticker", layer: layer, asset: name)
            case let .drawing(points):
                return .init(kind: "drawing", layer: layer, points: points.map { [$0.x, $0.y] })
            case let .image(reference):
                guard let id = uploaded[reference] ?? asset else { throw ProjectError.missingMedia }
                return .init(kind: "asset", layer: layer, asset: id)
            case .spatial:
                throw ProjectError.invalidManifest
            }
        }
    }

    public struct Change: Sendable {
        public let id: String
        public let before: Item?
        public let after: Item?
        public let sourceAsset: String?

        public var reversed: Self {
            .init(id: id, before: after, after: before, sourceAsset: nil)
        }

        fileprivate func edit(revision: String, uploaded: [MediaReference: String]) throws -> RoomEdit {
            .init(layerId: id, baseRevision: revision, layer: try after?.payload(uploaded: uploaded), sourceAsset: sourceAsset)
        }

        public func recordingUploads(_ uploaded: [MediaReference: String]) -> Self {
            guard let after, let image = after.image, let asset = uploaded[image] else { return self }
            let stored = Item(id: after.id, version: after.version, layer: after.layer, asset: asset, canRestyleAsset: true)
            return .init(id: id, before: before, after: stored, sourceAsset: sourceAsset)
        }
    }

    public struct TakeChange: Sendable {
        public let before: RoomTakeEdit
        public let after: RoomTakeEdit

        public var reversed: Self { .init(before: after, after: before) }
    }

    public let items: [Item]
    public let ownedTakes: [SharedTake]
    public let project: Project
    private let snapshot: RoomSnapshot
    private let previewFrames: [MediaReference: String]
    private static let stickers = ["star": "★", "heart": "♥", "sparkle": "✦", "flower": "✿"]

    public init(_ snapshot: RoomSnapshot, layout: Layout) {
        self.snapshot = snapshot
        let items = snapshot.layers.filter { $0.author == snapshot.memberId }.compactMap(Self.item)
        self.items = items
        ownedTakes = (snapshot.motion ?? []).filter { $0.author == snapshot.memberId }
        var project = Project()
        project.design.layout = snapshot.presentation?.layout ?? (layout == .grid ? .grid : .strip)
        if let presentation = snapshot.presentation {
            project.design.theme = ThemeReference(theme: presentation.theme, version: presentation.version)
        }
        project.design.layers = items.map(\.layer)
        var frames: [MediaReference: String] = [:]
        for preview in snapshot.admittedPreviews where project.slots.indices.contains(preview.slot) {
            let reference = MediaReference(format: .jpg)
            project.slots[preview.slot].shot = CapturedShot(image: reference)
            frames[reference] = preview.id
        }
        self.project = project
        previewFrames = frames
    }

    public func matches(_ current: RoomSnapshot?) -> Bool {
        guard let current, !current.finalized, current.roomId == snapshot.roomId,
              current.memberId == snapshot.memberId, current.revision == snapshot.revision else { return false }
        return current.previews == snapshot.previews &&
            current.layers.filter { $0.author == current.memberId } == snapshot.layers.filter { $0.author == snapshot.memberId } &&
            (current.motion ?? []).filter { $0.author == current.memberId } == ownedTakes
    }

    public func preview(_ changes: [Change]) -> Project {
        let replacements = Dictionary(uniqueKeysWithValues: changes.map { ($0.id, $0) })
        var modified = project
        modified.design.layers = items.compactMap { item in
            if let replacement = replacements[item.id] { return replacement.after?.layer }
            return item.layer
        }
        modified.design.layers += changes.filter { $0.before == nil }.compactMap { $0.after?.layer }
        return modified
    }

    public func media(for changes: [Change]) -> [MediaReference: String] {
        var result = previewFrames
        let changedIDs = Set(changes.map(\.id))
        let currentItems = items.filter { changedIDs.contains($0.id) }
        for item in currentItems + changes.flatMap({ [$0.before, $0.after].compactMap { $0 } }) {
            if let image = item.image, let asset = item.asset { result[image] = asset }
        }
        return result
    }

    public func changes(for operations: [EditorOperation], renderedAssets: Set<MediaReference> = []) throws -> [Change] {
        for operation in operations {
            switch operation {
            case .putCaption, .editCaption, .move, .scale, .rotate, .reorder:
                break
            case let .replaceAsset(id, reference):
                guard renderedAssets.contains(reference), let existing = items.first(where: { $0.layer.id == id }),
                      existing.image == nil || existing.canRestyleAsset else { throw ProjectError.invalidManifest }
            default:
                throw ProjectError.invalidManifest
            }
        }
        let edited = try EditingAgent.apply(operations, to: project)
        let originals = Dictionary(uniqueKeysWithValues: items.map { ($0.layer.id, $0) })
        return edited.design.layers.compactMap { layer in
            let original = originals[layer.id]
            guard original?.layer != layer else { return nil }
            let imageChanged = original?.layer.content != layer.content && layer.content.media.first.map(renderedAssets.contains) == true
            let id = original?.id ?? layer.id.uuidString.lowercased()
            let update = Item(id: id, version: original?.version, layer: layer,
                              asset: imageChanged ? nil : original?.asset, canRestyleAsset: original?.canRestyleAsset == true)
            return .init(id: id, before: original, after: update, sourceAsset: imageChanged ? original?.asset : nil)
        }
    }

    public func takeChange(for operations: [EditorOperation], selected: String?) throws -> TakeChange? {
        let media = operations.filter { $0.mediaSlot != nil }
        guard !media.isEmpty else { return nil }
        guard let take = ownedTakes.first(where: { $0.id == selected }),
              media.allSatisfy({ $0.mediaSlot == take.slot }) else { throw ProjectError.invalidManifest }
        let original = RoomTakeEdit(takeId: take.id, duration: take.duration, muted: take.muted == true)
        var edited = original
        for operation in media {
            switch operation {
            case let .trim(_, duration):
                let maximum = take.kind == "voice" ? 6.0 : 4.0
                guard duration.map({ (0.4...maximum).contains($0) }) ?? true else { throw ProjectError.invalidManifest }
                edited.duration = duration
            case .mute, .unmute:
                guard take.kind == "voice" else { throw ProjectError.invalidManifest }
                if case .mute = operation { edited.muted = true }
                else { edited.muted = false }
            default:
                throw ProjectError.invalidManifest
            }
        }
        return edited == original ? nil : .init(before: original, after: edited)
    }

    public func batch(for changes: [Change], take: TakeChange? = nil, uploaded: [MediaReference: String]) throws -> RoomEditBatch {
        let clips = take.map { [$0.after] } ?? []
        guard (1...8).contains(changes.count + clips.count) else { throw ProjectError.invalidManifest }
        return try RoomEditBatch(baseRevision: snapshot.revision,
                                 edits: changes.map { try $0.edit(revision: snapshot.revision, uploaded: uploaded) }, takes: clips)
    }

    private static func item(_ existing: RoomLayer) -> Item? {
        let content: LayerContent
        switch existing.kind {
        case "text":
            guard let text = existing.text else { return nil }
            content = .text(text)
        case "sticker":
            guard let name = existing.asset, let glyph = stickers[name] else { return nil }
            content = .sticker(glyph)
        case "drawing":
            guard let points = existing.points, points.allSatisfy({ $0.count == 2 }) else { return nil }
            content = .drawing(points.map { Point(x: $0[0], y: $0[1]) })
        case "asset":
            guard existing.asset != nil else { return nil }
            content = .image(MediaReference(format: .png))
        default:
            return nil
        }
        let transform = LayerTransform(position: Point(x: existing.x, y: existing.y), scale: existing.scale,
                                       rotation: existing.rotation, z: existing.z)
        let category: Layer.Category = existing.fillsCanvas == true ? .background : .sticker
        let layer = Layer(category: category, content: content, transform: transform, color: existing.color)
        return .init(id: existing.id, version: existing.version, layer: layer,
                     asset: existing.kind == "asset" ? existing.asset : nil,
                     canRestyleAsset: existing.canRestyleAsset == true)
    }
}
