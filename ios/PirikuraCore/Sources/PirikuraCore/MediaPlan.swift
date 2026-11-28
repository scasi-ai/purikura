import Foundation

public enum MediaExperience: String, Codable, Sendable, CaseIterable, Identifiable {
    case livingStrip, echo, remix, freeze, capsule, drawnWorld, passProp, soundSticker, pairedPrint
    public var id: String { rawValue }
}

public struct FramePlayback: Equatable, Sendable {
    public let motion: MediaReference?
    public let recording: MediaReference?
    public let includesSound: Bool
    public let durationLimit: Double?
}

public struct MediaPlan: Codable, Sendable, Equatable {
    public var captions: [UUID: String]
    public var audibleSlots: Set<UUID>
    public var stickerSounds: [UUID: StickerSound]
    public var clipDurations: [UUID: Double]?
    public var seasonalMotion: Bool?

    public init(captions: [UUID: String] = [:], audibleSlots: Set<UUID> = [], stickerSounds: [UUID: StickerSound] = [:]) {
        self.captions = captions
        self.audibleSlots = audibleSlots
        self.stickerSounds = stickerSounds
    }

    public var auxiliaryMedia: [MediaReference] { stickerSounds.values.map(\.reference) }

    public func filmSounds(for layers: [Layer]) -> [StickerSound] {
        layers.compactMap { stickerSounds[$0.id] }.filter { $0.includedInFilm && !$0.isMuted && $0.offset.isFinite && $0.offset >= 0 }
    }
}

public struct StickerSound: Codable, Sendable, Equatable {
    public var reference: MediaReference
    public var caption: String
    public var offset: Double
    public var includedInFilm: Bool
    public var muted: Bool?

    public var isMuted: Bool { muted ?? false }

    public init(reference: MediaReference, caption: String = "", offset: Double = 0, includedInFilm: Bool = false) {
        self.reference = reference
        self.caption = caption
        self.offset = offset
        self.includedInFilm = includedInFilm
    }
}
