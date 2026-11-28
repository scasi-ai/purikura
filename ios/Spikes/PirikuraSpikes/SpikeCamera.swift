import AVFoundation
import CoreImage
import SwiftUI
import Vision

/// Front camera at 1280×720 / 30 fps with person segmentation on every delivered frame, and TrueDepth depth
/// counted separately. Frames that arrive while segmentation is still busy are dropped, so the processed rate
/// is the real cut-out rate this phone can sustain.
final class SpikeCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureDepthDataOutputDelegate, @unchecked Sendable {
    struct Cutout { let color: CIImage; let matte: CIImage }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "spike.camera")
    private let depthQueue = DispatchQueue(label: "spike.depth")
    private let lock = NSLock()
    private let request = VNGeneratePersonSegmentationRequest()
    private let sequence = VNSequenceRequestHandler()
    private var segmentTimes: [Double] = []
    private var processed = 0
    private var dropped = 0
    private var windowStart = CACurrentMediaTime()
    private var depthFrames = 0
    private var depthStart = CACurrentMediaTime()
    private var latest: Cutout?

    func start() -> String {
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720
        let device = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        guard let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            session.commitConfiguration(); return "no front camera"
        }
        session.addInput(input)
        let video = AVCaptureVideoDataOutput()
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        video.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(video) { session.addOutput(video) }
        var depthNote = "no depth"
        if device.deviceType == .builtInTrueDepthCamera {
            let depth = AVCaptureDepthDataOutput()
            depth.isFilteringEnabled = true
            depth.alwaysDiscardsLateDepthData = true
            if session.canAddOutput(depth) {
                session.addOutput(depth)
                depth.setDelegate(self, callbackQueue: depthQueue)
                depthNote = "TrueDepth depth on"
            }
        }
        if let connection = video.connection(with: .video), connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        try? device.lockForConfiguration()
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        device.unlockForConfiguration()
        session.commitConfiguration()
        queue.async { self.session.startRunning() }
        return "\(device.localizedName), \(depthNote)"
    }

    func stop() { queue.async { self.session.stopRunning() } }

    func segmentation(_ quality: VNGeneratePersonSegmentationRequest.QualityLevel) {
        queue.async {
            self.request.qualityLevel = quality
            self.request.outputPixelFormat = kCVPixelFormatType_OneComponent8
            self.lock.lock()
            self.segmentTimes = []; self.processed = 0; self.dropped = 0; self.windowStart = CACurrentMediaTime()
            self.lock.unlock()
        }
    }

    func takeStats() -> String {
        lock.lock(); defer { lock.unlock() }
        let elapsed = CACurrentMediaTime() - windowStart
        let matte = latest.map { "\(Int($0.matte.extent.width))×\(Int($0.matte.extent.height))" } ?? "-"
        return String(format: "%.1f cut-outs/s, %d dropped, segmentation %@, matte %@", Double(processed) / elapsed, dropped,
                      Stats(segmentTimes).description, matte)
    }

    func depthRate() -> String {
        depthQueue.sync {
            let rate = Double(depthFrames) / max(0.001, CACurrentMediaTime() - depthStart)
            return String(format: "%.1f", rate)
        }
    }

    func latestCutout() -> Cutout? { lock.lock(); defer { lock.unlock() }; return latest }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let start = CACurrentMediaTime()
        do { try sequence.perform([request], on: pixels, orientation: .up) } catch { return }
        let elapsed = (CACurrentMediaTime() - start) * 1000
        guard let mask = request.results?.first?.pixelBuffer else { return }
        let color = CIImage(cvPixelBuffer: pixels)
        var matte = CIImage(cvPixelBuffer: mask)
        matte = matte.transformed(by: CGAffineTransform(scaleX: color.extent.width / matte.extent.width,
                                                        y: color.extent.height / matte.extent.height))
        // Copy the frame so the capture pool can recycle its buffer.
        let held = Cutout(color: color.cropped(to: color.extent).insertingIntermediate(cache: true), matte: matte)
        lock.lock()
        segmentTimes.append(elapsed); processed += 1; latest = held
        lock.unlock()
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        lock.lock(); dropped += 1; lock.unlock()
    }

    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData, timestamp: CMTime, connection: AVCaptureConnection) {
        if depthFrames == 0 { depthStart = CACurrentMediaTime() }
        depthFrames += 1
    }
}

/// Real Liquid Glass (iOS 26) beside the label for the Metal-drawn fallback, which the suite bakes into the preview.
struct GlassSample: View {
    let label: String
    let metal: Bool

    var body: some View {
        let text = Text(label).font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 10)
        if !metal, #available(iOS 26.0, *) {
            text.glassEffect(.regular, in: Capsule())
        } else {
            text.foregroundStyle(.white).background(.black.opacity(0.35), in: Capsule())
        }
    }
}
