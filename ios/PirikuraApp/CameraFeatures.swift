import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import Vision

/// Portrait Lighting looks (boards §7.3 "Camera features"): Natural, Studio, Contour, Stage, Stage Mono, High-Key.
/// Drawn with the person matte on this phone, so they work on the live preview as well as the still.
enum PortraitLighting: String, CaseIterable, Identifiable, Sendable {
    case natural, studio, contour, stage, stageMono, highKey
    var id: String { rawValue }
}

/// Portrait mode: background blur by aperture (ƒ1.4 is the softest, ƒ16 barely blurs) and a lighting look.
struct PortraitSettings: Equatable, Sendable {
    var on = false
    var aperture: Double = 2.8
    var lighting: PortraitLighting = .natural

    static let apertures: ClosedRange<Double> = 1.4...16
}

/// Photographic Styles (boards §7.3): a tone and warmth set into the capture, before filters and beauty.
enum PhotoStyle: String, CaseIterable, Identifiable, Sendable {
    case standard, richContrast, vibrant, warm, cool
    var id: String { rawValue }
}

enum CameraLooks {
    // MARK: Photographic Styles

    static func style(_ style: PhotoStyle, _ image: CIImage) -> CIImage {
        switch style {
        case .standard:
            return image
        case .richContrast:
            return image.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.14, kCIInputSaturationKey: 1.04])
                .applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": -0.2, "inputHighlightAmount": 1])
        case .vibrant:
            return image.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.55])
        case .warm:
            return image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5600, y: 0),
            ])
        case .cool:
            return image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 7600, y: 0),
            ])
        }
    }

    // MARK: Person matte

    /// The people in the picture as a greyscale mask the size of `image` (white = person), or nil without anyone.
    static func personMask(_ image: CIImage, accurate: Bool) -> CIImage? {
        let origin = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = accurate ? .accurate : .fast
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        guard (try? VNImageRequestHandler(ciImage: origin, options: [.ciContext: GPU.context]).perform([request])) != nil,
              let buffer = request.results?.first?.pixelBuffer else { return nil }
        return fit(CIImage(cvPixelBuffer: buffer), to: image.extent)
    }

    /// Stretches a mask or matte over `extent`.
    static func fit(_ mask: CIImage, to extent: CGRect) -> CIImage {
        let scaleX = extent.width / max(1, mask.extent.width)
        let scaleY = extent.height / max(1, mask.extent.height)
        return mask.transformed(by: CGAffineTransform(translationX: -mask.extent.minX, y: -mask.extent.minY)
            .concatenating(CGAffineTransform(scaleX: scaleX, y: scaleY))
            .concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY)))
            .cropped(to: extent)
    }

    // MARK: Portrait

    /// Blur radius for an aperture on a picture this size: none at ƒ16, about 2% of the long side at ƒ1.4.
    static func blurSigma(_ aperture: Double, extent: CGRect) -> Double {
        let open = (PortraitSettings.apertures.upperBound - min(max(aperture, 1.4), 16)) / (16 - 1.4)
        return open * open * 0.02 * Double(max(extent.width, extent.height))
    }

    /// Background blur from the person mask (used live, and on stills without depth), then the lighting look.
    static func portrait(_ image: CIImage, _ settings: PortraitSettings, mask: CIImage?, blurred: Bool = true) -> CIImage {
        guard settings.on, let hard = mask else { return image }
        // A slightly feathered edge, so hair and shoulders don't cut out sharply against the blur.
        let feather = max(1, Double(max(image.extent.width, image.extent.height)) * 0.0015)
        let mask = hard.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: image.extent)
        var out = image
        let sigma = blurSigma(settings.aperture, extent: image.extent)
        if blurred, sigma > 0.5, settings.lighting != .stage, settings.lighting != .stageMono, settings.lighting != .highKey {
            let soft = image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: image.extent)
            out = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: soft, kCIInputMaskImageKey: mask])
        }
        return lighting(out, settings.lighting, mask: mask)
    }

    static func lighting(_ image: CIImage, _ look: PortraitLighting, mask: CIImage) -> CIImage {
        let extent = image.extent
        func subject(_ lit: CIImage, over background: CIImage) -> CIImage {
            lit.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask])
                .cropped(to: extent)
        }
        switch look {
        case .natural:
            return image
        case .studio:
            // Brighter, even light on the face; the background is left as it is.
            let lit = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.35])
                .applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.45, "inputHighlightAmount": 0.9])
            return subject(lit, over: image)
        case .contour:
            // Deeper shadows and a darker surround that shapes the face.
            let lit = image.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.18])
            let dark = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.5])
            return subject(lit, over: dark).applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.9, kCIInputRadiusKey: 1.6])
                .cropped(to: extent)
        case .stage:
            let lit = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.2])
            return subject(lit, over: CIImage(color: .black).cropped(to: extent))
        case .stageMono:
            let lit = image.applyingFilter("CIPhotoEffectNoir")
            return subject(lit, over: CIImage(color: .black).cropped(to: extent))
        case .highKey:
            let lit = image.applyingFilter("CIPhotoEffectMono").applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.25])
            return subject(lit, over: CIImage(color: .white).cropped(to: extent))
        }
    }

    /// The real depth-of-field render for a photo that carries depth (dual and TrueDepth cameras), at the chosen
    /// aperture, turned upright from the file's orientation tag. Nil when the photo has no depth.
    static func depthBlur(_ data: Data, aperture: Double) -> CIImage? {
        guard let filter = GPU.context.depthBlurEffectFilter(forImageData: data, options: nil) else { return nil }
        filter.setValue(aperture, forKey: "inputAperture")
        guard let output = filter.outputImage else { return nil }
        let orientation = imageOrientation(data)
        let oriented = orientation == .up ? output : output.oriented(orientation)
        return oriented.transformed(by: CGAffineTransform(translationX: -oriented.extent.minX, y: -oriented.extent.minY))
    }

    static func imageOrientation(_ data: Data) -> CGImagePropertyOrientation {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let raw = properties[kCGImagePropertyOrientation] as? UInt32,
              let orientation = CGImagePropertyOrientation(rawValue: raw) else { return .up }
        return orientation
    }
}
