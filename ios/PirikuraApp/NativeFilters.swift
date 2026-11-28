import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import PirikuraCore
import UIKit
import Vision

/// One Metal-backed Core Image context for the whole app, so filters, previews and exports run on the GPU.
enum GPU {
    static let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .highQualityDownsample: true]
        if let device { return CIContext(mtlDevice: device, options: options) }
        return CIContext(options: options)
    }()

    /// Renders on the GPU and returns a bitmap the UI and encoders can use.
    static func cgImage(_ image: CIImage, from rect: CGRect? = nil) -> CGImage? {
        context.createCGImage(image, from: rect ?? image.extent)
    }
}

/// Builds every filter in `FilterCatalog` as a Core Image graph, plus the photo-editor adjustments.
/// All work is lazy `CIImage` math; `GPU.context` evaluates it in one Metal pass per render.
enum NativeFilters {
    static func apply(_ recipe: LookRecipe, to image: CIImage) -> CIImage {
        guard !recipe.isIdentity else { return image }
        var output = image
        if let id = recipe.filter {
            if recipe.intensity > 0 {
                let filtered = filter(id, image).cropped(to: image.extent)
                output = recipe.intensity >= 0.999 ? filtered : mix(image, filtered, amount: recipe.intensity)
            }
        } else {
            output = BoothFilters.legacy(recipe, to: image)
        }
        if let adjust = recipe.adjust, !adjust.isNeutral { output = adjustments(adjust, output) }
        return output.cropped(to: image.extent)
    }

    // MARK: Filters

    static func filter(_ id: String, _ image: CIImage) -> CIImage {
        let extent = image.extent
        let side = min(extent.width, extent.height)
        let center = CIVector(x: extent.midX, y: extent.midY)
        let clamped = image.clampedToExtent()
        func named(_ name: String, _ parameters: [String: Any] = [:]) -> CIImage {
            image.applyingFilter(name, parameters: parameters)
        }
        func spatial(_ name: String, _ parameters: [String: Any]) -> CIImage {
            clamped.applyingFilter(name, parameters: parameters).cropped(to: extent)
        }
        switch id {
        // Purikura booth looks.
        case "purikura.bright":
            let lifted = named("CIExposureAdjust", [kCIInputEVKey: 0.35])
                .applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.6, "inputHighlightAmount": 0.9])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.06, kCIInputContrastKey: 0.96])
            return mix(lifted, lifted.clampedToExtent().applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: side / 60, kCIInputIntensityKey: 0.5]).cropped(to: extent), amount: 0.6)
        case "purikura.pastel":
            let soft = named("CIColorControls", [kCIInputSaturationKey: 0.72, kCIInputBrightnessKey: 0.07, kCIInputContrastKey: 0.88])
            let pink = CIImage(color: CIColor(red: 1, green: 0.82, blue: 0.9)).cropped(to: extent)
            return pink.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: soft])
        case "purikura.sakura":
            let tinted = named("CITemperatureAndTint", ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6900, y: 28)])
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.04])
            return tinted.clampedToExtent().applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: side / 50, kCIInputIntensityKey: 0.45]).cropped(to: extent)
        case "purikura.dreamy":
            return clamped.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: side / 30, kCIInputIntensityKey: 0.9]).cropped(to: extent)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.05, kCIInputContrastKey: 0.9])
        case "purikura.glam":
            return named("CIHighlightShadowAdjust", ["inputShadowAmount": 0.4, "inputHighlightAmount": 0.85])
                .clampedToExtent().applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: side / 70, kCIInputIntensityKey: 0.5]).cropped(to: extent)
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.8, kCIInputRadiusKey: side / 160])
        case "purikura.y2k":
            return named("CIVibrance", ["inputAmount": 1])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.22, kCIInputSaturationKey: 1.2])
                .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5600, y: -10)])
        case "purikura.film":
            var a = LookAdjustments(); a.warmth = 0.35; a.fade = 0.35; a.grain = 0.45; a.contrast = -0.1
            return adjustments(a, image)
        case "purikura.retro":
            var a = LookAdjustments(); a.fade = 0.3; a.vignette = 0.6; a.grain = 0.25
            return adjustments(a, mix(image, named("CISepiaTone", [kCIInputIntensityKey: 1]), amount: 0.45))
        case "purikura.lightLeak":
            let leak = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: extent.maxX, y: extent.maxY),
                "inputRadius0": side * 0.05, "inputRadius1": side * 0.75,
                "inputColor0": CIColor(red: 1, green: 0.45, blue: 0.3, alpha: 0.85), "inputColor1": CIColor(red: 1, green: 0.3, blue: 0.6, alpha: 0),
            ])?.outputImage?.cropped(to: extent) ?? image
            return leak.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        case "purikura.sparkle":
            return clamped.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: side / 90, kCIInputIntensityKey: 0.7]).cropped(to: extent)
                .applyingFilter("CIVibrance", parameters: ["inputAmount": 0.6])
                .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.6])
        // Photos and Camera styles.
        case "photos.vivid": return vivid(image)
        case "photos.vividWarm": return warm(vivid(image), 0.55)
        case "photos.vividCool": return warm(vivid(image), -0.55)
        case "photos.dramatic": return dramatic(image)
        case "photos.dramaticWarm": return warm(dramatic(image), 0.55)
        case "photos.dramaticCool": return warm(dramatic(image), -0.55)
        case "photos.mono": return named("CIPhotoEffectMono")
        case "photos.silvertone": return named("CIPhotoEffectTonal")
        case "photos.noir": return named("CIPhotoEffectNoir")
        // Portrait (person matte from Vision).
        case "portrait.blur", "portrait.colorPop", "portrait.studio", "portrait.stage", "portrait.dream":
            guard let mask = Matting.person(image) else { return image }
            let background: CIImage
            var subject = image
            switch id {
            case "portrait.blur":
                background = clamped.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(4, side / 45)]).cropped(to: extent)
            case "portrait.colorPop":
                background = named("CIPhotoEffectMono")
            case "portrait.studio":
                background = named("CIExposureAdjust", [kCIInputEVKey: -1.6]).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.6])
                subject = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.15])
            case "portrait.stage":
                background = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.03)).cropped(to: extent)
            default:
                background = clamped.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(6, side / 30)]).cropped(to: extent)
                    .applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: 0.12, y: 0.04, z: 0.12, w: 0)])
                    .applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(6, side / 25), kCIInputIntensityKey: 0.8]).cropped(to: extent)
            }
            return subject.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask])
        // Classic.
        case "classic.chrome": return named("CIPhotoEffectChrome")
        case "classic.fade": return named("CIPhotoEffectFade")
        case "classic.instant": return named("CIPhotoEffectInstant")
        case "classic.process": return named("CIPhotoEffectProcess")
        case "classic.transfer": return named("CIPhotoEffectTransfer")
        case "classic.sepia": return named("CISepiaTone", [kCIInputIntensityKey: 0.9])
        case "classic.vintage":
            return named("CISepiaTone", [kCIInputIntensityKey: 0.55])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 0.88, kCIInputBrightnessKey: 0.03])
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.1, kCIInputRadiusKey: 1.6])
        // Color.
        case "color.thermal": return named("CIThermal")
        case "color.xray": return named("CIXRay")
        case "color.invert": return named("CIColorInvert")
        case "color.posterize": return named("CIColorPosterize", ["inputLevels": 5])
        case "color.falseColor":
            return named("CIFalseColor", ["inputColor0": CIColor(red: 0.08, green: 0.12, blue: 0.45), "inputColor1": CIColor(red: 1, green: 0.62, blue: 0.2)])
        case "color.duotone":
            return named("CIFalseColor", ["inputColor0": CIColor(red: 0.47, green: 0.26, blue: 0.39), "inputColor1": CIColor(red: 1, green: 0.84, blue: 0.82)])
        case "color.dither": return named("CIDither", [kCIInputIntensityKey: 0.6])
        case "color.palette":
            return named("CIHueAdjust", [kCIInputAngleKey: Double.pi / 2.5])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5])
        // Comic and drawing.
        case "comic.comic": return named("CIComicEffect")
        case "comic.edges": return named("CIEdges", [kCIInputIntensityKey: 3])
        case "comic.edgeWork":
            // Black ink lines on white paper. (CIEdgeWork rendered nothing on the simulator.)
            return named("CIEdges", [kCIInputIntensityKey: 6]).applyingFilter("CIPhotoEffectMono")
                .applyingFilter("CIColorInvert").applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.6])
        case "comic.lineOverlay": return lines(image).composited(over: image)
        case "comic.sketch":
            let paper = named("CIPhotoEffectNoir").applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.35, kCIInputContrastKey: 0.6])
            return lines(image).composited(over: paper)
        case "comic.halftone":
            return named("CICMYKHalftone", [kCIInputCenterKey: center, kCIInputWidthKey: max(4, side / 90), kCIInputSharpnessKey: 0.7])
        case "comic.dotScreen": return named("CIDotScreen", [kCIInputCenterKey: center, kCIInputWidthKey: max(4, side / 110), kCIInputSharpnessKey: 0.7])
        case "comic.lineScreen": return named("CILineScreen", [kCIInputCenterKey: center, kCIInputWidthKey: max(3, side / 140), kCIInputSharpnessKey: 0.7])
        case "comic.hatched": return named("CIHatchedScreen", [kCIInputCenterKey: center, kCIInputWidthKey: max(3, side / 140), kCIInputSharpnessKey: 0.7])
        // Texture.
        case "texture.crystallize": return spatial("CICrystallize", [kCIInputRadiusKey: max(4, side / 70), kCIInputCenterKey: center])
        case "texture.pointillize": return spatial("CIPointillize", [kCIInputRadiusKey: max(3, side / 110), kCIInputCenterKey: center])
        case "texture.pixellate": return spatial("CIPixellate", [kCIInputScaleKey: max(4, side / 55), kCIInputCenterKey: center])
        case "texture.hexagon": return spatial("CIHexagonalPixellate", [kCIInputScaleKey: max(4, side / 50), kCIInputCenterKey: center])
        case "texture.mosaic":
            return spatial("CIPixellate", [kCIInputScaleKey: max(6, side / 28), kCIInputCenterKey: center])
                .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 1.2])
        case "texture.kaleidoscope":
            return spatial("CIKaleidoscope", ["inputCount": 6, kCIInputCenterKey: center, kCIInputAngleKey: 0])
        case "texture.grain": return grain(image, strength: 0.55)
        // Light.
        case "light.bloom": return spatial("CIBloom", [kCIInputRadiusKey: max(4, side / 45), kCIInputIntensityKey: 0.9])
        case "light.gloom": return spatial("CIGloom", [kCIInputRadiusKey: max(4, side / 45), kCIInputIntensityKey: 0.9])
        case "light.glow":
            return image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.35]).clampedToExtent()
                .applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: max(6, side / 30), kCIInputIntensityKey: 1.1]).cropped(to: extent)
        case "light.vignette":
            return named("CIVignetteEffect", [kCIInputCenterKey: center, kCIInputRadiusKey: side * 0.42, kCIInputIntensityKey: 1, "inputFalloff": 0.6])
        case "light.spotlight":
            let beam = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: extent.midX, y: extent.minY + extent.height * 0.6),
                "inputRadius0": side * 0.15, "inputRadius1": side * 0.7,
                "inputColor0": CIColor(red: 1.25, green: 1.2, blue: 1.1), "inputColor1": CIColor(red: 0.18, green: 0.18, blue: 0.22),
            ])?.outputImage?.cropped(to: extent)
            guard let beam else { return image }
            return beam.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: image])
        case "light.sunset":
            let sky = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: extent.midX, y: extent.maxY), "inputPoint1": CIVector(x: extent.midX, y: extent.minY),
                "inputColor0": CIColor(red: 1, green: 0.55, blue: 0.2), "inputColor1": CIColor(red: 0.45, green: 0.2, blue: 0.55),
            ])?.outputImage?.cropped(to: extent)
            return sky?.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image]) ?? image
        case "light.prism":
            let shifted = image.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: Double.pi * 0.66])
                .transformed(by: CGAffineTransform(translationX: side / 90, y: 0))
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.45)])
            return shifted.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image]).cropped(to: extent)
        // Blur.
        case "blur.soft":
            let soft = spatial("CIGaussianBlur", [kCIInputRadiusKey: max(2, side / 160)])
            return mix(image, soft, amount: 0.7)
        case "blur.motion": return spatial("CIMotionBlur", [kCIInputRadiusKey: max(4, side / 35), kCIInputAngleKey: 0])
        case "blur.zoom": return spatial("CIZoomBlur", [kCIInputCenterKey: center, kCIInputAmountKey: max(4, side / 30)])
        case "blur.bokeh":
            return spatial("CIBokehBlur", [kCIInputRadiusKey: max(4, side / 50), "inputRingAmount": 0.2, "inputRingSize": 0.12, "inputSoftness": 1])
        case "blur.dream":
            let haze = spatial("CIGaussianBlur", [kCIInputRadiusKey: max(4, side / 60)])
            return haze.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.1, kCIInputContrastKey: 0.92])
        case "blur.tiltShift": return tiltShift(image, clamped: clamped, side: side)
        // Distort.
        case "distort.twirl": return spatial("CITwirlDistortion", [kCIInputCenterKey: center, kCIInputRadiusKey: side * 0.45, kCIInputAngleKey: Double.pi * 1.2])
        case "distort.vortex": return spatial("CIVortexDistortion", [kCIInputCenterKey: center, kCIInputRadiusKey: side * 0.45, kCIInputAngleKey: 28.0])
        case "distort.bump": return spatial("CIBumpDistortion", [kCIInputCenterKey: center, kCIInputRadiusKey: side * 0.35, kCIInputScaleKey: 0.5])
        case "distort.pinch": return spatial("CIPinchDistortion", [kCIInputCenterKey: center, kCIInputRadiusKey: side * 0.45, kCIInputScaleKey: 0.5])
        case "distort.fisheye": return spatial("CIBumpDistortion", [kCIInputCenterKey: center, kCIInputRadiusKey: side * 0.7, kCIInputScaleKey: 0.85])
        case "distort.glass":
            return spatial("CIGlassLozenge", [
                "inputPoint0": CIVector(x: extent.midX - side * 0.18, y: extent.midY), "inputPoint1": CIVector(x: extent.midX + side * 0.18, y: extent.midY),
                kCIInputRadiusKey: side * 0.18, "inputRefraction": 1.7,
            ])
        case "distort.torus":
            return spatial("CITorusLensDistortion", [kCIInputCenterKey: center, kCIInputRadiusKey: side * 0.28, kCIInputWidthKey: side * 0.12, "inputRefraction": 1.7])
        case "distort.mirror":
            let left = image.cropped(to: CGRect(x: extent.minX, y: extent.minY, width: extent.width / 2, height: extent.height))
            let flipped = left.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -(extent.minX * 2 + extent.width), y: 0))
            return flipped.composited(over: left).cropped(to: extent)
        default:
            return image
        }
    }

    private static func vivid(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.7])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.12, kCIInputContrastKey: 1.08])
    }

    private static func dramatic(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputHighlightAmount": 0.7, "inputShadowAmount": -0.25])
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.28, kCIInputSaturationKey: 0.88])
            .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.6, kCIInputRadiusKey: 1.8])
    }

    /// Warms (positive) or cools (negative) with channel gains, which reads the same on every device.
    private static func warm(_ image: CIImage, _ amount: Double, tint: Double = 0) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 + 0.12 * amount, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1 - 0.08 * tint, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.14 * amount, w: 0),
        ])
    }

    /// Clean outlines for portraits: smooth skin texture first, then keep only strong edges,
    /// so faces get lines rather than black blotches.
    private static func lines(_ image: CIImage) -> CIImage {
        let side = min(image.extent.width, image.extent.height)
        let smooth = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, side / 500)])
            .cropped(to: image.extent)
        return smooth.applyingFilter("CILineOverlay", parameters: [
            "inputNRNoiseLevel": 0.18, "inputNRSharpness": 0.4, "inputEdgeIntensity": 0.7, "inputThreshold": 0.32, "inputContrast": 30,
        ])
    }

    private static func white(_ extent: CGRect) -> CIImage { CIImage(color: .white).cropped(to: extent) }

    private static func grain(_ image: CIImage, strength: Double) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let k = 0.5 * strength
        let gray = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: k, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: k, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0.5 - k / 2, y: 0.5 - k / 2, z: 0.5 - k / 2, w: 0),
        ]).cropped(to: image.extent)
        return gray.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
    }

    private static func tiltShift(_ image: CIImage, clamped: CIImage, side: CGFloat) -> CIImage {
        let extent = image.extent
        func band(_ from: CGFloat, _ to: CGFloat) -> CIImage? {
            CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: extent.midX, y: from), "inputPoint1": CIVector(x: extent.midX, y: to),
                "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": CIColor(red: 0, green: 0, blue: 0),
            ])?.outputImage
        }
        guard let top = band(extent.maxY, extent.minY + extent.height * 0.62),
              let bottom = band(extent.minY, extent.minY + extent.height * 0.38) else { return image }
        let mask = top.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: bottom]).cropped(to: extent)
        return clamped.applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": mask, kCIInputRadiusKey: max(4, side / 60)])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.2])
            .cropped(to: extent)
    }

    /// Cross-fades on the GPU: 0 keeps `base`, 1 shows `top`.
    static func mix(_ base: CIImage, _ top: CIImage, amount: Double) -> CIImage {
        base.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: top, kCIInputTimeKey: max(0, min(1, amount))])
            .cropped(to: base.extent)
    }

    // MARK: Adjustments

    static func adjustments(_ a: LookAdjustments, _ image: CIImage) -> CIImage {
        let extent = image.extent
        var out = image
        if a.exposure != 0 { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure * 1.5]) }
        if a.brilliance != 0 {
            out = out.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": max(-1, min(1, a.brilliance * 0.6)), "inputHighlightAmount": 1 - max(0, a.brilliance) * 0.3,
            ])
        }
        if a.highlights != 0 || a.shadows != 0 {
            out = out.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25 + 0.15 * a.shadows),
                "inputPoint2": CIVector(x: 0.5, y: 0.5),
                "inputPoint3": CIVector(x: 0.75, y: 0.75 + 0.15 * a.highlights),
                "inputPoint4": CIVector(x: 1, y: 1),
            ])
        }
        if a.contrast != 0 || a.saturation != 0 || a.fade != 0 {
            out = out.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: (1 + a.contrast * 0.5) * (1 - a.fade * 0.3),
                kCIInputSaturationKey: max(0, 1 + a.saturation),
                kCIInputBrightnessKey: a.fade * 0.06,
            ])
        }
        if a.vibrance != 0 { out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": a.vibrance]) }
        if a.warmth != 0 || a.tint != 0 { out = warm(out, a.warmth, tint: a.tint) }
        if a.sharpness > 0 { out = out.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpness * 0.9]) }
        if a.vignette > 0 { out = out.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: a.vignette * 2, kCIInputRadiusKey: 1.8]) }
        if a.grain > 0 { out = grain(out, strength: a.grain * 0.6) }
        return out.cropped(to: extent)
    }

    // MARK: Thumbnails

    /// Small previews for the picker, rendered off the main thread on the GPU.
    static func thumbnail(_ id: String?, adjust: LookAdjustments? = nil, source: CGImage, side: CGFloat = 180) -> CGImage? {
        let input = CIImage(cgImage: source)
        let scale = side / max(input.extent.width, input.extent.height)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let base = small.transformed(by: CGAffineTransform(translationX: -small.extent.minX, y: -small.extent.minY))
        let recipe = LookRecipe(intensity: 1, filter: id, adjust: adjust)
        return GPU.cgImage(apply(recipe, to: base))
    }
}

/// Separates people from the background on the device with Vision, for portrait looks and live background swaps.
enum Matting {
    /// A grayscale mask (white = person) covering `image.extent`, or nil when no one is found.
    static func person(_ image: CIImage, quality: VNGeneratePersonSegmentationRequest.QualityLevel = .balanced) -> CIImage? {
        let origin = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = quality
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: origin, options: [.ciContext: GPU.context])
        guard (try? handler.perform([request])) != nil, let buffer = request.results?.first?.pixelBuffer else { return nil }
        let mask = CIImage(cvPixelBuffer: buffer)
        let scaled = mask.transformed(by: CGAffineTransform(scaleX: image.extent.width / mask.extent.width,
                                                            y: image.extent.height / mask.extent.height))
        return scaled.transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
    }
}
