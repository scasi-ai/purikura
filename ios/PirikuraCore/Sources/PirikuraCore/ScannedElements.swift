import Foundation

public struct ScannedElement: Identifiable, Codable, Sendable {
    public let id: UUID
    public let dates: Date
    public let styles: [ObjectStyle]
    public fileprivate(set) var sound: Sound?

    public struct Sound: Codable, Sendable {
        public let reference: MediaReference
        public let caption: String
    }
}

public struct ElementSound: Sendable {
    public let data: Data
    public let caption: String

    public init(data: Data, caption: String) {
        self.data = data
        self.caption = caption
    }
}

public actor ScannedElements {
    private let root: URL
    private let files = FileManager.default
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(root: URL) { self.root = root }

    public func list() throws -> [ScannedElement] {
        guard files.fileExists(atPath: root.path) else { return [] }
        return try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
            .compactMap { try? load($0) }
            .sorted { $0.dates > $1.dates }
    }

    public func save(original: Data, mask: Data, variants: [ObjectStyle: Data], sound: ElementSound? = nil) throws -> ScannedElement {
        guard !original.isEmpty, !mask.isEmpty, !variants.isEmpty, variants.values.allSatisfy({ !$0.isEmpty }) else {
            throw ProjectError.emptyMedia
        }
        var entry = ScannedElement(id: UUID(), dates: .now, styles: variants.keys.sorted { $0.rawValue < $1.rawValue }, sound: nil)
        let folder = folder(entry.id)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try original.write(to: folder.appendingPathComponent("Original"), options: .atomic)
            try mask.write(to: folder.appendingPathComponent("Mask.png"), options: .atomic)
            for (style, data) in variants {
                try data.write(to: artworkURL(entry.id, style: style), options: .atomic)
            }
            if let sound { entry.sound = try writeSound(sound, id: entry.id) }
            try encoder.encode(entry).write(to: manifest(entry.id), options: .atomic)
            return entry
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    public func artwork(_ id: UUID, style: ObjectStyle) throws -> Data {
        guard try load(id).styles.contains(style) else { throw ProjectError.missingMedia }
        return try Data(contentsOf: artworkURL(id, style: style))
    }

    public func sound(_ id: UUID) throws -> ElementSound? {
        guard let sound = try load(id).sound else { return nil }
        let data = try Data(contentsOf: folder(id).appendingPathComponent(sound.reference.filename))
        return ElementSound(data: data, caption: sound.caption)
    }

    public func selection(_ id: UUID, style: ObjectStyle, includeSound: Bool) throws -> (artwork: Data, sound: ElementSound?) {
        let image = try artwork(id, style: style)
        guard includeSound else { return (image, nil) }
        guard let recording = try sound(id) else { throw ProjectError.missingMedia }
        return (image, recording)
    }

    public func replaceSound(_ sound: ElementSound, of id: UUID) throws {
        var entry = try load(id)
        let replacement = try writeSound(sound, id: id)
        entry.sound = replacement
        do {
            try encoder.encode(entry).write(to: manifest(id), options: .atomic)
        } catch {
            try? files.removeItem(at: folder(id).appendingPathComponent(replacement.reference.filename))
            throw error
        }
    }

    /// Deletes a saved object and every style and sound of it. Strips that already use it keep their own copy.
    public func delete(_ id: UUID) throws {
        _ = try load(id)
        try files.removeItem(at: folder(id))
    }

    public func removeSound(from id: UUID) throws {
        var entry = try load(id)
        guard entry.sound != nil else { return }
        entry.sound = nil
        try encoder.encode(entry).write(to: manifest(id), options: .atomic)
    }

    private func load(_ id: UUID) throws -> ScannedElement {
        let entry = try decoder.decode(ScannedElement.self, from: Data(contentsOf: manifest(id)))
        guard entry.id == id, entry.sound.map({ $0.reference.format == .m4a }) ?? true else {
            throw ProjectError.invalidManifest
        }
        return entry
    }

    private func writeSound(_ sound: ElementSound, id: UUID) throws -> ScannedElement.Sound {
        guard !sound.data.isEmpty, sound.data.count <= 2 * 1024 * 1024 else { throw ProjectError.invalidManifest }
        let reference = MediaReference(format: .m4a)
        try sound.data.write(to: folder(id).appendingPathComponent(reference.filename), options: .atomic)
        return .init(reference: reference, caption: String(sound.caption.prefix(200)))
    }

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func manifest(_ id: UUID) -> URL { folder(id).appendingPathComponent("Object.json") }
    private func artworkURL(_ id: UUID, style: ObjectStyle) -> URL { folder(id).appendingPathComponent(style.rawValue + ".png") }
}
