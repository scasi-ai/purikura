import AVFoundation
import LockedCameraCapture
import SwiftUI
import UIKit

/// Pirikura from the Lock Screen (iOS 18): a six-shot booth that works while the phone is locked.
/// Photos go only into the session's own folder; after unlocking, Pirikura imports them into a new strip.
@main
struct PirikuraCaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedBoothView(session: session)
        }
    }
}

/// The Lock Screen booth's look: the Kawaii theme pack's colours (the app's chosen theme can't be read while the
/// phone is locked, and the extension has no shared container).
enum LockedTheme {
    static let ink = Color(red: 0x3B / 255, green: 0x21 / 255, blue: 0x40 / 255)
    static let pop = Color(red: 0xFF / 255, green: 0x4F / 255, blue: 0x9A / 255)
    static let pop2 = Color(red: 0x6F / 255, green: 0xC3 / 255, blue: 0xFF / 255)
    static let chip = Color.white
    static let background = LinearGradient(colors: [
        Color(red: 0xFF / 255, green: 0xD6 / 255, blue: 0xEC / 255),
        Color(red: 0xE8 / 255, green: 0xD4 / 255, blue: 0xFF / 255),
        Color(red: 0xC9 / 255, green: 0xE9 / 255, blue: 0xFF / 255),
    ], startPoint: .top, endPoint: .bottom)
}

/// The pose prompts, as in the app's Solo shoot: one per shot, with "Copy Pino!".
struct LockedPose {
    let key: String
    let symbol: String

    static let all: [LockedPose] = [
        LockedPose(key: "lk.pose.peace", symbol: "hand.raised.fill"),
        LockedPose(key: "lk.pose.heart", symbol: "heart.fill"),
        LockedPose(key: "lk.pose.surprised", symbol: "exclamationmark.bubble.fill"),
        LockedPose(key: "lk.pose.cheek", symbol: "face.smiling.inverse"),
        LockedPose(key: "lk.pose.wink", symbol: "sparkles"),
        LockedPose(key: "lk.pose.free", symbol: "star.fill"),
    ]

    static func at(_ shot: Int) -> LockedPose { all[shot % all.count] }
}

struct LockedBoothView: View {
    static let shotCount = 6
    let session: LockedCameraCaptureSession
    @State private var camera = LockedCamera()
    @State private var countdown: Int?
    @State private var taken = 0
    @State private var current: Int?
    @State private var busy = false
    @State private var finished = false

    var body: some View {
        ZStack {
            LockedTheme.background.ignoresSafeArea()
            LockedPreview(layer: camera.previewLayer).ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Text("lk.count \(taken) \(Self.shotCount)")
                        .font(.headline.monospacedDigit()).foregroundStyle(LockedTheme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(LockedTheme.chip.opacity(0.9), in: Capsule())
                    Spacer()
                    Button { camera.flip() } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera").font(.title2).foregroundStyle(LockedTheme.ink)
                            .frame(width: 48, height: 48).background(LockedTheme.chip.opacity(0.9), in: Circle())
                    }
                    .disabled(busy)
                    .accessibilityLabel(Text("lk.flip"))
                }
                if let current { posePanel(current) }
                Spacer()
                if let countdown {
                    Text(verbatim: "\(countdown)")
                        .font(.system(size: 110, weight: .black, design: .rounded)).foregroundStyle(.white)
                        .shadow(color: LockedTheme.pop, radius: 0, x: 4, y: 4)
                        .accessibilityLabel(Text("lk.countdown \(countdown)"))
                } else if finished {
                    Text("lk.done").font(.headline.weight(.heavy)).foregroundStyle(LockedTheme.ink).multilineTextAlignment(.center)
                        .padding(14).background(LockedTheme.chip.opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
                }
                Spacer()
                HStack {
                    Button { openApp() } label: { Text("lk.open") }
                        .font(.subheadline.weight(.heavy)).foregroundStyle(LockedTheme.ink)
                        .padding(.horizontal, 14).padding(.vertical, 10).background(LockedTheme.chip.opacity(0.9), in: Capsule())
                    Spacer()
                    Button { shootSix() } label: {
                        Circle().fill(.white).frame(width: 78, height: 78)
                            .overlay(Circle().strokeBorder(LockedTheme.pop, lineWidth: 5).padding(4))
                    }
                    .disabled(busy)
                    .accessibilityLabel(Text("lk.shoot"))
                    Spacer()
                    Color.clear.frame(width: 110, height: 1)
                }
            }
            .padding()
        }
        .task { camera.start() }
        .onDisappear { camera.stop() }
    }

    private func posePanel(_ shot: Int) -> some View {
        let pose = LockedPose.at(shot)
        return HStack(spacing: 12) {
            Image(systemName: pose.symbol).font(.title).foregroundStyle(.white)
                .frame(width: 54, height: 54).background(LockedTheme.pop, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("lk.poseOf \(shot + 1) \(Self.shotCount)").font(.caption).opacity(0.8)
                Text(LocalizedStringKey(pose.key)).font(.system(.title3, design: .rounded, weight: .heavy))
                Text("lk.copyPino").font(.caption.weight(.semibold)).foregroundStyle(LockedTheme.pop)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(LockedTheme.ink)
        .padding(12)
        .background(LockedTheme.chip.opacity(0.92), in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    /// Six shots, each with its pose and a 3-2-1.
    private func shootSix() {
        busy = true
        finished = false
        taken = 0
        Task {
            defer { busy = false; countdown = nil; current = nil }
            for shot in 0..<Self.shotCount {
                current = shot
                if UIAccessibility.isVoiceOverRunning {
                    let pose = LockedPose.at(shot)
                    let spoken = [String(localized: "lk.poseOf \(shot + 1) \(Self.shotCount)"),
                                  String(localized: String.LocalizationValue(pose.key)),
                                  String(localized: "lk.copyPino")].joined(separator: ". ")
                    UIAccessibility.post(notification: .announcement, argument: spoken)
                    try? await Task.sleep(for: .seconds(2.5))
                }
                for second in (1...3).reversed() {
                    countdown = second
                    if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: String(second)) }
                    try? await Task.sleep(for: .seconds(1))
                }
                countdown = nil
                guard let photo = await camera.capture() else { continue }
                let file = session.sessionContentURL.appendingPathComponent("Pirikura-\(UUID().uuidString).jpg")
                if (try? photo.write(to: file, options: .atomic)) != nil { taken += 1 }
            }
            finished = taken > 0
        }
    }

    private func openApp() {
        Task {
            let activity = NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
            try? await session.openApplication(for: activity)
        }
    }
}

/// A small camera for the locked extension: preview layer plus still photos.
@Observable
final class LockedCamera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let previewLayer = AVCaptureVideoPreviewLayer()
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "Pirikura.LockedCamera")
    private var position: AVCaptureDevice.Position = .front
    private var pending: CheckedContinuation<Data?, Never>?

    override init() {
        super.init()
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspectFill
    }

    func start() { queue.async { self.configure(); if !self.session.isRunning { self.session.startRunning() } } }
    func stop() { queue.async { self.session.stopRunning() } }

    func flip() {
        queue.async {
            self.position = self.position == .front ? .back : .front
            self.configure()
        }
    }

    private func configure() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        session.inputs.forEach { session.removeInput($0) }
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    func capture() async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.pending == nil, self.session.isRunning else { continuation.resume(returning: nil); return }
                self.pending = continuation
                self.output.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        queue.async {
            self.pending?.resume(returning: error == nil ? photo.fileDataRepresentation() : nil)
            self.pending = nil
        }
    }
}

private struct LockedPreview: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview = layer
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        var preview: AVCaptureVideoPreviewLayer? {
            didSet { oldValue?.removeFromSuperlayer(); if let preview { layer.addSublayer(preview) } }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            preview?.frame = bounds
        }
    }
}
