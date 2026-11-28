import Foundation

public enum RoomOutputKind: Codable, Equatable, Hashable, Sendable {
    case strip
    case frame(Int)
    case livingStrip

    static let byteCount = 12...(12 * 1024 * 1024)

    public var filename: String {
        switch self {
        case .strip: "Pirikura-Strip.jpg"
        case .frame(let slot): "Pirikura-Frame-\(slot + 1).jpg"
        case .livingStrip: "Pirikura-Living-Strip.mp4"
        }
    }

    var isValid: Bool {
        if case .frame(let slot) = self { return (0..<4).contains(slot) }
        return true
    }

    func accepts(_ bytes: Data) -> Bool {
        guard Self.byteCount.contains(bytes.count), isValid else { return false }
        switch self {
        case .strip, .frame: return bytes.starts(with: [0xff, 0xd8, 0xff])
        case .livingStrip: return bytes.dropFirst(4).starts(with: "ftyp".utf8)
        }
    }
}

public struct SavedRoomOutput: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let kind: RoomOutputKind
    public let savedAt: Date
    let sha256: String

    var isValid: Bool {
        kind.isValid && sha256.utf8.count == 64 && sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
