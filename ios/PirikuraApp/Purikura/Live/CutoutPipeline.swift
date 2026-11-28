import CoreImage
import CoreVideo
import PirikuraCore
import UIKit
import Vision

/// Each phone cuts its owner out (§6) and sends only the cut-out: colour on the left, matte on the right, in one
/// 720×640 frame (the spike's packing). The room never leaves the phone.
final class CutoutPipeline: @unchecked Sendable {
    static let half = CGSize(width: 360, height: 640)
    private let request: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .fast
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let sequence = VNSequenceRequestHandler()
    private var pool: CVPixelBufferPool?
    /// "Hide them" (boards "No clean cut-out"): only the biggest person is cut out, so anyone else in this phone's frame
    /// never leaves it. Set from the main actor, read on the capture queue.
    private let hideLock = NSLock()
    private var _onlyBiggest = false
    var onlyBiggest: Bool {
        get { hideLock.withLock { _onlyBiggest } }
        set { hideLock.withLock { _onlyBiggest = newValue } }
    }
    private var lastCount = CFAbsoluteTime.zero

    /// How many people are in this frame, about every two seconds (nil between checks).
    func peopleIfDue(_ frame: CIImage) -> Int? {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastCount > 2 else { return nil }
        lastCount = now
        let origin = frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
        guard let cg = GPU.context.createCGImage(origin, from: origin.extent) else { return nil }
        let request = VNGeneratePersonInstanceMaskRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return request.results?.first?.allInstances.count ?? 0
    }

    /// The biggest person's mask at the image's own size (bottom-left origin), or nil with one person or none.
    static func biggestPersonMask(_ cg: CGImage) -> CIImage? {
        let request = VNGeneratePersonInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        try? handler.perform([request])
        guard let result = request.results?.first, result.allInstances.count > 1 else { return nil }
        var best: (instance: Int, area: Int)?
        for instance in result.allInstances {
            guard let mask = try? result.generateScaledMaskForImage(forInstances: [instance], from: handler) else { continue }
            CVPixelBufferLockBaseAddress(mask, .readOnly)
            let count = CVPixelBufferGetWidth(mask) * CVPixelBufferGetHeight(mask)
            let base = CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to: Float32.self)
            var on = 0
            for i in stride(from: 0, to: count, by: 16) where base[i] > 0.5 { on += 1 }
            CVPixelBufferUnlockBaseAddress(mask, .readOnly)
            if on > (best?.area ?? -1) { best = (instance, on) }
        }
        guard let best, let mask = try? result.generateScaledMaskForImage(forInstances: [best.instance], from: handler) else { return nil }
        return CIImage(cvPixelBuffer: mask)
    }

    /// The person's matte for a frame (white = person), at the frame's size.
    func matte(_ frame: CIImage) -> CIImage? {
        let origin = frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
        guard let cg = GPU.context.createCGImage(origin, from: origin.extent) else { return nil }
        if onlyBiggest, let only = Self.biggestPersonMask(cg) {
            return only.transformed(by: CGAffineTransform(translationX: frame.extent.minX, y: frame.extent.minY))
        }
        try? sequence.perform([request], on: cg)
        guard let mask = request.results?.first?.pixelBuffer else { return nil }
        let m = CIImage(cvPixelBuffer: mask)
        return m.transformed(by: CGAffineTransform(scaleX: frame.extent.width / m.extent.width, y: frame.extent.height / m.extent.height))
            .transformed(by: CGAffineTransform(translationX: frame.extent.minX, y: frame.extent.minY))
    }

    /// Colour | matte, each fitted to 360×640.
    func pack(_ frame: CIImage) -> CVPixelBuffer? {
        guard let matte = matte(frame) else { return nil }
        let size = Self.half
        func fit(_ image: CIImage) -> CIImage {
            let scale = max(size.width / image.extent.width, size.height / image.extent.height)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.minX - (scaled.extent.width - size.width) / 2,
                                                            y: -scaled.extent.minY - (scaled.extent.height - size.height) / 2))
                .cropped(to: CGRect(origin: .zero, size: size))
        }
        let packed = fit(matte).transformed(by: CGAffineTransform(translationX: size.width, y: 0)).composited(over: fit(frame))
        guard let buffer = makeBuffer(width: Int(size.width * 2), height: Int(size.height)) else { return nil }
        GPU.context.render(packed, to: buffer)
        return buffer
    }

    /// The cut-out from a packed frame, transparent around the person.
    static func unpack(_ buffer: CVPixelBuffer) -> CIImage {
        let image = CIImage(cvPixelBuffer: buffer)
        let w = image.extent.width / 2
        let colour = image.cropped(to: CGRect(x: 0, y: 0, width: w, height: image.extent.height))
        let matte = image.cropped(to: CGRect(x: w, y: 0, width: w, height: image.extent.height))
            .transformed(by: CGAffineTransform(translationX: -w, y: 0))
        return colour.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: matte])
    }

    /// How a live cut-out sits in its own frame, for the booth's named guidance: the share of the frame that is
    /// person, and whether they lean to one side (from the matte's average over each half).
    static func framing(of cut: CIImage) -> FramingHint.Framing {
        let e = cut.extent
        guard !e.isInfinite, e.width >= 2, e.height >= 2 else { return .init(coverage: 0, balance: 0) }
        func alpha(_ rect: CGRect) -> Double {
            let average = cut.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
            var pixel = [Float](repeating: 0, count: 4)
            GPU.context.render(average, toBitmap: &pixel, rowBytes: 16, bounds: average.extent.isInfinite ? CGRect(x: rect.minX, y: rect.minY, width: 1, height: 1) : average.extent,
                               format: .RGBAf, colorSpace: nil)
            return Double(pixel[3])
        }
        let left = alpha(CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height))
        let right = alpha(CGRect(x: e.midX, y: e.minY, width: e.width / 2, height: e.height))
        let total = left + right
        return .init(coverage: total / 2, balance: total > 0 ? (right - left) / total : 0)
    }

    /// A full-resolution cut-out as PNG with alpha, for the shutter still.
    func stillCutout(_ jpeg: Data) -> Data? {
        guard let image = UIImage(data: jpeg), let cg = image.cgImage else { return nil }
        var source = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(image.imageOrientation))
        source = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        var mask: CIImage?
        if onlyBiggest, let upright = GPU.context.createCGImage(source, from: source.extent) { mask = Self.biggestPersonMask(upright) }
        guard let mask = mask ?? Matting.person(source) else { return nil }
        let cut = source.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
        return GPU.context.pngRepresentation(of: cut, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    private func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool == nil {
            let attributes: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                             kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                                             kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        var buffer: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        return buffer
    }
}

/// The host's compositor (§6): everyone's cut-out placed by SceneLayout over the theme background. The same code
/// draws the live preview from low-res cut-outs and the final shot from full-res stills.
enum GroupCompositor {
    /// The average colour of a cut-out's middle (where the face usually is), for colour matching between phones.
    static func faceAverage(_ cut: CIImage) -> ColourMatch.RGB? {
        let e = cut.extent
        let region = CGRect(x: e.midX - e.width * 0.15, y: e.minY + e.height * 0.55, width: e.width * 0.3, height: e.height * 0.25)
        guard let avg = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: cut, kCIInputExtentKey: CIVector(cgRect: region)])?.outputImage
        else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        GPU.context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        guard px[3] > 10 else { return nil }
        return ColourMatch.RGB(r: Double(px[0]) / 255, g: Double(px[1]) / 255, b: Double(px[2]) / 255)
    }

    static func compose(_ cutouts: [(id: UUID, image: CIImage)], placements: [SceneLayout.Placement], background: CIImage,
                        size: CGSize, speaking: Set<UUID> = [], glow: CIColor = CIColor(red: 1, green: 0.94, blue: 0.47)) -> CIImage {
        var canvas = background.cropped(to: CGRect(origin: .zero, size: size))
        // Colour and exposure matched between phones so nobody looks pasted in (§6).
        var averages: [UUID: ColourMatch.RGB] = [:]
        for c in cutouts { averages[c.id] = faceAverage(c.image) }
        let gains = ColourMatch.gains(faceAverages: averages)
        let byId = Dictionary(uniqueKeysWithValues: cutouts.map { c -> (UUID, CIImage) in
            guard let g = gains[c.id] else { return (c.id, c.image) }
            return (c.id, c.image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(g.r), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(g.g), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(g.b), w: 0),
            ]))
        })
        for place in placements.sorted(by: { $0.z < $1.z }) {
            guard var cut = byId[place.id] else { continue }
            if speaking.contains(place.id) {
                // A soft glow around whoever is speaking (§5).
                let halo = CIImage(color: glow).cropped(to: cut.extent)
                    .applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: cut])
                    .clampedToExtent().applyingGaussianBlur(sigma: 14).cropped(to: cut.extent.insetBy(dx: -30, dy: -30))
                cut = cut.composited(over: halo)
            }
            let scale = place.scale * size.height
            let scaled = cut.transformed(by: CGAffineTransform(translationX: -cut.extent.minX, y: -cut.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let x = place.centerX * size.width - scaled.extent.width / 2
            let y = (1 - place.bottomY) * size.height // Core Image's origin is bottom-left
            canvas = scaled.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: canvas)
        }
        return canvas.cropped(to: CGRect(origin: .zero, size: size))
    }

    static func background(_ pack: ThemePack, size: CGSize) -> CIImage {
        let stops = pack.backgroundStops.map { CIColor(color: UIColor($0)) }
        return CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: size.height), "inputColor0": stops.first ?? .white,
            "inputPoint1": CIVector(x: 0, y: 0), "inputColor1": stops.last ?? .white,
        ])?.outputImage?.cropped(to: CGRect(origin: .zero, size: size)) ?? CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
    }
}
