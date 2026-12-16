import AVFoundation
import CoreImage
import ImageIO
import Observation
import PirikuraCore
import SwiftUI
import UIKit

enum CameraFailure: Error {
    case denied, unavailable, busy, invalidPhoto, timedOut
}

struct TimedPhoto: Sendable {
    var data: Data
    let hostMilliseconds: Double?
    /// The Live Photo moment (about 1.5 s either side of the shot), when Live Photo was on.
    var liveMovie: URL? = nil
    /// The ultra-wide constituent of a spatial capture (paired with `data` from the wide lens).
    var ultraWide: Data? = nil
    /// A stereo-pair HEIC for Apple Vision Pro, when Spatial was on and the phone was held sideways.
    var spatial: Data? = nil
}

@Observable @MainActor
final class CameraController {
    private let engine = CameraEngine()
    private(set) var preview: CGImage?
    /// Debug builds: requested and applied rotation and the phone's physical orientation, for device tests.
    private(set) var diagnostics = ""

    private(set) var isReady = false
    private(set) var isDenied = false
    var position: AVCaptureDevice.Position = .front
    /// Zoom as people read it: 0.5× ultra-wide, 1× wide, 2×/3×/4×/5× telephoto, as this phone's lenses allow.
    private(set) var zoom: CGFloat = 1
    private(set) var zoomPresets: [CGFloat] = [1]
    private(set) var hasFlash = false
    private(set) var centerStageAvailable = false
    /// This side's camera can deliver depth with each photo (dual-lens back cameras, TrueDepth front).
    private(set) var depthAvailable = false
    var flashOn = false
    /// Portrait: background blur by aperture and a Portrait Lighting look, live and on the still.
    var portrait = PortraitSettings() { didSet { engine.setPortrait(portrait) } }
    /// Live Photo per shot, where the photo pipeline supports it on this camera.
    private(set) var livePhotoAvailable = false
    var livePhotoOn = UserDefaults.standard.bool(forKey: "pk.camera.livePhoto") {
        didSet { UserDefaults.standard.set(livePhotoOn, forKey: "pk.camera.livePhoto"); engine.setLivePhoto(livePhotoOn) }
    }
    /// The movie that went with the last photo taken, if Live Photo was on.
    private(set) var lastLiveMovie: URL?
    /// Smart HDR and Deep Fusion: the photo pipeline's best processing for each shot, where this camera's format
    /// supports it. On by default; off is quicker between shots. Remembered.
    private(set) var smartHDRAvailable = false
    var smartHDROn = UserDefaults.standard.object(forKey: "pk.camera.smartHDR") as? Bool ?? true {
        didSet { UserDefaults.standard.set(smartHDROn, forKey: "pk.camera.smartHDR"); engine.setSmartHDR(smartHDROn) }
    }
    /// Low-light boost switches itself on in the dark where this camera supports it (no control needed).
    private(set) var lowLightBoostAvailable = false
    /// Motion: a one-second slow-motion moment right after each shot, where this camera films at 120 fps or more.
    private(set) var slowMotionAvailable = false
    var motionOn = UserDefaults.standard.bool(forKey: "pk.camera.motion") {
        didSet { UserDefaults.standard.set(motionOn, forKey: "pk.camera.motion") }
    }
    /// True while the slow-motion moment is filming.
    private(set) var recordingMotion = false

    /// The slow-motion moment after a shot (a file in the temporary folder), or nil where it couldn't be made.
    func recordMotion() async -> URL? {
        guard isReady, motionOn, slowMotionAvailable, !dualOn, !spatialOn else { return nil }
        recordingMotion = true
        defer { recordingMotion = false }
        return try? await engine.makeSlowMotion()
    }
    /// Spatial photos: the back wide and ultra-wide lenses as a stereo pair, on phones that shoot spatial.
    private(set) var spatialAvailable = false
    var spatialOn = false {
        didSet {
            engine.setSpatial(spatialOn)
            if spatialOn { portrait.on = false; setZoom(1) }
        }
    }
    /// The stereo HEIC that went with the last photo, if Spatial was on and the phone was sideways.
    private(set) var lastSpatial: Data?
    /// Spatial needs the lenses side by side: the phone held sideways.
    var spatialNeedsLandscape: Bool {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return !(scene?.effectiveGeometry.interfaceOrientation.isLandscape ?? false)
    }
    /// Photographic Style: tone and warmth set into every shot, before filters and beauty. Remembered.
    var photoStyle = PhotoStyle(rawValue: UserDefaults.standard.string(forKey: "pk.camera.photoStyle") ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(photoStyle.rawValue, forKey: "pk.camera.photoStyle"); engine.setStyle(photoStyle) }
    }
    /// GPU preview: frames go straight from the capture queue to a Metal view.
    let previewRenderer = PreviewRenderer()
    /// Camera Control / hardware filter picker (iOS 18): choices shown on the button's overlay.
    var filterChoices: [(id: String?, title: String)] = []
    var filterPicked: ((String?) -> Void)?
    var faceSet: FaceStickerSet? { didSet { engine.setFaceSet(faceSet); dual?.setFaceSet(faceSet) } }
    /// Face paint and hair colour on the live preview (stills get them at full resolution after capture).
    var faceColours = FaceColours() { didSet { engine.setColours(faceColours) } }
    /// Beauty for the live preview (stills get the full treatment after capture).
    var beauty: BeautySettings? { didSet { engine.setBeauty(beauty); dual?.setBeauty(beauty) } }
    /// Live frames (beauty and effects applied) for Shoot Together's cut-out stream, about 15 a second.
    var frameTap: (@Sendable (CIImage) -> Void)? { didSet { engine.setFrameTap(frameTap); dual?.setFrameTap(frameTap) } }

    /// Front + back together (AVCaptureMultiCamSession), on phones and iPads that can run two cameras at once.
    let dualAvailable = DualCameraEngine.isSupported
    private(set) var dualOn = false
    private var dual: DualCameraEngine?
    private(set) var currentLook = LookRecipe()

    func setDual(_ on: Bool) async {
        guard on != dualOn, !on || dualAvailable else { return }
        isReady = false
        if on {
            await engine.stopAndWait()
            let multi = DualCameraEngine()
            multi.frameSink = { [previewRenderer] image in previewRenderer.submit(image) }
            multi.setLook(currentLook)
            multi.setBeauty(beauty)
            multi.setFaceSet(faceSet)
            multi.setFrameTap(frameTap)
            do {
                try await multi.start()
                dual = multi
                dualOn = true
                portrait.on = false
                isReady = true
            } catch {
                await multi.stop()
                await start()
            }
        } else {
            await dual?.stop()
            dual = nil
            dualOn = false
            await start()
        }
    }

    func start() async {
        // Already running: starting again would only reconfigure the session.
        guard !dualOn, !isReady else { return }
        let allowed = switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
        isDenied = !allowed
        guard allowed, !Task.isCancelled else { return }
        do {
            engine.frameSink = { [previewRenderer] image in previewRenderer.submit(image) }
            engine.filterTitles = filterChoices.map(\.title)
            engine.filterPicked = { [weak self] index in
                Task { @MainActor in
                    guard let self, self.filterChoices.indices.contains(index) else { return }
                    self.filterPicked?(self.filterChoices[index].id)
                }
            }
            engine.zoomChanged = { [weak self] display in Task { @MainActor in self?.zoom = display } }
            engine.styleChanged = { [weak self] style in
                Task { @MainActor in if self?.photoStyle != style { self?.photoStyle = style } }
            }
            engine.setStyle(photoStyle)
            engine.setLivePhoto(livePhotoOn)
            engine.setSmartHDR(smartHDROn)
            let info = try await engine.configure(position: position) { [weak self] frame in
                Task { @MainActor in
                    self?.preview = frame
                    #if DEBUG
                    if let self {
                        let physical = UIDevice.current.orientation.rawValue
                        self.diagnostics = self.engine.diagnostics + " device=\(physical)"
                    }
                    #endif
                }
            }
            zoomPresets = info.presets
            zoom = info.zoom
            hasFlash = info.flash
            centerStageAvailable = info.centerStage
            depthAvailable = info.depth
            livePhotoAvailable = info.livePhoto
            smartHDRAvailable = info.smartHDR
            lowLightBoostAvailable = info.lowLightBoost
            slowMotionAvailable = info.slowMotion
            spatialAvailable = info.spatial
            if !info.spatial, spatialOn { spatialOn = false }
            if !info.depth, portrait.on { portrait.on = false }
            isReady = true
        } catch {
            isReady = false
        }
    }

    /// Sets zoom in display terms (0.5×, 1×, 3×…), clamped to what the lenses allow.
    func setZoom(_ display: CGFloat) {
        engine.setZoom(display)
        zoom = display
    }

    /// Focus and exposure at a point in the upright preview (0…1 on both axes).
    func focus(at point: CGPoint) { engine.focus(at: point) }

    /// Brighter or darker, in EV stops (−2…+2), on top of auto exposure.
    private(set) var exposureBias: Float = 0
    func setExposure(_ bias: Float) { exposureBias = bias; engine.setExposure(bias) }

    /// The back camera's torch as a steady fill light.
    private(set) var torchOn = false
    var hasTorch: Bool { engine.hasTorch }
    func setTorch(_ on: Bool) { torchOn = on; engine.setTorch(on) }

    /// Keeps everyone in frame on the front camera of iPads and newer iPhones.
    var centerStage: Bool {
        get { AVCaptureDevice.isCenterStageEnabled }
        set {
            AVCaptureDevice.centerStageControlMode = .cooperative
            AVCaptureDevice.isCenterStageEnabled = newValue
        }
    }

    func toggle() async {
        guard !dualOn else { return }
        position = position == .front ? .back : .front
        isReady = false
        await start()
    }

    func look(_ value: LookRecipe) { currentLook = value; engine.setLook(value); dual?.setLook(value) }

    /// Rotates the preview and photos to match the app's own window, not how the phone is physically held.
    /// Following the device made the picture turn sideways whenever the phone tipped while the screen stayed upright.
    func matchInterface() {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        orientation(scene?.effectiveGeometry.interfaceOrientation ?? .portrait)
    }

    func orientation(_ interface: UIInterfaceOrientation) {
        let angle: CGFloat = switch interface {
        case .landscapeRight: position == .front ? 180 : 0
        case .landscapeLeft: position == .front ? 0 : 180
        case .portraitUpsideDown: 270
        default: 90
        }
        engine.rotate(angle)
    }

    func capture() async throws -> Data {
        try await captureTimed().data
    }

    static var clockMilliseconds: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds * 1000 }

    /// Front camera "flash": the screen turns white and bright for the moment of capture.
    var screenFlash: ((Bool) -> Void)?

    func captureTimed() async throws -> TimedPhoto {
        guard isReady else { throw CameraFailure.unavailable }
        lastLiveMovie = nil
        lastSpatial = nil
        lastBurst = []
        if let dual { return TimedPhoto(data: try await dual.snapshot(), hostMilliseconds: Self.clockMilliseconds) }
        let photo: TimedPhoto
        let burst = burstOn && !spatialOn
        var frames: [URL] = []
        if flashOn && position == .front, let screenFlash {
            screenFlash(true)
            defer { screenFlash(false) }
            try? await Task.sleep(for: .milliseconds(280)) // let the screen light the face and exposure settle
            photo = try await engine.takePhoto()
            if burst { frames = await burstFrames(flash: false) }
        } else {
            photo = try await engine.takePhoto(flash: flashOn && position == .back)
            if burst { frames = await burstFrames(flash: flashOn && position == .back) }
        }
        if burst, !frames.isEmpty {
            if let first = await BurstFiles.write(photo.data) { lastBurst = [first] + frames } else { BurstFiles.remove(frames) }
        }
        lastLiveMovie = photo.liveMovie
        lastSpatial = photo.spatial
        return photo
    }

    /// Burst: the shot, then `Self.burstCount - 1` quick frames after it, to pick the best from.
    static let burstCount = 5
    var burstOn = UserDefaults.standard.bool(forKey: "pk.camera.burst") {
        didSet { UserDefaults.standard.set(burstOn, forKey: "pk.camera.burst") }
    }
    /// The last shot's burst as JPEG files in the temporary folder (the shot first), empty when Burst was off.
    /// Whoever takes them deletes them (see `BurstFiles.remove`).
    private(set) var lastBurst: [URL] = []

    private func burstFrames(flash: Bool) async -> [URL] {
        await engine.takeBurst(count: Self.burstCount - 1, flash: flash)
    }

    func recordClip() async throws -> Data {
        guard isReady else { throw CameraFailure.unavailable }
        return try await engine.makeMovie()
    }

    func stop() {
        isReady = false
        preview = nil
        previewRenderer.clear()
        engine.stop()
        if let dual {
            self.dual = nil
            dualOn = false
            Task { await dual.stop() }
        }
    }
}

private final class CameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "Pirikura.Camera", qos: .userInitiated)
    /// Finished stills are developed (depth blur, lighting, style) off the camera queue so the preview keeps moving.
    private let developQueue = DispatchQueue(label: "Pirikura.Camera.Develop", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let stillOutput = AVCapturePhotoOutput()
    private let previewOutput = AVCaptureVideoDataOutput()
    private let context = GPU.context
    private var receiver: (@Sendable (CGImage) -> Void)?
    private var photo: PhotoDelegate?
    private var clip: VideoTake?
    private var selectedLook = LookRecipe()
    private var angle: CGFloat = 90
    private var lens: AVCaptureDevice.Position = .front
    private var lastFrame = CFAbsoluteTime.zero
    private var lastStill = CFAbsoluteTime.zero
    private var device: AVCaptureDevice?
    /// 0.5 when zoom factor 1 is the ultra-wide lens (virtual multi-camera devices), otherwise 1.
    private var zoomBase: CGFloat = 1
    private var faceSet: FaceStickerSet?
    private var controlsDelegate: AnyObject?
    var frameSink: (@Sendable (CIImage) -> Void)?
    var filterTitles: [String] = []
    var filterPicked: (@Sendable (Int) -> Void)?
    var zoomChanged: (@Sendable (CGFloat) -> Void)?
    /// A Photographic Style picked on Camera Control.
    var styleChanged: (@Sendable (PhotoStyle) -> Void)?

    struct LensInfo: Sendable {
        let presets: [CGFloat]
        let zoom: CGFloat
        let flash: Bool
        let centerStage: Bool
        let depth: Bool
        let livePhoto: Bool
        let spatial: Bool
        let smartHDR: Bool
        let lowLightBoost: Bool
        let slowMotion: Bool
    }

    /// The best lens system on this side: triple or dual-wide on the back (so 0.5× and telephoto work),
    /// TrueDepth on the front.
    private static func bestDevice(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInTrueDepthCamera, .builtInWideAngleCamera]
        for type in types {
            if let device = AVCaptureDevice.default(type, for: .video, position: position) { return device }
        }
        return nil
    }

    func setFaceSet(_ set: FaceStickerSet?) { queue.async { self.faceSet = set } }
    private var beauty: BeautySettings?
    func setBeauty(_ value: BeautySettings?) { queue.async { self.beauty = value } }
    private var frameTap: (@Sendable (CIImage) -> Void)?
    private var lastTap = CFAbsoluteTime.zero
    func setFrameTap(_ tap: (@Sendable (CIImage) -> Void)?) { queue.async { self.frameTap = tap } }

    private var smartHDR = true
    func setSmartHDR(_ on: Bool) { queue.async { self.smartHDR = on } }

    private var livePhoto = false
    func setLivePhoto(_ on: Bool) {
        queue.async {
            guard self.livePhoto != on else { return }
            self.livePhoto = on
            guard self.session.isRunning else { return }
            self.session.beginConfiguration()
            self.applyLivePhoto()
            self.session.commitConfiguration()
        }
    }

    private func applyLivePhoto() {
        let wanted = livePhoto && stillOutput.isLivePhotoCaptureSupported
        if stillOutput.isLivePhotoCaptureEnabled != wanted { stillOutput.isLivePhotoCaptureEnabled = wanted }
    }

    private var spatial = false
    private var spatialSupported = false
    func setSpatial(_ on: Bool) {
        queue.async {
            guard self.spatial != on else { return }
            self.spatial = on
            guard self.session.isRunning else { return }
            self.session.beginConfiguration()
            self.applySpatial()
            self.session.commitConfiguration()
        }
    }

    private func applySpatial() {
        let wanted = spatial && spatialSupported
        if stillOutput.isVirtualDeviceConstituentPhotoDeliveryEnabled != wanted {
            stillOutput.isVirtualDeviceConstituentPhotoDeliveryEnabled = wanted
        }
    }

    /// The wide and ultra-wide constituents of the back lens system, when they're there.
    private func stereoLenses() -> (wide: AVCaptureDevice, ultraWide: AVCaptureDevice)? {
        guard let device, lens == .back,
              let wide = device.constituentDevices.first(where: { $0.deviceType == .builtInWideAngleCamera }),
              let ultraWide = device.constituentDevices.first(where: { $0.deviceType == .builtInUltraWideCamera }) else { return nil }
        return (wide, ultraWide)
    }

    /// Phones that shoot spatial video (iPhone 15 Pro and later, iOS 18) have the two lenses lined up for stereo.
    private func canShootSpatial() -> Bool {
        guard stereoLenses() != nil, stillOutput.isVirtualDeviceConstituentPhotoDeliverySupported else { return false }
        guard #available(iOS 18.0, *),
              let dualWide = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) else { return false }
        return dualWide.formats.contains { $0.isSpatialVideoCaptureSupported }
    }

    private var colours = FaceColours()
    func setColours(_ value: FaceColours) { queue.async { self.colours = value } }

    private var style = PhotoStyle.standard
    /// Camera Control's Styles picker, kept in step when the style changes on screen.
    private var stylePicker: AnyObject?
    func setStyle(_ value: PhotoStyle) {
        queue.async {
            self.style = value
            if #available(iOS 18.0, *), let picker = self.stylePicker as? AVCaptureIndexPicker,
               let index = PhotoStyle.allCases.firstIndex(of: value), picker.selectedIndex != index {
                picker.selectedIndex = index
            }
        }
    }
    private var portrait = PortraitSettings()
    private var personMask: CIImage?
    private var maskTick = 0
    private var faces: [Beauty.Face] = []
    private var faceTick = 0
    func setPortrait(_ value: PortraitSettings) {
        queue.async {
            let switched = value.on != self.portrait.on
            self.portrait = value
            if !value.on { self.personMask = nil }
            if switched {
                self.session.beginConfiguration()
                self.applyDepthDelivery()
                self.session.commitConfiguration()
            }
        }
    }

    /// Depth costs a pipeline reconfiguration, so it is only switched on while Portrait is.
    private func applyDepthDelivery() {
        let wanted = portrait.on && stillOutput.isDepthDataDeliverySupported
        if stillOutput.isDepthDataDeliveryEnabled != wanted { stillOutput.isDepthDataDeliveryEnabled = wanted }
    }

    func setZoom(_ display: CGFloat) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let factor = display / self.zoomBase
            device.videoZoomFactor = min(max(factor, device.minAvailableVideoZoomFactor), min(device.maxAvailableVideoZoomFactor, 15 / self.zoomBase))
        }
    }

    func setExposure(_ bias: Float) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            device.setExposureTargetBias(min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias))
        }
    }

    var hasTorch: Bool { device?.hasTorch ?? false }

    func setTorch(_ on: Bool) {
        queue.async {
            guard let device = self.device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if on { try? device.setTorchModeOn(level: 0.6) } else { device.torchMode = .off }
        }
    }

    func focus(at point: CGPoint) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            // The sensor's coordinates are landscape; the preview is turned upright (and mirrored on the front).
            let sensor = self.angle == 90 || self.angle == 270
                ? CGPoint(x: point.y, y: self.lens == .front ? point.x : 1 - point.x)
                : CGPoint(x: point.x, y: point.y)
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = sensor
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = sensor
                device.exposureMode = .continuousAutoExposure
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
        }
    }

    func configure(position: AVCaptureDevice.Position, receiver: @escaping @Sendable (CGImage) -> Void) async throws -> LensInfo {
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<LensInfo, Error>) in
            queue.async {
                do {
                    let info = try self.configureSession(position: position)
                    self.receiver = receiver
                    if !self.session.isRunning { self.session.startRunning() }
                    completion.resume(returning: info)
                } catch {
                    completion.resume(throwing: error)
                }
            }
        }
    }

    private func configureSession(position: AVCaptureDevice.Position) throws -> LensInfo {
        guard let device = Self.bestDevice(position) else { throw CameraFailure.unavailable }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        let previous = session.inputs
        previous.forEach { session.removeInput($0) }
        guard session.canAddInput(input) else {
            for prior in previous where session.canAddInput(prior) { session.addInput(prior) }
            throw CameraFailure.unavailable
        }
        session.addInput(input)
        if !session.outputs.contains(stillOutput), session.canAddOutput(stillOutput) { session.addOutput(stillOutput) }
        if !session.outputs.contains(previewOutput), session.canAddOutput(previewOutput) {
            previewOutput.alwaysDiscardsLateVideoFrames = true
            previewOutput.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(previewOutput)
        }
        lens = position
        self.device = device
        applyOrientation()
        guard session.outputs.contains(stillOutput) else { throw CameraFailure.unavailable }

        // Quality: let the photo pipeline use its best processing, and capture up to about 12 MP.
        stillOutput.maxPhotoQualityPrioritization = .quality
        if let largest = device.activeFormat.supportedMaxPhotoDimensions
            .filter({ Int64($0.width) * Int64($0.height) <= 12_600_000 })
            .max(by: { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }) {
            stillOutput.maxPhotoDimensions = largest
        }

        // Zoom presets from the real lens switch-over points of a virtual multi-camera device.
        let ultraWide = device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
        zoomBase = ultraWide ? 0.5 : 1
        var presets: [CGFloat] = ultraWide ? [0.5, 1] : [1]
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) * zoomBase }
        for value in switches where value > 1.01 && !presets.contains(where: { abs($0 - value) < 0.05 }) { presets.append(value) }
        // A 2× crop is always offered where the sensor allows it, front camera included.
        if device.maxAvailableVideoZoomFactor * zoomBase >= 2, !presets.contains(where: { abs($0 - 2) < 0.05 }) { presets.append(2) }
        if (try? device.lockForConfiguration()) != nil {
            // Start at 1× (on multi-camera devices zoom factor 1 is the ultra-wide).
            device.videoZoomFactor = min(max(1 / zoomBase, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            // Low-light boost: brighter preview and shots in the dark, switched on by the camera when it's needed.
            if device.isLowLightBoostSupported { device.automaticallyEnablesLowLightBoostWhenAvailable = true }
            device.unlockForConfiguration()
        }
        installCameraControls(device)
        applyDepthDelivery()
        applyLivePhoto()
        spatialSupported = canShootSpatial()
        applySpatial()
        return LensInfo(presets: presets.sorted(), zoom: 1,
                        flash: stillOutput.supportedFlashModes.contains(.on),
                        centerStage: position == .front && device.activeFormat.isCenterStageSupported,
                        depth: stillOutput.isDepthDataDeliverySupported,
                        livePhoto: stillOutput.isLivePhotoCaptureSupported,
                        spatial: spatialSupported,
                        smartHDR: device.activeFormat.isHighestPhotoQualitySupported,
                        lowLightBoost: device.isLowLightBoostSupported,
                        slowMotion: Self.slowMotionFormat(device) != nil)
    }

    /// iPhone Camera Control (iOS 18): the system zoom and exposure sliders, a Styles picker and a filter picker on
    /// the button's overlay.
    private func installCameraControls(_ device: AVCaptureDevice) {
        guard #available(iOS 18.0, *), session.supportsControls else { return }
        for control in session.controls { session.removeControl(control) }
        stylePicker = nil
        let zoom = AVCaptureSystemZoomSlider(device: device) { [weak self] factor in
            guard let self else { return }
            self.zoomChanged?(factor * self.zoomBase)
        }
        if session.canAddControl(zoom) { session.addControl(zoom) }
        // The system exposure slider sets the device's exposure bias itself.
        let exposure = AVCaptureSystemExposureBiasSlider(device: device)
        if session.canAddControl(exposure) { session.addControl(exposure) }
        let styles = AVCaptureIndexPicker(String(localized: "pk.camera.chip.styles"), symbolName: "circle.lefthalf.filled",
                                          localizedIndexTitles: PhotoStyle.allCases.map {
                                              String(localized: String.LocalizationValue("pk.camera.style." + $0.rawValue))
                                          })
        styles.selectedIndex = PhotoStyle.allCases.firstIndex(of: style) ?? 0
        styles.setActionQueue(queue) { [weak self] index in
            guard let self, PhotoStyle.allCases.indices.contains(index) else { return }
            let picked = PhotoStyle.allCases[index]
            self.style = picked
            self.styleChanged?(picked)
        }
        if session.canAddControl(styles) {
            session.addControl(styles)
            stylePicker = styles
        }
        if !filterTitles.isEmpty {
            let picker = AVCaptureIndexPicker(String(localized: "filters.title"), symbolName: "camera.filters",
                                              localizedIndexTitles: filterTitles)
            picker.setActionQueue(.main) { [weak self] index in self?.filterPicked?(index) }
            if session.canAddControl(picker) { session.addControl(picker) }
        }
        let delegate = CameraControlsDelegate()
        controlsDelegate = delegate
        session.setControlsDelegate(delegate, queue: queue)
    }

    func setLook(_ recipe: LookRecipe) { queue.async { self.selectedLook = recipe } }
    func rotate(_ angle: CGFloat) { queue.async { self.angle = angle; self.applyOrientation() } }

    /// Turns a preview frame upright for the app window (portrait unless the UI rotates). Some devices ignore
    /// `videoRotationAngle` on the video data output, which left the preview landscape; this rotates whatever
    /// the connection didn't, and keeps the front camera mirrored like a selfie.
    private(set) var diagnostics = ""

    /// What a finished still needs from the engine's state at the moment it was taken.
    struct Development: Sendable {
        let angle: CGFloat
        let front: Bool
        let portrait: PortraitSettings
        let style: PhotoStyle
        /// Horizontal fields of view of the wide and ultra-wide lenses, for a spatial pair.
        var stereoFOV: (wide: Float, ultraWide: Float)? = nil
    }

    private var development: Development {
        var recipe = Development(angle: angle, front: lens == .front, portrait: portrait, style: style)
        if spatial, let lenses = stereoLenses() {
            recipe.stereoFOV = (lenses.wide.activeFormat.videoFieldOfView, lenses.ultraWide.activeFormat.videoFieldOfView)
        }
        return recipe
    }

    /// The stereo HEIC for a spatial capture, held sideways. Which lens is the left eye depends on which way round.
    static func spatialPair(_ photo: TimedPhoto, _ recipe: Development) -> Data? {
        guard let ultraWide = photo.ultraWide, let fov = recipe.stereoFOV, recipe.angle == 0 || recipe.angle == 180 else { return nil }
        return SpatialPhoto.make(wide: photo.data, ultraWide: ultraWide, wideFOV: fov.wide, ultraWideFOV: fov.ultraWide,
                                 wideIsLeft: recipe.angle == 0)
    }

    /// Same rule as the preview for saved photos: apply any orientation tag, and if a portrait request still came
    /// back landscape, turn the pixels upright (front and back sensors turn opposite ways). Saved untagged.
    /// Portrait depth (from the photo's own depth map where it has one), lighting and Photographic Style go on here.
    static func develop(_ data: Data, _ recipe: Development) -> Data {
        let effects = recipe.portrait.on || recipe.style != .standard
        var image: CIImage
        var depthBlurred = false
        let wantsBlur = recipe.portrait.on && ![PortraitLighting.stage, .stageMono, .highKey].contains(recipe.portrait.lighting)
        if wantsBlur, let blurred = CameraLooks.depthBlur(data, aperture: recipe.portrait.aperture) {
            image = blurred
            depthBlurred = true
        } else {
            guard let tagged = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return data }
            image = tagged.transformed(by: CGAffineTransform(translationX: -tagged.extent.minX, y: -tagged.extent.minY))
        }
        let needsTurn = (recipe.angle == 90 || recipe.angle == 270) && image.extent.width > image.extent.height
        guard effects || needsTurn else { return data }
        if needsTurn {
            let turned = image.oriented(recipe.angle == 90 ? (recipe.front ? .left : .right) : (recipe.front ? .right : .left))
            image = turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
        }
        if recipe.style != .standard { image = CameraLooks.style(recipe.style, image).cropped(to: image.extent) }
        if recipe.portrait.on {
            image = CameraLooks.portrait(image, recipe.portrait, mask: CameraLooks.personMask(image, accurate: true), blurred: !depthBlurred)
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let jpeg = GPU.context.jpegRepresentation(of: image, colorSpace: space,
                                                        options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92])
        else { return data }
        return jpeg
    }

    private func upright(_ frame: CIImage, connection: AVCaptureConnection) -> CIImage {
        // Trust the frame, not the connection: on some devices the connection reports the angle but delivers
        // landscape buffers. A portrait request with a landscape buffer means nothing was rotated.
        let wantsPortrait = angle == 90 || angle == 270
        let landscapeBuffer = frame.extent.width > frame.extent.height
        let applied: CGFloat = wantsPortrait ? (landscapeBuffer ? 0 : angle) : (landscapeBuffer ? connection.videoRotationAngle : 90)
        diagnostics = "requested=\(Int(angle)) applied=\(Int(applied)) supported=\(connection.isVideoRotationAngleSupported(angle)) "
            + "mirrored=\(connection.isVideoMirrored) buffer=\(Int(frame.extent.width))x\(Int(frame.extent.height))"
        let remaining = (angle - applied).truncatingRemainder(dividingBy: 360)
        let turn = remaining < 0 ? remaining + 360 : remaining
        guard turn != 0 else { return frame }
        // Undo a mirror the connection already applied, rotate, then mirror again for the front camera.
        var image = connection.isVideoMirrored ? frame.oriented(.upMirrored) : frame
        // The front sensor is mounted the other way round from the back one, so a quarter turn goes the other way.
        let front = lens == .front
        image = switch turn {
        case 90: image.oriented(front ? .left : .right)
        case 180: image.oriented(.down)
        case 270: image.oriented(front ? .right : .left)
        default: image
        }
        if lens == .front { image = image.oriented(.upMirrored) }
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    private func applyOrientation() {
        for output in [stillOutput as AVCaptureOutput, previewOutput as AVCaptureOutput] {
            guard let connection = output.connection(with: .video) else { continue }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = output === previewOutput && lens == .front
            }
        }
    }

    func stop() {
        queue.async {
            self.receiver = nil
            if let clip = self.clip {
                self.clip = nil
                clip.cancel()
            }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    /// Stops the session and waits until the camera is free (before the multi-cam session takes it).
    func stopAndWait() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                self.receiver = nil
                if self.session.isRunning { self.session.stopRunning() }
                done.resume()
            }
        }
    }

    func makeMovie() async throws -> Data {
        try await withCheckedThrowingContinuation { completion in
            queue.async {
                guard self.clip == nil else { completion.resume(throwing: CameraFailure.busy); return }
                guard self.session.isRunning, self.previewOutput.connection(with: .video)?.isActive == true else {
                    completion.resume(throwing: CameraFailure.unavailable)
                    return
                }
                let take = VideoTake { result in
                    completion.resume(with: result.flatMap { url in
                        defer { try? FileManager.default.removeItem(at: url) }
                        return Result { try Data(contentsOf: url) }
                    })
                }
                self.clip = take
                self.queue.asyncAfter(deadline: .now() + 3.9) {
                    guard self.clip === take else { return }
                    self.clip = nil
                    take.finish()
                }
            }
        }
    }

    /// The largest format up to 1920 on the long side that films at about 120 fps, with the frame duration to use
    /// (1/120 s, or the format's own fastest where that's a touch slower), or nil where the camera has none.
    private static func slowMotionFormat(_ device: AVCaptureDevice) -> (AVCaptureDevice.Format, CMTime)? {
        let candidates: [(AVCaptureDevice.Format, CMTime)] = device.formats.compactMap { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard max(size.width, size.height) <= 1920,
                  let range = format.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }),
                  range.maxFrameRate >= 119 else { return nil }
            return (format, range.maxFrameRate >= 120 ? CMTime(value: 1, timescale: 120) : range.minFrameDuration)
        }
        return candidates.max { a, b in
            let x = CMVideoFormatDescriptionGetDimensions(a.0.formatDescription)
            let y = CMVideoFormatDescriptionGetDimensions(b.0.formatDescription)
            return Int(x.width) * Int(x.height) < Int(y.width) * Int(y.height)
        }
    }

    /// A one-second slow-motion moment (boards "Motion"): the camera switches to a 120 fps format, records every
    /// frame and plays it back at 30 fps (quarter speed), then goes back to the photo setup. The file
    /// is the caller's to keep.
    func makeSlowMotion(seconds: Double = 1) async throws -> URL {
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<URL, Error>) in
            queue.async {
                guard self.clip == nil, self.photo == nil else { completion.resume(throwing: CameraFailure.busy); return }
                guard self.session.isRunning, let device = self.device, let found = Self.slowMotionFormat(device),
                      (try? device.lockForConfiguration()) != nil
                else { completion.resume(throwing: CameraFailure.unavailable); return }
                let (format, duration) = found
                let savedZoom = device.videoZoomFactor
                let rate = 1 / duration.seconds
                device.activeFormat = format
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
                device.videoZoomFactor = min(max(savedZoom, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
                device.unlockForConfiguration()
                let restore: @Sendable () -> Void = {
                    self.session.beginConfiguration()
                    // The photo preset brings back the format the session was set up with.
                    if self.session.canSetSessionPreset(.photo) { self.session.sessionPreset = .photo }
                    if (try? device.lockForConfiguration()) != nil {
                        device.activeVideoMinFrameDuration = .invalid
                        device.activeVideoMaxFrameDuration = .invalid
                        device.videoZoomFactor = min(max(savedZoom, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
                        device.unlockForConfiguration()
                    }
                    self.applyDepthDelivery()
                    self.applyLivePhoto()
                    self.applySpatial()
                    self.session.commitConfiguration()
                }
                let take = VideoTake(stretch: rate / 30, maxSide: 720, minInterval: 0.5 / rate) { result in
                    self.queue.async { restore() }
                    completion.resume(with: result)
                }
                self.clip = take
                // A little longer than asked, as the first frames after the switch can be slow to come.
                self.queue.asyncAfter(deadline: .now() + 0.25 + seconds) {
                    guard self.clip === take else { return }
                    self.clip = nil
                    take.finish()
                }
            }
        }
    }

    /// Burst frames after the shot. Each capture fires as soon as the camera has delivered the previous one; the
    /// developing (style, portrait, upright JPEG) and writing to a file run alongside, so the frames come about as
    /// fast as the camera can take them. Stops early if a capture fails; frames that couldn't be saved are left out.
    /// How many burst frames develop at the same time (the GPU and memory are shared with the live preview): two,
    /// or one on older phones, told apart by memory (under 6 GB: iPhone 12 and earlier, iPhone 13 and 13 mini, SE).
    static let burstDevelopers = ProcessInfo.processInfo.physicalMemory < 5_500_000_000 ? 1 : 2

    func takeBurst(count: Int, flash: Bool) async -> [URL] {
        let recipe = await withCheckedContinuation { (done: CheckedContinuation<Development, Never>) in
            queue.async { done.resume(returning: self.development) }
        }
        var developing: [Task<URL?, Never>] = []
        for _ in 0..<count {
            guard let raw = try? await takePhoto(flash: flash, fast: true) else { break }
            // At most `Self.burstDevelopers` frames develop at once: each waits for the one that many places ahead
            // of it. Capturing never waits; the undeveloped frames queue up meanwhile.
            let ahead = developing.count >= Self.burstDevelopers ? developing[developing.count - Self.burstDevelopers] : nil
            developing.append(Task.detached(priority: .userInitiated) {
                _ = await ahead?.value
                return await BurstFiles.write(Self.develop(raw.data, recipe))
            })
        }
        var files: [URL] = []
        for task in developing {
            if let file = await task.value { files.append(file) }
        }
        return files
    }

    /// `fast`: a burst frame — speed over processing, and no Live Photo, depth or stereo pair. It comes back
    /// undeveloped (see `takeBurst`).
    func takePhoto(flash: Bool = false, fast: Bool = false) async throws -> TimedPhoto {
        try await withCheckedThrowingContinuation { completion in
            queue.async {
                guard self.photo == nil else { completion.resume(throwing: CameraFailure.busy); return }
                guard self.session.isRunning, self.stillOutput.connection(with: .video)?.isActive == true else {
                    completion.resume(throwing: CameraFailure.unavailable)
                    return
                }
                let once = OnceFlag()
                let finish: @Sendable (Result<TimedPhoto, Error>) -> Void = { result in
                    self.queue.async {
                        guard once.claim() else { return }
                        self.photo = nil
                        // A burst frame comes back as the camera made it; `takeBurst` develops it alongside the next.
                        if fast { completion.resume(with: result); return }
                        let recipe = self.development
                        self.developQueue.async {
                            completion.resume(with: result.map { photo in
                                var developed = photo
                                developed.spatial = Self.spatialPair(photo, recipe)
                                developed.ultraWide = nil
                                developed.data = Self.develop(photo.data, recipe)
                                return developed
                            })
                        }
                    }
                }
                let delegate = PhotoDelegate(clock: self.session.synchronizationClock, completion: finish)
                self.photo = delegate
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                // Smart HDR / Deep Fusion take the best processing; otherwise balanced, quicker for a timed burst.
                let best = self.smartHDR && self.device?.activeFormat.isHighestPhotoQualitySupported == true
                settings.photoQualityPrioritization = fast ? .speed : best ? .quality : .balanced
                settings.maxPhotoDimensions = self.stillOutput.maxPhotoDimensions
                if flash, self.stillOutput.supportedFlashModes.contains(.on) { settings.flashMode = .on }
                let stereo = !fast && self.stillOutput.isVirtualDeviceConstituentPhotoDeliveryEnabled ? self.stereoLenses() : nil
                if let stereo {
                    // One press, two photos: the wide (the shot) and the ultra-wide (the other eye).
                    settings.virtualDeviceConstituentPhotoDeliveryEnabledDevices = [stereo.wide, stereo.ultraWide]
                    delegate.stereo = true
                } else if !fast, self.stillOutput.isLivePhotoCaptureEnabled {
                    settings.livePhotoMovieFileURL = URL.temporaryDirectory.appendingPathComponent("live-" + UUID().uuidString + ".mov")
                }
                if !fast, stereo == nil, self.stillOutput.isDepthDataDeliveryEnabled {
                    settings.isDepthDataDeliveryEnabled = true
                    settings.embedsDepthDataInPhoto = true
                }
                self.stillOutput.capturePhoto(with: settings, delegate: delegate)
                // AVFoundation can drop a capture without calling back (for example when the session is
                // interrupted). Fail the shot instead of leaving the burst waiting forever.
                self.queue.asyncAfter(deadline: .now() + 10) { finish(.failure(CameraFailure.timedOut)) }
            }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        if let clip, let bytes = CMSampleBufferGetImageBuffer(sampleBuffer) {
            clip.append(bytes, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), recipe: selectedLook, context: context)
        }
        let timestamp = CFAbsoluteTimeGetCurrent()
        guard timestamp - lastFrame > 0.03, let receiver, let bytes = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = timestamp
        let source = upright(CIImage(cvPixelBuffer: bytes), connection: connection)
        let scale = min(1, 900 / max(source.extent.width, source.extent.height))
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        var filtered = CameraLooks.style(style, small).cropped(to: small.extent)
        filtered = BoothFilters.apply(selectedLook, to: filtered).cropped(to: small.extent)
        if portrait.on || colours.hair != nil {
            // Vision's fast person matte, refreshed every third frame; blur, lighting and hair colour follow it.
            maskTick += 1
            if personMask == nil || maskTick % 3 == 0 || personMask?.extent != small.extent {
                personMask = CameraLooks.personMask(small, accurate: false) ?? personMask
            }
        } else {
            personMask = nil
        }
        if portrait.on { filtered = CameraLooks.portrait(filtered, portrait, mask: personMask) }
        if let beauty {
            let v = beauty.resolved
            if v.skin > 0 || v.eyes > 0 || v.face > 0 {
                // Vision's face landmarks, refreshed every third frame like the person matte above. A check
                // that comes back empty clears the cache immediately — a lost face is never kept warped.
                faceTick += 1
                if faceTick % 3 == 0 || faces.isEmpty { faces = Beauty.faces(in: small) }
            } else {
                faces = []
            }
            filtered = Beauty.apply(filtered, beauty, faces: faces)
        }
        if colours.isOn { filtered = FaceColourFX.apply(filtered, colours, person: personMask) }
        if let faceSet { filtered = FaceStickers.overlayLive(faceSet, on: filtered) }
        frameSink?(filtered)
        if let frameTap, timestamp - lastTap > 0.066 {
            lastTap = timestamp
            frameTap(filtered)
        }
        // Other screens (filter thumbnails, co-shoot) read a bitmap; ten a second is plenty for them.
        if timestamp - lastStill > 0.1, let image = context.createCGImage(filtered, from: small.extent) {
            lastStill = timestamp
            receiver(image)
        }
    }
}

private final class VideoTake: @unchecked Sendable {
    private let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
    private let completion: @Sendable (Result<URL, Error>) -> Void
    /// Playback stretch: 4 turns 120 fps into quarter-speed slow motion at 30 fps.
    private let stretch: Double
    private let maxSide: CGFloat
    private let minInterval: Double
    private var done = false
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var first: CMTime?
    private var last: CMTime?
    private var failure: Error?
    private var size = CGSize.zero

    init(stretch: Double = 1, maxSide: CGFloat = 960, minInterval: Double = 1.0 / 24,
         completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        self.stretch = stretch
        self.maxSide = maxSide
        self.minInterval = minInterval
        self.completion = completion
    }

    func append(_ bytes: CVPixelBuffer, time: CMTime, recipe: LookRecipe, context: CIContext) {
        guard failure == nil else { return }
        if let last, time.seconds - last.seconds < minInterval { return }
        let original = CIImage(cvPixelBuffer: bytes)
        do {
            if writer == nil { try start(source: original.extent, at: time) }
            guard let first, let input, input.isReadyForMoreMediaData, let adaptor, let pool = adaptor.pixelBufferPool else { return }
            var frame: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &frame) == kCVReturnSuccess, let frame else { return }
            let scaled = original.transformed(by: CGAffineTransform(scaleX: size.width / original.extent.width,
                                                                     y: size.height / original.extent.height))
            let filtered = BoothFilters.apply(recipe, to: scaled)
            context.render(filtered, to: frame, bounds: CGRect(origin: .zero, size: size), colorSpace: CGColorSpaceCreateDeviceRGB())
            let at = stretch == 1 ? time - first : CMTimeMultiplyByFloat64(time - first, multiplier: stretch)
            guard adaptor.append(frame, withPresentationTime: at) else { throw writer?.error ?? CameraFailure.invalidPhoto }
            last = time
        } catch { failure = error }
    }

    func finish() {
        if let failure { writer?.cancelWriting(); complete(.failure(failure)); return }
        guard let writer, let input, last != nil else { complete(.failure(CameraFailure.unavailable)); return }
        input.markAsFinished()
        writer.finishWriting { [self] in
            guard writer.status == .completed else { complete(.failure(writer.error ?? CameraFailure.invalidPhoto)); return }
            complete(.success(url))
        }
    }

    func cancel() {
        writer?.cancelWriting()
        complete(.failure(CancellationError()))
    }

    private func start(source: CGRect, at time: CMTime) throws {
        let scale = min(1, maxSide / max(source.width, source.height))
        let width = max(2, Int(source.width * scale) / 2 * 2)
        let height = max(2, Int(source.height * scale) / 2 * 2)
        size = CGSize(width: width, height: height)
        let movie = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let track = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_100_000,
                                              AVVideoExpectedSourceFrameRateKey: Int((1 / minInterval / stretch).rounded())],
        ])
        track.expectsMediaDataInRealTime = true
        let output = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: track, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        guard movie.canAdd(track) else { throw CameraFailure.unavailable }
        movie.add(track)
        guard movie.startWriting() else { throw movie.error ?? CameraFailure.invalidPhoto }
        movie.startSession(atSourceTime: .zero)
        first = time
        writer = movie
        input = track
        adaptor = output
    }

    private func complete(_ result: Result<URL, Error>) {
        guard !done else { return }
        done = true
        if case .failure = result { try? FileManager.default.removeItem(at: url) }
        completion(result)
    }
}

/// Lets exactly one of several racing callbacks win. Only touched on the camera queue.
private final class OnceFlag: @unchecked Sendable {
    private var done = false
    func claim() -> Bool {
        if done { return false }
        done = true
        return true
    }
}

private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: (Result<TimedPhoto, Error>) -> Void
    private let clock: CMClock?
    private var capture: TimedPhoto?
    private var processingError: Error?
    private var movie: URL?
    private var ultraWide: Data?
    /// Set for spatial captures, which deliver a wide and an ultra-wide photo.
    var stereo = false

    init(clock: CMClock?, completion: @escaping (Result<TimedPhoto, Error>) -> Void) {
        self.clock = clock
        self.completion = completion
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?
    ) {
        processingError = processingError ?? error
        guard let bytes = photo.fileDataRepresentation() else { return }
        // Spatial captures deliver one photo per lens: the ultra-wide is kept aside as the other eye.
        if stereo, photo.sourceDeviceType == .builtInUltraWideCamera {
            ultraWide = bytes
            return
        }
        let milliseconds = clock.map { CMSyncConvertTime(photo.timestamp, from: $0, to: CMClockGetHostTimeClock()).seconds * 1000 }
        capture = TimedPhoto(data: bytes, hostMilliseconds: milliseconds.flatMap { $0.isFinite ? $0 : nil })
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL, duration: CMTime,
        photoDisplayTime: CMTime, resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?
    ) {
        // A Live Photo movie that failed is dropped; the still is still good.
        if error == nil { movie = outputFileURL }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?
    ) {
        if let failure = error ?? processingError { completion(.failure(failure)) }
        else if var capture {
            capture.liveMovie = movie
            capture.ultraWide = ultraWide
            completion(.success(capture))
        }
        else { completion(.failure(CameraFailure.invalidPhoto)) }
    }
}

enum BoothFilters {
    /// Every look, native filter and adjustment goes through `NativeFilters` on the GPU.
    static func apply(_ recipe: LookRecipe, to image: CIImage) -> CIImage {
        NativeFilters.apply(recipe, to: image)
    }

    /// Pirikura's original four looks.
    static func legacy(_ recipe: LookRecipe, to image: CIImage) -> CIImage {
        let amount = recipe.intensity
        guard recipe.style != .original, amount > 0 else { return image }
        let saturation: Double
        let brightness: Double
        let contrast: Double
        switch recipe.style {
        case .original: return image
        case .natural:
            saturation = 1 + 0.12 * amount
            brightness = 0.015 * amount
            contrast = 1 - 0.08 * amount
        case .y2k:
            saturation = 1 + 0.42 * amount
            brightness = 0.035 * amount
            contrast = 1 + 0.11 * amount
        case .film:
            saturation = 1 - 0.35 * amount
            brightness = -0.015 * amount
            contrast = 1 + 0.18 * amount
        }
        let toned = image.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: saturation, kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast,
        ])
        if recipe.style == .y2k {
            return toned.clampedToExtent().applyingFilter(
                "CIBloom", parameters: [kCIInputIntensityKey: amount * 0.34, kCIInputRadiusKey: 8]
            ).cropped(to: image.extent)
        }
        return toned
    }
}

/// Required for Camera Control (AVCaptureControl) to appear; Pirikura keeps its own UI visible meanwhile.
@available(iOS 18.0, *)
private final class CameraControlsDelegate: NSObject, AVCaptureSessionControlsDelegate {
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}

/// Burst frames live in their own temporary folder rather than in memory (five full photos a shot add up).
enum BurstFiles {
    static let folder = URL.temporaryDirectory.appendingPathComponent("Pirikura-Burst", isDirectory: true)

    /// Writes one frame off the main thread; nil when it couldn't be written.
    static func write(_ data: Data) async -> URL? {
        await Task.detached(priority: .userInitiated) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(UUID().uuidString + ".jpg")
            return (try? data.write(to: url, options: .completeFileProtection)) != nil ? url : nil
        }.value
    }

    static func remove(_ urls: [URL]) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    /// Clears frames a previous session left behind (one that ended without reaching the album).
    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}
