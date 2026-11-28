import Foundation

public actor DraftStore {
    private let root: URL
    private let filesystem: FileManager
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()

    public init(root: URL, filesystem: FileManager = .default) throws {
        self.root = root
        self.filesystem = filesystem
        encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try filesystem.createDirectory(at: root, withIntermediateDirectories: true)
    }

    public func mediaURL(_ reference: MediaReference, project: UUID) -> URL {
        folder(project).appendingPathComponent("Media", isDirectory: true).appendingPathComponent(reference.filename)
    }

    public func importMedia(_ data: Data, as format: MediaReference.Format, project: UUID) throws -> MediaReference {
        let reference = MediaReference(format: format)
        try storeMedia(data, reference: reference, project: project)
        return reference
    }

    public func storeMedia(_ data: Data, reference: MediaReference, project: UUID) throws {
        guard !data.isEmpty else { throw ProjectError.emptyMedia }
        let destination = mediaURL(reference, project: project)
        try filesystem.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !filesystem.fileExists(atPath: destination.path) else { throw ProjectError.invalidManifest }
        try data.write(to: destination, options: .atomic)
    }

    public func save(_ project: Project) throws {
        try project.validate()
        try verifyMedia(project)
        let current = manifest(project.id)
        let previous = recovery(project.id)
        try filesystem.createDirectory(at: folder(project.id), withIntermediateDirectories: true)
        if filesystem.fileExists(atPath: current.path) {
            do {
                let good = try decode(current, id: project.id)
                try encoder.encode(good).write(to: previous, options: .atomic)
            } catch ProjectError.unsupportedManifest(let version) {
                throw ProjectError.unsupportedManifest(version)
            } catch ProjectError.invalidManifest, ProjectError.missingMedia, is DecodingError {
                // Keep the last recoverable manifest when the current file fails validation.
            }
        }
        try encoder.encode(project).write(to: current, options: .atomic)
    }

    public func load(_ id: UUID) throws -> Project {
        do {
            return try decode(manifest(id), id: id)
        } catch ProjectError.unsupportedManifest(let version) {
            throw ProjectError.unsupportedManifest(version)
        } catch {
            return try decode(recovery(id), id: id)
        }
    }

    public func list() throws -> [Project] {
        try filesystem.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
            .compactMap { try? load($0) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    public func roomOutputs(in project: UUID) throws -> [SavedRoomOutput] {
        let directory = roomOutputFolder(project)
        guard filesystem.fileExists(atPath: directory.path) else { return [] }
        return try filesystem.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { destination -> SavedRoomOutput? in
                guard let id = UUID(uuidString: destination.lastPathComponent) else { return nil }
                return try? readRoomOutput(id, in: project)
            }
            .sorted { $0.savedAt > $1.savedAt }
    }

    public func keepRoomOutput(_ bytes: Data, kind: RoomOutputKind, sha256: String, in project: UUID) throws -> SavedRoomOutput {
        let info = SavedRoomOutput(id: UUID(), kind: kind, savedAt: .now, sha256: sha256)
        guard info.isValid, kind.accepts(bytes) else { throw ProjectError.invalidManifest }
        _ = try load(project)
        for prior in try roomOutputs(in: project) where prior.kind == kind && prior.sha256 == sha256 {
            let file = roomOutputFolder(project, output: prior.id).appendingPathComponent(kind.filename)
            if (try? Data(contentsOf: file)) == bytes { return prior }
        }
        let partial = roomOutputFolder(project).appendingPathComponent("." + info.id.uuidString.lowercased(), isDirectory: true)
        try filesystem.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            try bytes.write(to: partial.appendingPathComponent(kind.filename), options: .atomic)
            try encoder.encode(info).write(to: partial.appendingPathComponent("Output.json"), options: .atomic)
            try filesystem.moveItem(at: partial, to: roomOutputFolder(project, output: info.id))
            return info
        } catch {
            try? filesystem.removeItem(at: partial)
            throw error
        }
    }

    public func roomOutputURL(_ output: SavedRoomOutput, in project: UUID) throws -> URL {
        guard try readRoomOutput(output.id, in: project) == output else { throw ProjectError.invalidManifest }
        return roomOutputFolder(project, output: output.id).appendingPathComponent(output.kind.filename)
    }

    public func removeRoomOutput(_ output: SavedRoomOutput, in project: UUID) throws {
        _ = try roomOutputURL(output, in: project)
        try filesystem.removeItem(at: roomOutputFolder(project, output: output.id))
    }

    public func duplicate(_ id: UUID) throws -> Project {
        let original = try load(id)
        let copy = original.duplicate()
        do {
            for reference in original.media {
                let target = mediaURL(reference, project: copy.id)
                try filesystem.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try filesystem.copyItem(at: mediaURL(reference, project: id), to: target)
            }
            try save(copy)
            return copy
        } catch {
            try? filesystem.removeItem(at: folder(copy.id))
            throw error
        }
    }

    public func delete(_ id: UUID) throws {
        try filesystem.removeItem(at: folder(id))
    }

    public func allocatedBytes() throws -> Int64 {
        guard let entries = filesystem.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        return try entries.reduce(Int64(0)) { count, value in
            guard let url = value as? URL else { return count }
            let properties = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            return count + (properties.isRegularFile == true ? Int64(properties.fileSize ?? 0) : 0)
        }
    }

    public func removeOrphanedMedia(in id: UUID, openProjects: Set<UUID>) throws {
        guard !openProjects.contains(id) else { return }
        let current = try decode(manifest(id), id: id)
        var retained = current.media
        if filesystem.fileExists(atPath: recovery(id).path) {
            retained.formUnion(try decode(recovery(id), id: id).media)
        }
        let filenames = Set(retained.map(\.filename))
        let mediaFolder = folder(id).appendingPathComponent("Media", isDirectory: true)
        if filesystem.fileExists(atPath: mediaFolder.path) {
            for item in try filesystem.contentsOfDirectory(at: mediaFolder, includingPropertiesForKeys: [.isRegularFileKey]) {
                let properties = try item.resourceValues(forKeys: [.isRegularFileKey])
                if properties.isRegularFile == true && !filenames.contains(item.lastPathComponent) {
                    try filesystem.removeItem(at: item)
                }
            }
        }
        let downloads = roomOutputFolder(id)
        if filesystem.fileExists(atPath: downloads.path) {
            for partial in try filesystem.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil)
                where partial.lastPathComponent.hasPrefix(".") && UUID(uuidString: String(partial.lastPathComponent.dropFirst())) != nil {
                try filesystem.removeItem(at: partial)
            }
        }
    }

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true) }
    private func roomOutputFolder(_ id: UUID, output: UUID? = nil) -> URL {
        let directory = folder(id).appendingPathComponent("RoomDownloads", isDirectory: true)
        guard let output else { return directory }
        return directory.appendingPathComponent(output.uuidString.lowercased(), isDirectory: true)
    }

    private func readRoomOutput(_ id: UUID, in project: UUID) throws -> SavedRoomOutput {
        let directory = roomOutputFolder(project, output: id)
        let info = try decoder.decode(SavedRoomOutput.self, from: Data(contentsOf: directory.appendingPathComponent("Output.json")))
        guard info.id == id, info.isValid else { throw ProjectError.invalidManifest }
        let file = directory.appendingPathComponent(info.kind.filename)
        let props = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard props.isRegularFile == true, let length = props.fileSize, RoomOutputKind.byteCount.contains(length) else {
            throw ProjectError.missingMedia
        }
        return info
    }

    private func manifest(_ id: UUID) -> URL { folder(id).appendingPathComponent("Project.json") }
    private func recovery(_ id: UUID) -> URL { folder(id).appendingPathComponent("Previous.json") }

    private func decode(_ url: URL, id: UUID) throws -> Project {
        let bytes = try Data(contentsOf: url)
        let version = try decoder.decode(ManifestVersion.self, from: bytes).schemaVersion
        guard version == Project.currentVersion else { throw ProjectError.unsupportedManifest(version) }
        let project = try decoder.decode(Project.self, from: bytes)
        guard project.id == id else { throw ProjectError.invalidManifest }
        try project.validate()
        try verifyMedia(project)
        return project
    }

    private func verifyMedia(_ project: Project) throws {
        for reference in project.media {
            let url = mediaURL(reference, project: project.id)
            let props = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard props?.isRegularFile == true, let bytes = props?.fileSize, bytes > 0 else {
                throw ProjectError.missingMedia
            }
        }
    }

    private struct ManifestVersion: Decodable { var schemaVersion: Int }
}
