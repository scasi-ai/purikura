import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import PirikuraCore

/// Front + back together (boards §7.3 "Front + back"): what the back camera sees, full frame, with you from the front
/// camera in a rounded inset, in one shot. Runs its own AVCaptureMultiCamSession while it's on, in place of the
/// single-camera engine. Only offered where `AVCaptureMultiCamSession.isMultiCamSupported`.
final class DualCameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "Pirikura.DualCamera", qos: .userInitiated)
    private let session = AVCaptureMultiCamSession()
    private let frontOutput = AVCaptureVideoDataOutput()
    private let backOutput = AVCaptureVideoDataOutput()
    private var front: CIImage?
    private var composite: CIImage?
    private var lastSink = CFAbsoluteTime.zero
    private var lastTap = CFAbsoluteTime.zero
    private var look = LookRecipe()
    private var beauty: BeautySettings?
    private var faces: [Beauty.Face] = []
    private var faceTick = 0
    private var faceSet: FaceStickerSet?
    private var frameTap: (@Sendable (CIImage) -> Void)?
    /// Set before `start()`; frames go to the GPU preview.
    var frameSink: (@Sendable (CIImage) -> Void)?

    static var isSupported: Bool { AVCaptureMultiCamSession.isMultiCamSupported }

    func setLook(_ value: LookRecipe) { queue.async { self.look = value } }
    func setBeauty(_ value: BeautySettings?) { queue.async { self.beauty = value } }
    func setFaceSet(_ value: FaceStickerSet?) { queue.async { self.faceSet = value } }
    func setFrameTap(_ tap: (@Sendable (CIImage) -> Void)?) { queue.async { self.frameTap = tap } }

    func start() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    self.session.startRunning()
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                if self.session.isRunning { self.session.stopRunning() }
                self.frameSink = nil
                self.frameTap = nil
                done.resume()
            }
        }
    }

    /// The latest composite as a JPEG, the moment the shutter fires.
    func snapshot() async throws -> Data {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
            queue.async {
                guard let composite = self.composite, let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let jpeg = GPU.context.jpegRepresentation(of: composite, colorSpace: space, options: [
                          kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92,
                      ])
                else { done.resume(throwing: CameraFailure.unavailable); return }
                done.resume(returning: jpeg)
            }
        }
    }

    private func configure() throws {
        guard Self.isSupported,
              let frontDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let backDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        else { throw CameraFailure.unavailable }
        session.beginConfiguration()
        let pairs: [(AVCaptureDevice, AVCaptureVideoDataOutput)] = [(frontDevice, frontOutput), (backDevice, backOutput)]
        for (device, output) in pairs {
            Self.chooseMultiCamFormat(device)
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration()
                throw CameraFailure.unavailable
            }
            session.addInputWithNoConnections(input)
            session.addOutputWithNoConnections(output)
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: queue)
            guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: device.position).first
            else { session.commitConfiguration(); throw CameraFailure.unavailable }
            let connection = AVCaptureConnection(inputPorts: [port], output: output)
            guard session.canAddConnection(connection) else { session.commitConfiguration(); throw CameraFailure.unavailable }
            session.addConnection(connection)
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = device.position == .front
            }
        }
        session.commitConfiguration()
        // Two cameras at once must fit the phone's camera hardware budget.
        guard session.hardwareCost <= 1 else { throw CameraFailure.unavailable }
    }

    /// The largest multi-cam format up to 1920 on the long side, so both cameras fit the budget.
    private static func chooseMultiCamFormat(_ device: AVCaptureDevice) {
        let formats = device.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return format.isMultiCamSupported && max(size.width, size.height) <= 1920
        }
        guard let best = formats.max(by: { a, b in
            let x = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let y = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
            return Int(x.width) * Int(x.height) < Int(y.width) * Int(y.height)
        }), (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = best
        device.unlockForConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let isFront = output === frontOutput
        let image = Self.upright(CIImage(cvPixelBuffer: pixels), front: isFront, mirrored: connection.isVideoMirrored)
        if isFront {
            let scale = min(1, 720 / max(image.extent.width, image.extent.height))
            var you = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let beauty {
                let v = beauty.resolved
                if v.skin > 0 || v.eyes > 0 || v.face > 0 {
                    faceTick += 1
                    if faceTick % 3 == 0 || faces.isEmpty { faces = Beauty.faces(in: you) }
                } else {
                    faces = []
                }
                you = Beauty.apply(you, beauty, faces: faces)
            }
            if let faceSet { you = FaceStickers.overlayLive(faceSet, on: you) }
            front = you
            let now = CFAbsoluteTimeGetCurrent()
            if let frameTap, now - lastTap > 0.066 { lastTap = now; frameTap(you) }
            return
        }
        guard let front else { return }
        let scale = min(1, 1440 / max(image.extent.width, image.extent.height))
        let scene = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let made = BoothFilters.apply(look, to: Self.compose(back: scene, front: front)).cropped(to: scene.extent)
        composite = made
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastSink > 0.03 { lastSink = now; frameSink?(made) }
    }

    /// Turns a buffer upright if the connection didn't, keeping the front camera mirrored like a selfie.
    private static func upright(_ frame: CIImage, front: Bool, mirrored: Bool) -> CIImage {
        guard frame.extent.width > frame.extent.height else {
            return frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
        }
        var image = mirrored ? frame.oriented(.upMirrored) : frame
        image = image.oriented(front ? .left : .right)
        if front { image = image.oriented(.upMirrored) }
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    /// The back camera full frame; you in a white-edged rounded inset, lower right (as on the board).
    static func compose(back: CIImage, front: CIImage) -> CIImage {
        let extent = back.extent
        let width = extent.width * 0.4
        let height = width * 4 / 3
        let target = CGRect(x: extent.maxX - width - extent.width * 0.04, y: extent.minY + extent.height * 0.18, width: width, height: height)
        let scale = max(width / front.extent.width, height / front.extent.height)
        let scaled = front.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let placed = scaled.transformed(by: CGAffineTransform(translationX: target.midX - scaled.extent.midX, y: target.midY - scaled.extent.midY))
            .cropped(to: target)
        let radius = width * 0.09
        let edge = width * 0.025
        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = target
        shape.radius = Float(radius)
        shape.color = .white
        let border = CIFilter.roundedRectangleGenerator()
        border.extent = target.insetBy(dx: -edge, dy: -edge)
        border.radius = Float(radius + edge)
        border.color = .white
        guard let mask = shape.outputImage, let frame = border.outputImage else { return back }
        let inset = placed.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask,
        ])
        return inset.composited(over: frame.composited(over: back)).cropped(to: extent)
    }
}
