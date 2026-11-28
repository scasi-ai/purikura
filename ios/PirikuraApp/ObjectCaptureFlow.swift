import Observation
import PirikuraCore
import RealityKit
import SwiftUI

/// Scans a real object in 3D with Object Capture (LiDAR iPhones), then reconstructs a textured USDZ on the
/// iPhone's GPU with PhotogrammetrySession. Nothing leaves the phone.
@MainActor @Observable
final class ObjectCaptureModel {
    enum Phase: Equatable {
        case intro, scanning, reconstructing(Double), done, failed(ScanProblem)
    }

    /// What went wrong, in plain words (boards scanFail): too dark, the object moved, or no space to build.
    enum ScanProblem: String, Equatable {
        case tooDark, objectMoved, noSpace, other

        /// Sorts a capture or build error by what the person can do about it.
        static func from(_ error: Error) -> ScanProblem {
            let text = (String(describing: error) + " " + error.localizedDescription).lowercased()
            if ["dark", "light", "exposure"].contains(where: { text.contains($0) }) { return .tooDark }
            if ["space", "storage", "disk", "capacity"].contains(where: { text.contains($0) }) { return .noSpace }
            if ["move", "moving", "motion", "tracking", "lost", "drift"].contains(where: { text.contains($0) }) { return .objectMoved }
            return .other
        }
    }

    /// Building needs room for the model and its working files.
    static let spaceNeeded: Int64 = 1_500_000_000

    /// Whether the last failure happened while building (so Try again rebuilds from the same pictures).
    private var failedWhileBuilding = false

    static var isSupported: Bool { ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported }

    private(set) var phase: Phase = .intro
    private(set) var session: ObjectCaptureSession?
    private(set) var captureState: ObjectCaptureSession.CaptureState = .initializing
    private(set) var passComplete = false
    private(set) var shots = 0
    private(set) var model: Data?
    private let folder: URL
    private var watchers: [Task<Void, Never>] = []

    init() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Pirikura-Capture-\(UUID().uuidString)", isDirectory: true)
    }

    private var images: URL { folder.appendingPathComponent("Images", isDirectory: true) }
    private var checkpoints: URL { folder.appendingPathComponent("Checkpoints", isDirectory: true) }

    func start() {
        do {
            for directory in [images, checkpoints] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
        } catch { phase = .failed(.noSpace); return }
        failedWhileBuilding = false
        let session = ObjectCaptureSession()
        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = checkpoints
        configuration.isOverCaptureEnabled = false
        session.start(imagesDirectory: images, configuration: configuration)
        self.session = session
        phase = .scanning
        watchers = [
            Task { [weak self] in
                for await state in session.stateUpdates {
                    guard let self else { return }
                    self.captureState = state
                    self.shots = session.numberOfShotsTaken
                    switch state {
                    case .completed: self.reconstruct()
                    case let .failed(error): self.phase = .failed(ScanProblem.from(error))
                    default: break
                    }
                }
            },
            Task { [weak self] in
                for await done in session.userCompletedScanPassUpdates {
                    self?.passComplete = done
                    self?.shots = session.numberOfShotsTaken
                }
            },
        ]
    }

    func detect() { _ = session?.startDetecting() }
    func capture() { session?.startCapturing() }
    func anotherPass(flipped: Bool) {
        passComplete = false
        if flipped { session?.beginNewScanPassAfterFlip() } else { session?.beginNewScanPass() }
    }
    func finish() { session?.finish() }

    /// Try again, keeping progress: a failed build is rebuilt from the pictures already taken; a failed scan starts a
    /// new pass into the same folder, so those pictures still count.
    func retry() {
        if failedWhileBuilding { reconstruct() } else { start() }
    }

    private var hasSpace: Bool {
        let values = try? folder.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage else { return true }
        return free >= Self.spaceNeeded
    }

    func cancel() {
        session?.cancel()
        stop()
    }

    private func stop() {
        watchers.forEach { $0.cancel() }
        watchers = []
        session = nil
    }

    private func reconstruct() {
        stop()
        failedWhileBuilding = true
        guard hasSpace else { phase = .failed(.noSpace); return }
        phase = .reconstructing(0)
        let images = images
        let checkpoints = checkpoints
        let output = folder.appendingPathComponent("Model.usdz")
        Task { [weak self] in
            do {
                var configuration = PhotogrammetrySession.Configuration()
                configuration.checkpointDirectory = checkpoints
                let photogrammetry = try PhotogrammetrySession(input: images, configuration: configuration)
                try photogrammetry.process(requests: [.modelFile(url: output)])
                for try await event in photogrammetry.outputs {
                    switch event {
                    case let .requestProgress(_, fractionComplete):
                        self?.phase = .reconstructing(fractionComplete)
                    case let .requestError(_, error):
                        self?.phase = .failed(ScanProblem.from(error))
                    case .requestComplete:
                        let bytes = try Data(contentsOf: output)
                        self?.model = bytes
                        self?.phase = .done
                    case .processingCancelled:
                        self?.phase = .failed(.other)
                    default:
                        break
                    }
                }
            } catch {
                self?.phase = .failed(ScanProblem.from(error))
            }
        }
    }

    /// Deletes the capture images and checkpoints; the finished model has already been handed back.
    func cleanUp() {
        stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Make a 3D sticker (boards make3d1 / make3d2, purikura look): scan by walking round the object until the ring
/// fills, then the sticker is built on this iPhone. Lives in My stickers, outside the rakugaki timer.
struct ObjectCaptureFlow: View {
    let finished: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var capture = ObjectCaptureModel()

    /// Shots for one full walk round (the ring is full when the pass completes).
    private static let shotsPerPass = 40.0

    var body: some View {
        NavigationStack { Group {
            ZStack(alignment: .bottom) {
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Board make3d1: the title pill at the top left; Cancel on the right as a compact pill.
                ToolbarItem(placement: .topBarLeading) {
                    Text("pk.make3d.title").pkFont(.label).padding(.horizontal, PKSpace.s).padding(.vertical, 6)
                        .pkGlass(PKRadius.pill)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("profile.cancel") { capture.cancel(); capture.cleanUp(); dismiss() }
                        .buttonStyle(.pkSecondary).controlSize(.small)
                }
            }
        }.pkBackdrop() }
        .onDisappear { capture.cleanUp() }
    }

    /// The warm studio scene behind the scan steps (boards make3d1).
    private var studio: some View {
        LinearGradient(colors: [Color(hex: 0x6D6156), Color(hex: 0x3D352F)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }

    @ViewBuilder private var content: some View {
        switch capture.phase {
        case .intro:
            ZStack {
                studio
                VStack(spacing: PKSpace.l) {
                    Spacer(minLength: 0)
                    // Board make3d1: the object in the middle with the dashed ring round its base.
                    ZStack(alignment: .bottom) {
                        ScanRing(progress: 0.25).frame(maxWidth: 320).frame(height: 110).offset(y: 44)
                        Pino(pose: .wave, size: 150)
                    }
                    .padding(.bottom, 44)
                    Spacer(minLength: 0)
                    steps([(1, "pk.make3d.step1"), (2, "pk.make3d.step2")], note: "pk.make3d.lidar") {
                        Button { capture.start() } label: { Text("capture3d.start").frame(maxWidth: .infinity) }
                            .buttonStyle(.pkPrimary)
                            .accessibilityIdentifier("capture3d.start")
                    }
                }
                .padding()
            }
        case .scanning:
            if let session = capture.session {
                ObjectCaptureView(session: session).ignoresSafeArea()
                // Board make3d1: the ring round the object, then one bottom panel with the step and the controls.
                VStack(spacing: PKSpace.s) {
                    ScanRing(progress: capture.passComplete ? 1 : min(0.98, Double(capture.shots) / Self.shotsPerPass))
                        .frame(maxWidth: 320).frame(height: 90)
                    VStack(alignment: .leading, spacing: PKSpace.xs) {
                        PKStep(2, "pk.make3d.step2")
                        controls
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .pkPanel(padding: PKSpace.s)
                }
                .padding(.bottom, PKSpace.m).padding(.horizontal, PKSpace.m)
            }
        case let .reconstructing(progress):
            ZStack {
                ThemeBackdrop()
                VStack(spacing: PKSpace.l) {
                    Text("pk.make3d.building").pkFont(.title).multilineTextAlignment(.center)
                    Spacer(minLength: 0)
                    Pino(pose: .sing, size: 170)
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: PKSpace.s) {
                        GeometryReader { box in
                            ZStack(alignment: .leading) {
                                Capsule().fill(theme.chipSoft)
                                Capsule().fill(theme.pop).frame(width: max(8, box.size.width * CGFloat(progress)))
                            }
                        }
                        .frame(height: 10)
                        .accessibilityElement()
                        .accessibilityLabel(Text("pk.make3d.building"))
                        .accessibilityValue(Text(verbatim: "\(Int(progress * 100))%"))
                        Text("pk.make3d.onPhone \(Int(progress * 100))").pkFont(.caption).pkSecondaryInk()
                        PKStep(3, "pk.make3d.step3")
                    }
                    .padding(PKSpace.m).pkGlass(PKRadius.l)
                }
                .padding()
            }
        case .done:
            ZStack {
                ThemeBackdrop()
                VStack(spacing: PKSpace.l) {
                    Spacer(minLength: 0)
                    Pino(pose: .cheer, size: 170)
                    Text("pk.make3d.done").pkFont(.title).multilineTextAlignment(.center)
                    Spacer(minLength: 0)
                    Button {
                        if let model = capture.model { finished(model) }
                        dismiss()
                    } label: { Text("capture3d.use").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("capture3d.use")
                }
                .padding()
            }
        case let .failed(reason):
            failure(reason)
        }
    }

    /// A scan problem in plain words with its fix, and Try again (boards scanFail: a modal over the dimmed studio, a
    /// third of the way down: glyph, title, what to do, Try again). Progress is kept.
    @ViewBuilder private func failure(_ problem: ObjectCaptureModel.ScanProblem) -> some View {
        let glyph = switch problem {
        case .tooDark: "🌙"
        case .objectMoved: "✋"
        case .noSpace: "💾"
        case .other: "↺"
        }
        ZStack {
            studio
            theme.scrim.ignoresSafeArea()
            GeometryReader { box in
                VStack(spacing: PKSpace.s) {
                    // Owner rule: Pino on every screen, peeking over the card.
                    Pino(pose: .peek, size: 72)
                    VStack(spacing: PKSpace.s) {
                        PKGlyph(glyph).font(.system(size: 36))
                        Text(LocalizedStringKey("pk.scanFail." + problem.rawValue + ".title")).pkFont(.sectionTitle)
                            .multilineTextAlignment(.center)
                        Text(LocalizedStringKey("pk.scanFail." + problem.rawValue + ".body")).pkFont(.caption).pkSecondaryInk()
                            .multilineTextAlignment(.center)
                        Text("pk.scanFail.kept").pkFont(.caption).pkSecondaryInk()
                        Button { capture.retry() } label: { Text("pk.scanFail.retry").frame(maxWidth: .infinity) }
                            .buttonStyle(.pkPrimary)
                            .accessibilityIdentifier("capture3d.retry")
                    }
                    .pkPanel()
                }
                .padding(.horizontal, PKSpace.m)
                .padding(.top, box.size.height * 0.22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func steps<Action: View>(_ rows: [(Int, LocalizedStringKey)], note: LocalizedStringKey, @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: PKSpace.s) {
            ForEach(rows.indices, id: \.self) { k in PKStep(rows[k].0, rows[k].1) }
            Text(note).pkFont(.caption).pkSecondaryInk()
            action()
        }
        .padding(PKSpace.m)
        .pkGlass(PKRadius.l)
    }

    @ViewBuilder private var controls: some View {
        GlassGroup(spacing: PKSpace.s) { HStack(spacing: PKSpace.s) {
            switch capture.captureState {
            case .ready:
                Button("capture3d.continue") { capture.detect() }.accessibilityIdentifier("capture3d.continue")
            case .detecting:
                Button("capture3d.beginScan") { capture.capture() }.accessibilityIdentifier("capture3d.beginScan")
            case .capturing:
                if capture.passComplete {
                    Button("capture3d.flip") { capture.anotherPass(flipped: true) }
                    Button("capture3d.anotherPass") { capture.anotherPass(flipped: false) }
                    Button("capture3d.finish") { capture.finish() }.accessibilityIdentifier("capture3d.finish")
                } else {
                    Text("capture3d.shots \(capture.shots)").pkFont(.label).monospacedDigit()
                        .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
                    if capture.shots >= 30 { Button("capture3d.finishEarly") { capture.finish() } }
                }
            case .finishing:
                ProgressView()
            default:
                EmptyView()
            }
        }
        .buttonStyle(.pkPrimary)
        .controlSize(.small)
        } // Each control is its own glass button, blended by the group on iOS 26.
    }
}

/// The scan ring (boards make3d1): a dashed ellipse round the object that fills in green as you walk round it.
struct ScanRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Ellipse().stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 6, dash: [7, 7]))
            Ellipse().trim(from: 0, to: max(0, min(1, progress)))
                .stroke(Color(hex: 0x7CFF6B), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(180))
                .shadow(color: Color(hex: 0x7CFF6B).opacity(0.6), radius: 4)
        }
        .padding(PKSpace.xxs)
        .accessibilityElement()
        .accessibilityLabel(Text("pk.make3d.ring"))
        .accessibilityValue(Text(verbatim: "\(Int(progress * 100))%"))
    }
}
