import Foundation

public struct Project: Codable, Identifiable, Sendable, Equatable {
    public static let currentVersion = 1

    public let id: UUID
    public var schemaVersion: Int
    public let createdAt: Date
    public var modifiedAt: Date
    public var slots: [ShotSlot]
    public var design: StripDesign
    public var mediaPlan: MediaPlan?
    public var madeTogether: Bool?
    public var capsuleSource: UUID?

    public init(language: StudioLanguage = .english, date: Date = .now) {
        id = UUID()
        schemaVersion = Self.currentVersion
        createdAt = date
        modifiedAt = date
        slots = (0..<4).map { _ in ShotSlot() }
        design = StripDesign(language: language)
    }

    public func duplicate(date: Date = .now) -> Project {
        var copy = Project(language: design.language, date: date)
        copy.slots = slots
        copy.design = design
        copy.mediaPlan = mediaPlan
        copy.madeTogether = madeTogether
        copy.capsuleSource = capsuleSource
        return copy
    }

    public mutating func setShot(_ shot: CapturedShot, for slotID: UUID) throws {
        guard let index = slots.firstIndex(where: { $0.id == slotID }) else { throw ProjectError.unknownSlot }
        let prior = slots[index].shot
        if prior?.motion != shot.motion || prior?.sound != shot.sound {
            mediaPlan?.audibleSlots.remove(slotID)
        }
        if (prior?.motion ?? prior?.sound) != (shot.motion ?? shot.sound) {
            mediaPlan?.clipDurations?.removeValue(forKey: slotID)
        }
        slots[index].shot = shot
    }

    public func playback(for slotID: UUID) -> FramePlayback? {
        guard let shot = slots.first(where: { $0.id == slotID })?.shot else { return nil }
        let includesSound = mediaPlan?.audibleSlots.contains(slotID) == true
        let limit = mediaPlan?.clipDurations?[slotID].flatMap { (0.4...4).contains($0) ? $0 : nil }
        return FramePlayback(motion: shot.motion, recording: includesSound ? shot.sound : nil,
                             includesSound: includesSound, durationLimit: limit)
    }

    public mutating func restoreMediaPlan(_ saved: MediaPlan?, from capturedSlots: [ShotSlot]) {
        let current = mediaPlan ?? MediaPlan()
        var restored = saved ?? MediaPlan()
        for slot in slots {
            let previous = capturedSlots.first { $0.id == slot.id }?.shot
            if previous?.motion != slot.shot?.motion || previous?.sound != slot.shot?.sound {
                restored.audibleSlots.remove(slot.id)
                if current.audibleSlots.contains(slot.id) { restored.audibleSlots.insert(slot.id) }
            }
            if (previous?.motion ?? previous?.sound) != (slot.shot?.motion ?? slot.shot?.sound) {
                var limits = restored.clipDurations ?? [:]
                limits[slot.id] = current.clipDurations?[slot.id]
                restored.clipDurations = limits.isEmpty ? nil : limits
            }
        }
        mediaPlan = saved == nil && restored == MediaPlan() ? nil : restored
    }

    public var media: Set<MediaReference> {
        let shots = slots.compactMap(\.shot).flatMap(\.media)
        return Set(shots + design.layers.flatMap(\.content.media) + (mediaPlan?.auxiliaryMedia ?? []))
    }

    public func recipe(for slotID: UUID) -> FrameRecipe {
        design.frames[slotID] ?? FrameRecipe(look: design.look)
    }

    public func validate() throws {
        guard schemaVersion == Self.currentVersion else { throw ProjectError.unsupportedManifest(schemaVersion) }
        guard slots.count == 4, Set(slots.map(\.id)).count == 4 else { throw ProjectError.invalidManifest }
        guard Set(design.frames.keys).isSubset(of: slots.map(\.id)) else { throw ProjectError.invalidManifest }
        guard Set(design.layers.map(\.id)).count == design.layers.count else { throw ProjectError.invalidManifest }
        guard design.look.intensity.isFinite, (0...1).contains(design.look.intensity) else { throw ProjectError.invalidManifest }
        guard design.frames.values.allSatisfy(\.isValid) else { throw ProjectError.invalidManifest }
        guard design.layers.allSatisfy(\.isValid) else { throw ProjectError.invalidManifest }
    }
}

public enum ProjectError: Error, Equatable {
    case unknownSlot
    case unsupportedManifest(Int)
    case invalidManifest
    case missingMedia
    case emptyMedia
}

public enum StudioLanguage: String, Codable, CaseIterable, Sendable {
    case english = "en"
    case japanese = "ja"
    case korean = "ko"

    public init(preferredLanguage: String) {
        self = Self(rawValue: String(preferredLanguage.prefix(2)).lowercased()) ?? .english
    }
}

public struct ShotSlot: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public var shot: CapturedShot?

    public init(id: UUID = UUID(), shot: CapturedShot? = nil) {
        self.id = id
        self.shot = shot
    }
}

public struct MediaReference: Codable, Identifiable, Sendable, Hashable {
    public enum Format: String, Codable, Sendable {
        case jpg, png, heic, mp4, mov, m4a, usdz
    }

    public let id: UUID
    public let format: Format

    public init(id: UUID = UUID(), format: Format) {
        self.id = id
        self.format = format
    }

    public var filename: String { "\(id.uuidString.lowercased()).\(format.rawValue)" }
}

public struct CapturedShot: Codable, Sendable, Equatable {
    public let image: MediaReference
    public var motion: MediaReference?
    public var sound: MediaReference?
    public var orientation: ImageOrientation
    public var mirrored: Bool

    public init(
        image: MediaReference,
        motion: MediaReference? = nil,
        sound: MediaReference? = nil,
        orientation: ImageOrientation = .up,
        mirrored: Bool = false
    ) {
        self.image = image
        self.motion = motion
        self.sound = sound
        self.orientation = orientation
        self.mirrored = mirrored
    }

    public var media: [MediaReference] { [image, motion, sound].compactMap { $0 } }
}

public enum ImageOrientation: Int, Codable, Sendable {
    case up = 1, upMirrored, down, downMirrored, leftMirrored, right, rightMirrored, left
}

public struct Point: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let center = Point(x: 0.5, y: 0.5)
    public var isNormalized: Bool { (0...1).contains(x) && (0...1).contains(y) }
}

public struct NormalizedRect: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = NormalizedRect(x: 0, y: 0, width: 1, height: 1)
    public var isValid: Bool {
        Point(x: x, y: y).isNormalized && width > 0 && height > 0 && x + width <= 1 && y + height <= 1
    }
}

public enum Look: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, natural, y2k, film
    public var id: String { rawValue }
}

public struct LookRecipe: Codable, Sendable, Equatable {
    public var style: Look
    public var intensity: Double
    /// A native Core Image filter from `FilterCatalog` (for example `"photos.noir"`). When set it replaces `style`;
    /// `intensity` blends it with the original. Missing in older drafts.
    public var filter: String?
    /// Fine adjustments applied after the filter. Missing in older drafts.
    public var adjust: LookAdjustments?

    public init(style: Look = .original, intensity: Double = 0.65, filter: String? = nil, adjust: LookAdjustments? = nil) {
        self.style = style
        self.intensity = intensity
        self.filter = filter.flatMap { FilterCatalog.entry($0) == nil ? nil : $0 }
        self.adjust = adjust
    }

    /// True when rendering would return the photo unchanged.
    public var isIdentity: Bool {
        (filter == nil && style == .original || intensity <= 0) && (adjust?.isNeutral ?? true)
    }
}

/// Photo-editor style sliders. Each value runs from -1 to 1 and 0 leaves the photo unchanged
/// (grain, vignette, sharpness and fade only use 0...1).
public struct LookAdjustments: Codable, Sendable, Equatable {
    public var exposure: Double = 0
    public var brilliance: Double = 0
    public var highlights: Double = 0
    public var shadows: Double = 0
    public var contrast: Double = 0
    public var saturation: Double = 0
    public var vibrance: Double = 0
    public var warmth: Double = 0
    public var tint: Double = 0
    public var sharpness: Double = 0
    public var vignette: Double = 0
    public var grain: Double = 0
    public var fade: Double = 0

    public init() {}

    public enum Key: String, CaseIterable, Identifiable, Sendable {
        case exposure, brilliance, highlights, shadows, contrast, saturation, vibrance, warmth, tint, sharpness, vignette, grain, fade
        public var id: String { rawValue }
        public var range: ClosedRange<Double> {
            switch self {
            case .sharpness, .vignette, .grain, .fade: 0...1
            default: -1...1
            }
        }
    }

    public subscript(key: Key) -> Double {
        get {
            switch key {
            case .exposure: exposure
            case .brilliance: brilliance
            case .highlights: highlights
            case .shadows: shadows
            case .contrast: contrast
            case .saturation: saturation
            case .vibrance: vibrance
            case .warmth: warmth
            case .tint: tint
            case .sharpness: sharpness
            case .vignette: vignette
            case .grain: grain
            case .fade: fade
            }
        }
        set {
            let value = min(key.range.upperBound, max(key.range.lowerBound, newValue.isFinite ? newValue : 0))
            switch key {
            case .exposure: exposure = value
            case .brilliance: brilliance = value
            case .highlights: highlights = value
            case .shadows: shadows = value
            case .contrast: contrast = value
            case .saturation: saturation = value
            case .vibrance: vibrance = value
            case .warmth: warmth = value
            case .tint: tint = value
            case .sharpness: sharpness = value
            case .vignette: vignette = value
            case .grain: grain = value
            case .fade: fade = value
            }
        }
    }

    public var isNeutral: Bool { Key.allCases.allSatisfy { self[$0] == 0 } }
    public var isValid: Bool { Key.allCases.allSatisfy { $0.range.contains(self[$0]) } }
}

public struct FrameRecipe: Codable, Sendable, Equatable {
    public var crop: NormalizedRect
    public var look: LookRecipe

    public init(crop: NormalizedRect = .full, look: LookRecipe = LookRecipe()) {
        self.crop = crop
        self.look = look
    }

    public var isValid: Bool { crop.isValid && (0...1).contains(look.intensity) && (look.adjust?.isValid ?? true) }
}

public enum Layout: String, Codable, CaseIterable, Identifiable, Sendable {
    case strip, grid, postcard
    public var id: String { rawValue }

    public var aspectRatio: Double {
        switch self {
        case .strip: 0.5
        case .grid: 1
        case .postcard: 100.0 / 148.0
        }
    }

    public var slots: [NormalizedRect] {
        switch self {
        case .strip:
            (0..<4).map {
                NormalizedRect(x: 48.0 / 720, y: Double(48 + 344 * $0) / 1440, width: 624.0 / 720, height: 312.0 / 1440)
            }
        case .grid:
            (0..<4).map {
                NormalizedRect(x: 0.05 + 0.46 * Double($0 % 2), y: 0.05 + 0.46 * Double($0 / 2), width: 0.44, height: 0.44)
            }
        case .postcard:
            (0..<4).map {
                NormalizedRect(x: 0.06 + 0.45 * Double($0 % 2), y: 0.055 + 0.37 * Double($0 / 2), width: 0.43, height: 0.34)
            }
        }
    }
}

public enum Theme: String, Codable, CaseIterable, Identifiable, Sendable {
    case booth, christmas, winter, newYear
    public var id: String { rawValue }

    public var coordinatedLook: LookRecipe? {
        switch self {
        case .booth: nil
        case .christmas: LookRecipe(style: .film, intensity: 0.45)
        case .winter: LookRecipe(style: .natural, intensity: 0.75)
        case .newYear: LookRecipe(style: .y2k, intensity: 0.40)
        }
    }

    public func greeting(for language: StudioLanguage) -> String? {
        switch (self, language) {
        case (.booth, _): nil
        case (.christmas, .english): "Merry Christmas"
        case (.christmas, .japanese): "メリークリスマス"
        case (.christmas, .korean): "메리 크리스마스"
        case (.winter, .english): "Warm wishes this winter"
        case (.winter, .japanese): "あたたかな冬をお過ごしください"
        case (.winter, .korean): "따뜻한 겨울 보내세요"
        case (.newYear, .english): "Happy New Year"
        case (.newYear, .japanese): "あけましておめでとうございます"
        case (.newYear, .korean): "새해 복 많이 받으세요"
        }
    }
}

public struct ThemeReference: Codable, Sendable, Equatable {
    public var theme: Theme
    public var version: Int

    public init(theme: Theme = .booth, version: Int? = nil) {
        self.theme = theme
        self.version = version ?? (theme == .booth ? 1 : 2)
    }
}

public struct StripDesign: Codable, Sendable, Equatable {
    public var language: StudioLanguage
    public var layout: Layout = .strip
    public var theme = ThemeReference()
    public var look = LookRecipe()
    public var frames: [UUID: FrameRecipe] = [:]
    public var layers: [Layer] = []
    /// Optional face retouch strength (0–1). Off (nil) unless the person turns it on; never applied by default.
    public var retouch: Double?

    public init(language: StudioLanguage) {
        self.language = language
    }
}

public struct LayerTransform: Codable, Sendable, Equatable {
    public var position: Point
    public var scale: Double
    public var rotation: Double
    public var z: Int

    public init(position: Point = .center, scale: Double = 1, rotation: Double = 0, z: Int = 0) {
        self.position = position
        self.scale = scale
        self.rotation = rotation
        self.z = z
    }

    public var isValid: Bool { position.isNormalized && (0.1...5).contains(scale) && rotation.isFinite }
}

public struct SpatialPresets: Codable, Sendable, Equatable {
    public var id: String
    public var version: Int
    public var pitch: Double
    public var yaw: Double
    public var cameraDistance: Double
    public var model: MediaReference?
    public var flattened: MediaReference

    public init(
        id: String, version: Int = 1, pitch: Double = 0, yaw: Double = 0,
        cameraDistance: Double = 4, model: MediaReference? = nil, flattened: MediaReference
    ) {
        self.id = id
        self.version = version
        self.pitch = pitch
        self.yaw = yaw
        self.cameraDistance = cameraDistance
        self.model = model
        self.flattened = flattened
    }
}

public enum LayerContent: Codable, Sendable, Equatable {
    case text(String)
    case sticker(String)
    case drawing([Point])
    case image(MediaReference)
    case spatial(SpatialPresets)

    public var media: [MediaReference] {
        switch self {
        case let .image(reference): [reference]
        case let .spatial(preset): [preset.model, preset.flattened].compactMap { $0 }
        case .text, .sticker, .drawing: []
        }
    }
}

public struct Layer: Codable, Identifiable, Sendable, Equatable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        case sticker, background, object
    }

    public let id: UUID
    public var category: Category
    public var content: LayerContent
    public var transform: LayerTransform
    public var color: String
    public var locked: Bool
    /// Optional look of a text or drawing layer (see `TextStyle` and `PenStyle`). Missing in older drafts.
    public var style: String?

    public init(
        id: UUID = UUID(), category: Category = .sticker, content: LayerContent,
        transform: LayerTransform = LayerTransform(), color: String = "#784363", locked: Bool = false, style: String? = nil
    ) {
        self.id = id
        self.category = category
        self.content = content
        self.transform = transform
        self.color = color
        self.locked = locked
        self.style = style
    }

    public var isValid: Bool {
        guard transform.isValid else { return false }
        if case let .drawing(points) = content {
            return points.count >= 2 && points.allSatisfy(\.isNormalized)
        }
        return true
    }

    public func duplicate() -> Layer {
        Layer(category: category, content: content, transform: transform, color: color, locked: locked, style: style)
    }
}
