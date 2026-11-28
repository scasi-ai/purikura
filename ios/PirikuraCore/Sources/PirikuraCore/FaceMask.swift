#if canImport(CoreImage)
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// On-device masking for people who haven't agreed to be shown. Runs before anything is uploaded.
public enum FaceMask {
    /// Pixelates and blurs each region (normalized, top-left origin: x, y, width, height), padded so
    /// hair and outline are covered, with a soft oval edge. Pixels outside the padded regions are untouched.
    public static func blur(_ source: CGImage, regions: [[Double]], padding: Double = 0.35) -> CGImage? {
        let input = CIImage(cgImage: source)
        let width = input.extent.width, height = input.extent.height
        var output = input
        for r in regions where r.count == 4 {
            // Core Image uses a bottom-left origin.
            let rect = CGRect(x: (r[0] - r[2] * padding) * width, y: (1 - r[1] - r[3] * (1 + padding)) * height,
                              width: r[2] * (1 + 2 * padding) * width, height: r[3] * (1 + 2 * padding) * height)
                .intersection(input.extent)
            guard !rect.isNull, rect.width > 1, rect.height > 1 else { continue }
            let side = max(rect.width, rect.height)
            let pixellate = CIFilter.pixellate()
            pixellate.inputImage = input.clampedToExtent()
            pixellate.scale = Float(side / 7)
            pixellate.center = CGPoint(x: rect.midX, y: rect.midY)
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = pixellate.outputImage?.clampedToExtent()
            blur.radius = Float(side / 18)
            let oval = CIFilter.radialGradient()
            oval.center = CGPoint(x: rect.midX, y: rect.midY)
            oval.radius0 = Float(min(rect.width, rect.height) * 0.42)
            oval.radius1 = Float(side * 0.62)
            oval.color0 = CIColor(red: 1, green: 1, blue: 1)
            oval.color1 = CIColor(red: 0, green: 0, blue: 0)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = blur.outputImage?.cropped(to: rect)
            blend.backgroundImage = output
            blend.maskImage = oval.outputImage?.cropped(to: rect)
            output = blend.outputImage?.cropped(to: input.extent) ?? output
        }
        return CIContext().createCGImage(output, from: input.extent)
    }

    /// Optional retouch: gently brightens and softens inside each face (normalized, top-left origin) with a
    /// feathered oval edge. Everything outside the faces is untouched. Never applied unless chosen.
    public static func retouch(_ source: CGImage, regions: [[Double]], amount: Double) -> CGImage? {
        let strength = min(1, max(0, amount))
        let input = CIImage(cgImage: source)
        guard strength > 0, !regions.isEmpty else { return source }
        let width = input.extent.width, height = input.extent.height
        let exposure = CIFilter.exposureAdjust()
        exposure.inputImage = input
        exposure.ev = Float(0.45 * strength)
        let soften = CIFilter.gaussianBlur()
        soften.inputImage = exposure.outputImage?.clampedToExtent()
        soften.radius = Float(min(width, height) / 400 * strength + 0.5)
        guard let styled = soften.outputImage?.cropped(to: input.extent) else { return nil }
        var output = input
        for r in regions where r.count == 4 {
            let rect = CGRect(x: r[0] * width, y: (1 - r[1] - r[3]) * height, width: r[2] * width, height: r[3] * height)
                .intersection(input.extent)
            guard !rect.isNull, rect.width > 1, rect.height > 1 else { continue }
            let oval = CIFilter.radialGradient()
            oval.center = CGPoint(x: rect.midX, y: rect.midY)
            oval.radius0 = Float(min(rect.width, rect.height) * 0.3)
            oval.radius1 = Float(max(rect.width, rect.height) * 0.55)
            oval.color0 = CIColor(red: 1, green: 1, blue: 1)
            oval.color1 = CIColor(red: 0, green: 0, blue: 0)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = styled.cropped(to: rect)
            blend.backgroundImage = output
            blend.maskImage = oval.outputImage?.cropped(to: rect)
            output = blend.outputImage?.cropped(to: input.extent) ?? output
        }
        return CIContext().createCGImage(output, from: input.extent)
    }
}
#endif
