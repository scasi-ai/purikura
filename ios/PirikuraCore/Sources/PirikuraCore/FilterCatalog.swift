import Foundation

/// Every native Core Image photo filter Pirikura offers, grouped the way the picker shows them.
/// The app builds each one on the GPU (`NativeFilters`); this list stays portable so drafts and tests can check ids.
public enum FilterCatalog {
    public enum Group: String, CaseIterable, Identifiable, Sendable {
        /// Purikura booth looks: bright skin, pastel, sakura, film and light leaks.
        case purikura
        /// The styles of Apple's Photos and Camera apps.
        case photos
        /// Person-aware looks from Vision's person segmentation (background blur, color pop, stage).
        case portrait
        /// Core Image's classic photo effects.
        case classic
        case color
        case comic
        case texture
        case light
        case blur
        case distort
        public var id: String { rawValue }
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public let id: String
        public let group: Group
        /// Core Image filters the recipe uses, for documentation and availability checks.
        public let filters: [String]
    }

    public static let all: [Entry] = [
        // Purikura booth looks.
        .init(id: "purikura.bright", group: .purikura, filters: ["CIExposureAdjust", "CIHighlightShadowAdjust", "CIBloom"]),
        .init(id: "purikura.pastel", group: .purikura, filters: ["CIColorControls", "CISoftLightBlendMode"]),
        .init(id: "purikura.sakura", group: .purikura, filters: ["CITemperatureAndTint", "CIBloom"]),
        .init(id: "purikura.dreamy", group: .purikura, filters: ["CIBloom", "CIColorControls"]),
        .init(id: "purikura.glam", group: .purikura, filters: ["CIHighlightShadowAdjust", "CIBloom", "CIVignette"]),
        .init(id: "purikura.y2k", group: .purikura, filters: ["CIVibrance", "CIColorControls", "CITemperatureAndTint"]),
        .init(id: "purikura.film", group: .purikura, filters: ["CITemperatureAndTint", "CIRandomGenerator", "CIColorMatrix"]),
        .init(id: "purikura.retro", group: .purikura, filters: ["CISepiaTone", "CIColorMatrix", "CIVignette"]),
        .init(id: "purikura.lightLeak", group: .purikura, filters: ["CIRadialGradient", "CIScreenBlendMode"]),
        .init(id: "purikura.sparkle", group: .purikura, filters: ["CIBloom", "CIVibrance", "CISharpenLuminance"]),
        // Photos and Camera app styles.
        .init(id: "photos.vivid", group: .photos, filters: ["CIVibrance", "CIColorControls"]),
        .init(id: "photos.vividWarm", group: .photos, filters: ["CIVibrance", "CITemperatureAndTint"]),
        .init(id: "photos.vividCool", group: .photos, filters: ["CIVibrance", "CITemperatureAndTint"]),
        .init(id: "photos.dramatic", group: .photos, filters: ["CIHighlightShadowAdjust", "CIColorControls"]),
        .init(id: "photos.dramaticWarm", group: .photos, filters: ["CIHighlightShadowAdjust", "CITemperatureAndTint"]),
        .init(id: "photos.dramaticCool", group: .photos, filters: ["CIHighlightShadowAdjust", "CITemperatureAndTint"]),
        .init(id: "photos.mono", group: .photos, filters: ["CIPhotoEffectMono"]),
        .init(id: "photos.silvertone", group: .photos, filters: ["CIPhotoEffectTonal"]),
        .init(id: "photos.noir", group: .photos, filters: ["CIPhotoEffectNoir"]),
        // Portrait: the person is separated from the background on the device.
        .init(id: "portrait.blur", group: .portrait, filters: ["VNGeneratePersonSegmentationRequest", "CIGaussianBlur", "CIBlendWithMask"]),
        .init(id: "portrait.colorPop", group: .portrait, filters: ["VNGeneratePersonSegmentationRequest", "CIPhotoEffectMono", "CIBlendWithMask"]),
        .init(id: "portrait.studio", group: .portrait, filters: ["VNGeneratePersonSegmentationRequest", "CIExposureAdjust", "CIBlendWithMask"]),
        .init(id: "portrait.stage", group: .portrait, filters: ["VNGeneratePersonSegmentationRequest", "CIBlendWithMask"]),
        .init(id: "portrait.dream", group: .portrait, filters: ["VNGeneratePersonSegmentationRequest", "CIBloom", "CIBlendWithMask"]),
        // Classic photo effects.
        .init(id: "classic.chrome", group: .classic, filters: ["CIPhotoEffectChrome"]),
        .init(id: "classic.fade", group: .classic, filters: ["CIPhotoEffectFade"]),
        .init(id: "classic.instant", group: .classic, filters: ["CIPhotoEffectInstant"]),
        .init(id: "classic.process", group: .classic, filters: ["CIPhotoEffectProcess"]),
        .init(id: "classic.transfer", group: .classic, filters: ["CIPhotoEffectTransfer"]),
        .init(id: "classic.sepia", group: .classic, filters: ["CISepiaTone"]),
        .init(id: "classic.vintage", group: .classic, filters: ["CISepiaTone", "CIVignette"]),
        // Color.
        .init(id: "color.thermal", group: .color, filters: ["CIThermal"]),
        .init(id: "color.xray", group: .color, filters: ["CIXRay"]),
        .init(id: "color.invert", group: .color, filters: ["CIColorInvert"]),
        .init(id: "color.posterize", group: .color, filters: ["CIColorPosterize"]),
        .init(id: "color.falseColor", group: .color, filters: ["CIFalseColor"]),
        .init(id: "color.duotone", group: .color, filters: ["CIColorMonochrome"]),
        .init(id: "color.dither", group: .color, filters: ["CIDither"]),
        .init(id: "color.palette", group: .color, filters: ["CIColorCubeWithColorSpace"]),
        // Comic and drawing.
        .init(id: "comic.comic", group: .comic, filters: ["CIComicEffect"]),
        .init(id: "comic.edges", group: .comic, filters: ["CIEdges"]),
        .init(id: "comic.edgeWork", group: .comic, filters: ["CIEdgeWork"]),
        .init(id: "comic.lineOverlay", group: .comic, filters: ["CILineOverlay"]),
        .init(id: "comic.sketch", group: .comic, filters: ["CIPhotoEffectNoir", "CILineOverlay"]),
        .init(id: "comic.halftone", group: .comic, filters: ["CICMYKHalftone"]),
        .init(id: "comic.dotScreen", group: .comic, filters: ["CIDotScreen"]),
        .init(id: "comic.lineScreen", group: .comic, filters: ["CILineScreen"]),
        .init(id: "comic.hatched", group: .comic, filters: ["CIHatchedScreen"]),
        // Texture.
        .init(id: "texture.crystallize", group: .texture, filters: ["CICrystallize"]),
        .init(id: "texture.pointillize", group: .texture, filters: ["CIPointillize"]),
        .init(id: "texture.pixellate", group: .texture, filters: ["CIPixellate"]),
        .init(id: "texture.hexagon", group: .texture, filters: ["CIHexagonalPixellate"]),
        .init(id: "texture.mosaic", group: .texture, filters: ["CIPixellate", "CIGlassDistortion"]),
        .init(id: "texture.kaleidoscope", group: .texture, filters: ["CIKaleidoscope"]),
        .init(id: "texture.grain", group: .texture, filters: ["CIRandomGenerator", "CISoftLightBlendMode"]),
        // Light.
        .init(id: "light.bloom", group: .light, filters: ["CIBloom"]),
        .init(id: "light.gloom", group: .light, filters: ["CIGloom"]),
        .init(id: "light.glow", group: .light, filters: ["CIBloom", "CIExposureAdjust"]),
        .init(id: "light.vignette", group: .light, filters: ["CIVignetteEffect"]),
        .init(id: "light.spotlight", group: .light, filters: ["CISpotLight"]),
        .init(id: "light.sunset", group: .light, filters: ["CILinearGradient", "CISoftLightBlendMode"]),
        .init(id: "light.prism", group: .light, filters: ["CIHueAdjust", "CIScreenBlendMode"]),
        // Blur.
        .init(id: "blur.soft", group: .blur, filters: ["CIGaussianBlur"]),
        .init(id: "blur.motion", group: .blur, filters: ["CIMotionBlur"]),
        .init(id: "blur.zoom", group: .blur, filters: ["CIZoomBlur"]),
        .init(id: "blur.bokeh", group: .blur, filters: ["CIBokehBlur"]),
        .init(id: "blur.dream", group: .blur, filters: ["CIGaussianBlur", "CIScreenBlendMode"]),
        .init(id: "blur.tiltShift", group: .blur, filters: ["CIMaskedVariableBlur", "CILinearGradient"]),
        // Distort.
        .init(id: "distort.twirl", group: .distort, filters: ["CITwirlDistortion"]),
        .init(id: "distort.vortex", group: .distort, filters: ["CIVortexDistortion"]),
        .init(id: "distort.bump", group: .distort, filters: ["CIBumpDistortion"]),
        .init(id: "distort.pinch", group: .distort, filters: ["CIPinchDistortion"]),
        .init(id: "distort.fisheye", group: .distort, filters: ["CIBumpDistortion"]),
        .init(id: "distort.glass", group: .distort, filters: ["CIGlassLozenge"]),
        .init(id: "distort.torus", group: .distort, filters: ["CITorusLensDistortion"]),
        .init(id: "distort.mirror", group: .distort, filters: ["CIAffineTransform"]),
    ]

    private static let index = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func entry(_ id: String) -> Entry? { index[id] }
    public static func entries(in group: Group) -> [Entry] { all.filter { $0.group == group } }
}
