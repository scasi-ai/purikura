import Foundation

@MainActor
public struct RoomOutbox {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func pending() throws -> [RoomEdit] {
        do {
            return try JSONDecoder().decode([RoomEdit].self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    public func enqueue(_ edit: RoomEdit) throws -> [RoomEdit] {
        var edits = try pending()
        guard !edits.contains(where: { $0.operationId == edit.operationId }) else { return edits }
        edits.append(edit)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(edits).write(to: file, options: .atomic)
        return edits
    }

    public func acknowledge(_ operationId: String) throws -> [RoomEdit] {
        var edits = try pending()
        guard let position = edits.firstIndex(where: { $0.operationId == operationId }) else { return edits }
        edits.remove(at: position)
        if edits.isEmpty {
            try clear()
        } else {
            try JSONEncoder().encode(edits).write(to: file, options: .atomic)
        }
        return edits
    }

    public func clear() throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {}
    }
}
