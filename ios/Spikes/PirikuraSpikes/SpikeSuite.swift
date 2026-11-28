import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import Observation
import UIKit
import Vision
import VideoToolbox

/// The single-phone spikes from the spec (section 11, step 3):
/// 1. live cut-out: front camera + Vision person segmentation per frame (fast and balanced), plus TrueDepth depth rate;
/// 2. host compositing: six cut-outs scaled, colour-matched, ordered and grounded over a background at 1080×1920;
/// 3. stream encoding: colour + matte packed into one 720×640 frame, H.264 and HEVC, real-time settings;
/// 4. the Metal glass fallback: blurred, refracted backdrop with a specular edge, per frame.
@MainActor @Observable
final class SpikeSuite {
    var report = "starting…"
    var preview: CGImage?

    private let camera = SpikeCamera()
    private let context: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.cacheIntermediates: false, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        }
        return CIContext()
    }()
    private var lines: [String] = []

    private func log(_ line: String) {
        lines.append(line)
        report = lines.joined(separator: "\n")
        print("SPIKE " + line)
    }

    func run() async {
        log("device \(Self.model()) iOS \(UIDevice.current.systemVersion) thermal \(Self.thermal())")
        guard await AVCaptureDevice.requestAccess(for: .video) else { log("camera denied"); log("done"); return }
        let setup = camera.start()
        log("camera \(setup)")
        try? await Task.sleep(for: .seconds(2))

        for quality in [VNGeneratePersonSegmentationRequest.QualityLevel.fast, .balanced] {
            camera.segmentation(quality)
            try? await Task.sleep(for: .seconds(8))
            let stats = camera.takeStats()
            log("cutout \(quality == .fast ? "fast" : "balanced"): \(stats)")
        }
        camera.segmentation(.fast)
        try? await Task.sleep(for: .seconds(1))
        log("depth frames/s: \(camera.depthRate())")

        guard let sample = camera.latestCutout() else { log("no cut-out captured"); log("done"); return }
        log("cutout size \(Int(sample.color.extent.width))×\(Int(sample.color.extent.height))")

        log(composite(sample))
        log(encode(sample, codec: kCMVideoCodecType_H264, name: "h264"))
        log(encode(sample, codec: kCMVideoCodecType_HEVC, name: "hevc"))
        log(glass(sample))
        log("thermal after \(Self.thermal())")
        camera.stop()
        log("done")
    }

    // MARK: 2. Six-person host composite

    private func scene(_ cut: SpikeCamera.Cutout, frame: Int) -> CIImage {
        let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        // Theme background: a vertical gradient with a floor band.
        let gradient = CIFilter.linearGradient()
        gradient.point0 = CGPoint(x: 0, y: 1920); gradient.color0 = CIColor(red: 1, green: 0.78, blue: 0.9)
        gradient.point1 = CGPoint(x: 0, y: 0); gradient.color1 = CIColor(red: 0.62, green: 0.82, blue: 1)
        var image = gradient.outputImage!.cropped(to: canvas)
        let person = cut.color.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: cut.matte])
        let floor: CGFloat = 260
        // Back row first (smaller, higher), front row last: the compositing order the host would take from depth.
        let slots: [(x: CGFloat, scale: CGFloat, warm: CGFloat)] = [
            (0.18, 0.80, 0.04), (0.50, 0.80, -0.03), (0.82, 0.80, 0.02),
            (0.25, 1.00, -0.05), (0.55, 1.00, 0.05), (0.85, 1.00, 0.0),
        ]
        let headHeight = cut.color.extent.height
        for (index, slot) in slots.enumerated() {
            let wobble = CGFloat(sin(Double(frame + index * 7) / 9)) * 6
            let scale = 1100 / headHeight * slot.scale * 0.6
            let width = cut.color.extent.width * scale
            let rowLift: CGFloat = slot.scale < 1 ? 220 : 0
            let transform = CGAffineTransform(translationX: -cut.color.extent.minX, y: -cut.color.extent.minY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: canvas.width * slot.x - width / 2 + wobble, y: floor + rowLift))
            // Colour match: a per-person white-balance and exposure nudge.
            let matched = person.transformed(by: transform).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + slot.warm, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 - slot.warm, w: 0),
            ]).applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: slot.warm * 2])
            image = matched.composited(over: image)
        }
        return image.cropped(to: canvas)
    }

    private func composite(_ cut: SpikeCamera.Cutout) -> String {
        var target: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1080, 1920, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &target)
        guard let target else { return "composite: no buffer" }
        var times: [Double] = []
        for frame in 0..<240 {
            let start = CACurrentMediaTime()
            context.render(scene(cut, frame: frame), to: target)
            times.append((CACurrentMediaTime() - start) * 1000)
        }
        if let shot = context.createCGImage(scene(cut, frame: 0), from: CGRect(x: 0, y: 0, width: 1080, height: 1920)) { preview = shot }
        return "composite 6 @1080×1920: \(Stats(times))"
    }

    // MARK: 3. Encoding colour + matte

    private func packed(_ cut: SpikeCamera.Cutout) -> CVPixelBuffer? {
        // Colour on the left, matte on the right, each 360×640.
        let size = CGSize(width: 360, height: 640)
        func fit(_ image: CIImage) -> CIImage {
            let scale = max(size.width / image.extent.width, size.height / image.extent.height)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.minX - (scaled.extent.width - size.width) / 2,
                                                            y: -scaled.extent.minY - (scaled.extent.height - size.height) / 2))
                .cropped(to: CGRect(origin: .zero, size: size))
        }
        let frame = fit(cut.matte).transformed(by: CGAffineTransform(translationX: 360, y: 0)).composited(over: fit(cut.color))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 720, 640, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        context.render(frame, to: buffer)
        return buffer
    }

    private func encode(_ cut: SpikeCamera.Cutout, codec: CMVideoCodecType, name: String) -> String {
        guard let buffer = packed(cut) else { return "\(name): no buffer" }
        let box = EncodeBox()
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(allocator: nil, width: 720, height: 640, codecType: codec, encoderSpecification: [
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        guard status == noErr, let session else { return "\(name): session \(status)" }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: 1_000_000 as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: 60 as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: 30 as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(session)
        for index in 0..<180 {
            let submitted = CACurrentMediaTime()
            let time = CMTime(value: CMTimeValue(index), timescale: 30)
            VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: time, duration: CMTime(value: 1, timescale: 30),
                                            frameProperties: nil, infoFlagsOut: nil) { status, _, sample in
                guard status == noErr, let sample else { return }
                box.add(latency: (CACurrentMediaTime() - submitted) * 1000, bytes: CMSampleBufferGetTotalSampleSize(sample))
            }
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: time)
        }
        VTCompressionSessionInvalidate(session)
        // A still test frame is far easier than live video, so the bitrate here is a floor, not an estimate.
        return "\(name) 720×640 encode latency: \(Stats(box.latencies)) avg frame \(box.bytes / max(1, box.latencies.count)) B"
    }

    // MARK: 4. Metal glass fallback

    private func glass(_ cut: SpikeCamera.Cutout) -> String {
        let backdrop = scene(cut, frame: 0)
        let panel = CGRect(x: 140, y: 1500, width: 800, height: 260)
        var times: [Double] = []
        var output: CIImage = backdrop
        for _ in 0..<120 {
            let start = CACurrentMediaTime()
            output = GlassFallback.render(backdrop: backdrop, panel: panel, tint: CIColor(red: 1, green: 1, blue: 1, alpha: 0.12))
            _ = context.createCGImage(output, from: panel)
            times.append((CACurrentMediaTime() - start) * 1000)
        }
        if let shot = context.createCGImage(output, from: backdrop.extent) { preview = shot }
        return "glass fallback 800×260 panel: \(Stats(times))"
    }

    // MARK: Helpers

    static func model() -> String {
        var info = utsname(); uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

final class EncodeBox: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var latencies: [Double] = []
    private(set) var bytes = 0
    func add(latency: Double, bytes: Int) { lock.lock(); latencies.append(latency); self.bytes += bytes; lock.unlock() }
}

struct Stats: CustomStringConvertible {
    let values: [Double]
    init(_ values: [Double]) { self.values = values.sorted() }
    func pct(_ p: Double) -> Double { values.isEmpty ? .nan : values[min(values.count - 1, Int(Double(values.count) * p))] }
    var description: String {
        guard !values.isEmpty else { return "no samples" }
        let mean = values.reduce(0, +) / Double(values.count)
        return String(format: "n=%d mean %.1f ms p50 %.1f p95 %.1f max %.1f", values.count, mean, pct(0.5), pct(0.95), values.last!)
    }
}

/// The look of Liquid Glass drawn with Core Image on Metal: blur the backdrop, bend it towards the edges,
/// tint it, and add a specular rim. `StudioPanel` would use this where `glassEffect` is unavailable.
enum GlassFallback {
    static func render(backdrop: CIImage, panel: CGRect, tint: CIColor) -> CIImage {
        let region = backdrop.clampedToExtent().cropped(to: panel.insetBy(dx: -60, dy: -60))
        let blurred = region.applyingGaussianBlur(sigma: 18)
        let bent = blurred.applyingFilter("CIBumpDistortion", parameters: [
            kCIInputCenterKey: CIVector(x: panel.midX, y: panel.midY),
            kCIInputRadiusKey: max(panel.width, panel.height) * 0.6,
            kCIInputScaleKey: -0.18,
        ])
        let tinted = CIImage(color: tint).cropped(to: panel).composited(over: bent.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1.25, kCIInputBrightnessKey: 0.04]))
        let shine = CIFilter.linearGradient()
        shine.point0 = CGPoint(x: panel.minX, y: panel.maxY); shine.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 0.35)
        shine.point1 = CGPoint(x: panel.minX, y: panel.maxY - 40); shine.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        let lit = shine.outputImage!.cropped(to: panel).composited(over: tinted)
        let mask = CIImage(color: .white).cropped(to: panel)
        let rounded = roundedMask(panel, radius: panel.height / 2)
        return lit.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: backdrop, kCIInputMaskImageKey: rounded ?? mask])
    }

    private static func roundedMask(_ rect: CGRect, radius: CGFloat) -> CIImage? {
        let generator = CIFilter.roundedRectangleGenerator()
        generator.extent = rect
        generator.radius = Float(radius)
        generator.color = .white
        return generator.outputImage
    }
}
