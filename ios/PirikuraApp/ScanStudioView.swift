import AVFoundation
import CoreImage
import PhotosUI
import PirikuraCore
import SwiftUI
import Vision

private enum ScanBrush: String, CaseIterable, Identifiable {
    case select, erase, restore
    var id: String { rawValue }
}

private struct MaskMark: Sendable {
    let from: CGPoint
    let to: CGPoint
    let restore: Bool
}

struct ScanStudioView: View {
    let category: Layer.Category
    let insert: (Data, ElementSound?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var picker: PhotosPickerItem?
    @State private var showCamera = false
    @State private var source: Data?
    @State private var baseMask: Data?
    @State private var mask: Data?
    @State private var variants: [PirikuraCore.ObjectStyle: Data] = [:]
    @State private var style: PirikuraCore.ObjectStyle = .sketch
    @State private var brush: ScanBrush = .select
    @State private var marks: [MaskMark] = []
    @State private var library: [ScannedElement] = []
    @State private var work: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var status: LocalizedStringKey?
    @State private var saving = false
    @State private var draftSound: ElementSound?
    @State private var recorder = AudioTake()
    @State private var player: AVAudioPlayer?
    @State private var soundTarget: SoundTarget?
    @State private var soundRequest: UUID?
    @State private var playbackRequest: UUID?
    @State private var captions: [SoundTarget: String] = [:]

    private enum SoundTarget: Hashable { case draft, saved(UUID) }
    private static let elements = ScannedElements(root: URL.applicationSupportDirectory.appendingPathComponent("Pirikura-Objects", isDirectory: true))

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button("camera.shutter") { showCamera = true }
                            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                        PhotosPicker("camera.import", selection: $picker, matching: .images)
                    }.buttonStyle(.pirikuraGlass)
                    if let source, let image = UIImage(data: source) {
                        Text(LocalizedStringKey("scan." + brush.rawValue))
                        sourceCanvas(image)
                        Picker("scan.editMask", selection: $brush) {
                            ForEach(ScanBrush.allCases) { value in Text(LocalizedStringKey("scan." + value.rawValue)).tag(value) }
                        }.pickerStyle(.segmented)
                        Button("scan.reset") { marks = []; run(source, point: nil, selection: nil) }
                        if let mask, let cutout = UIImage(data: mask) {
                            Image(uiImage: cutout).resizable().scaledToFit().frame(maxHeight: 110)
                                .accessibilityLabel(Text("scan.cutout"))
                        }
                        stylePicker
                        if let variant = variants[style], let result = UIImage(data: variant) {
                            HStack {
                                Image(uiImage: result).resizable().scaledToFit().frame(maxHeight: 200)
                                    .accessibilityLabel(Text("scan.result"))
                                VStack(alignment: .leading) {
                                    Button("editor.addToStrip") { insert(variant, nil) }.buttonStyle(.pirikuraGlassProminent)
                                    if let draftSound {
                                        Button("scan.addWithSound") { insert(variant, draftSound) }
                                    }
                                    Button("scan.save") { saveObject() }.disabled(saving || soundTarget != nil)
                                }
                            }
                            DisclosureGroup("media.soundSticker") {
                                soundControls(for: .draft, caption: draftSound?.caption, hasSound: draftSound != nil)
                            }
                        }
                    }
                    if work != nil {
                        ProgressView("scan.processing")
                        Button("scan.cancel", role: .cancel) { cancel(); status = "scan.cancelled" }
                    }
                    if let status { Text(status).foregroundStyle(.secondary) }
                    if !library.isEmpty {
                        Text("scan.library").font(.headline)
                        if source == nil { stylePicker }
                        ForEach(library) { object in
                            VStack(alignment: .leading) {
                                HStack {
                                    Text(object.dates, format: .dateTime.month().day().hour().minute())
                                    Spacer()
                                    Button("editor.addToStrip") { reuse(object, includeSound: false) }
                                    if object.sound != nil {
                                        Button("scan.addWithSound") { reuse(object, includeSound: true) }
                                    }
                                }.buttonStyle(.pirikuraGlass).disabled(!object.styles.contains(style))
                                DisclosureGroup("media.soundSticker") {
                                    soundControls(for: .saved(object.id), caption: object.sound?.caption, hasSound: object.sound != nil)
                                }
                            }
                        }
                    }
                }.padding()
            }
            .navigationTitle(LocalizedStringKey("studio.make." + category.rawValue))
            .toolbar { Button("common.done") { dismiss() } }
            .task { await readLibrary() }
            .onChange(of: picker) { _, item in
                guard let item else { return }
                Task {
                    if let bytes = try? await item.loadTransferable(type: Data.self) { assign(bytes) }
                    else { status = "error.import" }
                    picker = nil
                }
            }
            .sheet(isPresented: $showCamera) {
                ObjectCamera { bytes in
                    showCamera = false
                    if let bytes { assign(bytes) }
                }
            }
            .onChange(of: scenePhase) { _, phase in if phase == .background { cancelSound() } }
            .onDisappear { cancel(); cancelSound() }
        }
    }

    private var stylePicker: some View {
        Picker("scan.style", selection: $style) {
            ForEach(PirikuraCore.ObjectStyle.allCases) { value in Text(LocalizedStringKey("style." + value.rawValue)).tag(value) }
        }
    }

    private func soundControls(for target: SoundTarget, caption: String?, hasSound: Bool) -> some View {
        VStack(alignment: .leading) {
            if let caption, !caption.isEmpty { Text(verbatim: caption) }
            TextField("media.cue", text: Binding(get: { captions[target] ?? caption ?? "" }, set: { captions[target] = $0 }))
            Button(soundTarget == target && recorder.isRecording ? "media.finishSound" : "media.recordSound") {
                recordSound(for: target, caption: captions[target] ?? caption ?? "")
            }.disabled(saving || (soundTarget != nil && (soundTarget != target || !recorder.isRecording)))
            if hasSound {
                Button("media.playSound") { playSound(for: target) }.disabled(soundTarget != nil || saving)
                Button("media.removeSound", role: .destructive) { removeSound(from: target) }
                    .disabled(soundTarget != nil || saving)
            }
        }.buttonStyle(.pirikuraGlass)
    }

    private func sourceCanvas(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 285)
            .overlay {
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                            guard let source else { return }
                            let ratio = min(geometry.size.width / image.size.width, geometry.size.height / image.size.height)
                            let box = CGRect(
                                x: (geometry.size.width - image.size.width * ratio) / 2,
                                y: (geometry.size.height - image.size.height * ratio) / 2,
                                width: image.size.width * ratio, height: image.size.height * ratio
                            )
                            func normalize(_ position: CGPoint) -> CGPoint {
                                CGPoint(x: max(0, min(1, (position.x - box.minX) / box.width)),
                                        y: max(0, min(1, (position.y - box.minY) / box.height)))
                            }
                            let first = normalize(value.startLocation)
                            let last = normalize(value.location)
                            if brush == .select {
                                marks = []
                                let rectangle = CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                                                       width: abs(first.x - last.x), height: abs(first.y - last.y))
                                run(source, point: last, selection: rectangle.width > 0.03 && rectangle.height > 0.03 ? rectangle : nil)
                            } else {
                                marks.append(MaskMark(from: first, to: last, restore: brush == .restore))
                                run(source, point: nil, selection: nil, reuseMask: true)
                            }
                        })
                }
            }
            .accessibilityLabel(Text("scan.source"))
    }

    private func assign(_ bytes: Data) {
        guard bytes.count <= 32 * 1024 * 1024, UIImage(data: bytes) != nil else { status = "error.import"; return }
        cancelSound()
        draftSound = nil
        captions[.draft] = nil
        source = bytes
        mask = nil
        baseMask = nil
        marks = []
        run(bytes, point: nil, selection: nil)
    }

    private func run(_ bytes: Data, point: CGPoint?, selection: CGRect?, reuseMask: Bool = false) {
        cancel()
        let id = generation
        let edits = marks
        let oldMask = reuseMask ? baseMask : nil
        status = nil
        variants = [:]
        work = Task {
            let rendered = await Task.detached(priority: .userInitiated) {
                try? ObjectRender.make(bytes, point: point, selection: selection, existingMask: oldMask, marks: edits)
            }.value
            guard generation == id, !Task.isCancelled else { return }
            work = nil
            if let rendered {
                baseMask = rendered.baseMask
                mask = rendered.mask
                variants = rendered.variants
                if rendered.manual { status = "scan.manual" }
            } else { status = "scan.failed" }
        }
    }

    private func cancel() {
        generation = UUID()
        work?.cancel()
        work = nil
    }

    private func readLibrary() async {
        do { library = try await Self.elements.list() }
        catch { status = "error.draft" }
    }

    private func saveObject() {
        guard let source, let mask, !variants.isEmpty else { return }
        let visuals = variants
        let sound = draftSound
        saveLibraryChange {
            _ = try await Self.elements.save(original: source, mask: mask, variants: visuals, sound: sound)
        }
    }

    private func reuse(_ object: ScannedElement, includeSound: Bool) {
        let variant = style
        Task {
            do {
                let selection = try await Self.elements.selection(object.id, style: variant, includeSound: includeSound)
                insert(selection.artwork, selection.sound)
            } catch { status = "error.import" }
        }
    }

    private func saveLibraryChange(_ mutation: @escaping () async throws -> Void) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await mutation()
                await readLibrary()
                status = "scan.saved"
            } catch { status = "error.draft" }
        }
    }

    private func recordSound(for target: SoundTarget, caption: String) {
        if soundTarget == target, recorder.isRecording {
            let bytes = recorder.finish()
            soundTarget = nil
            soundRequest = nil
            guard let bytes, !bytes.isEmpty else { status = "media.failed"; return }
            let clip = ElementSound(data: bytes, caption: String(caption.prefix(200)))
            switch target {
            case .draft: draftSound = clip
            case let .saved(id): saveLibraryChange { try await Self.elements.replaceSound(clip, of: id) }
            }
            return
        }
        guard soundTarget == nil else { return }
        playbackRequest = nil
        player?.stop()
        soundTarget = target
        let request = UUID()
        soundRequest = request
        Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard soundRequest == request else { return }
            guard granted else { soundTarget = nil; soundRequest = nil; status = "media.micDenied"; return }
            do { try recorder.start() }
            catch { soundTarget = nil; soundRequest = nil; status = "media.failed" }
        }
    }

    private func playSound(for target: SoundTarget) {
        let request = UUID()
        playbackRequest = request
        Task {
            do {
                let sound = switch target {
                case .draft: draftSound
                case let .saved(id): try await Self.elements.sound(id)
                }
                guard let sound, playbackRequest == request, soundTarget == nil else { return }
                player?.stop()
                try AVAudioSession.sharedInstance().setCategory(.playback)
                player = try AVAudioPlayer(data: sound.data)
                player?.play()
            } catch { status = "media.failed" }
        }
    }

    private func removeSound(from target: SoundTarget) {
        playbackRequest = nil
        player?.stop()
        switch target {
        case .draft: draftSound = nil
        case let .saved(id): saveLibraryChange { try await Self.elements.removeSound(from: id) }
        }
    }

    private func cancelSound() {
        soundRequest = nil
        playbackRequest = nil
        soundTarget = nil
        recorder.cancel()
        player?.stop()
    }
}

enum ObjectRender {
    struct Result: Sendable {
        let baseMask: Data
        let mask: Data
        let variants: [PirikuraCore.ObjectStyle: Data]
        let manual: Bool
    }

    private static var context: CIContext { GPU.context }

    fileprivate static func make(
        _ bytes: Data, point: CGPoint?, selection: CGRect?, existingMask: Data?, marks: [MaskMark]
    ) throws -> Result {
        guard let original = UIImage(data: bytes) else { throw CameraFailure.invalidPhoto }
        let ratio = min(1, 1200 / max(original.size.width, original.size.height))
        let size = CGSize(width: original.size.width * ratio, height: original.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            original.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let photo = normalized.cgImage else { throw CameraFailure.invalidPhoto }
        let bounds = CGRect(origin: .zero, size: size)
        let recognized = selection == nil && existingMask == nil ? try? visionMask(photo, point: point) : nil
        let base = existingMask.flatMap(UIImage.init(data:)) ?? recognized ?? UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            drawing.cgContext.setFillColor(UIColor.black.cgColor)
            drawing.cgContext.fill(bounds)
            if let selection {
                drawing.cgContext.setFillColor(UIColor.white.cgColor)
                drawing.cgContext.fill(CGRect(x: selection.minX * size.width, y: selection.minY * size.height,
                                             width: selection.width * size.width, height: selection.height * size.height))
            }
        }
        let edited = UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            base.draw(in: bounds)
            for mark in marks {
                let ink: UIColor = mark.restore ? .white : .black
                let from = CGPoint(x: mark.from.x * size.width, y: mark.from.y * size.height)
                let to = CGPoint(x: mark.to.x * size.width, y: mark.to.y * size.height)
                let width = size.width * 0.06
                drawing.cgContext.setStrokeColor(ink.cgColor)
                drawing.cgContext.setFillColor(ink.cgColor)
                drawing.cgContext.setLineCap(.round)
                drawing.cgContext.setLineWidth(width)
                drawing.cgContext.fillEllipse(in: CGRect(x: from.x - width / 2, y: from.y - width / 2, width: width, height: width))
                drawing.cgContext.move(to: from)
                drawing.cgContext.addLine(to: to)
                drawing.cgContext.strokePath()
            }
        }
        guard let editedCG = edited.cgImage, let baseBytes = base.pngData(), let maskBytes = edited.pngData() else {
            throw CameraFailure.invalidPhoto
        }
        let image = CIImage(cgImage: photo)
        let mask = CIImage(cgImage: editedCG)
        var rendered: [PirikuraCore.ObjectStyle: Data] = [:]
        for style in PirikuraCore.ObjectStyle.allCases {
            let cutout = styledCutout(style, image: image, mask: mask)
            if let pixels = context.createCGImage(cutout, from: image.extent), let png = UIImage(cgImage: pixels).pngData() {
                rendered[style] = png
            }
        }
        return Result(baseMask: baseBytes, mask: maskBytes, variants: rendered, manual: recognized == nil && existingMask == nil && selection == nil)
    }

    static func restyle(_ layer: Layer, media: [MediaReference: Data], as style: PirikuraCore.ObjectStyle, limit: CGFloat? = nil) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image: UIImage
        switch layer.content {
        case let .image(reference):
            guard let data = media[reference], let original = UIImage(data: data) else { return nil }
            if let limit, max(original.size.width, original.size.height) > limit {
                let ratio = limit / max(original.size.width, original.size.height)
                let size = CGSize(width: original.size.width * ratio, height: original.size.height * ratio)
                image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    original.draw(in: CGRect(origin: .zero, size: size))
                }
            } else { image = original }
        case let .sticker(symbol):
            let size = CGSize(width: 420, height: 420)
            image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                let text = NSAttributedString(string: symbol, attributes: [
                    .font: UIFont.systemFont(ofSize: 275), .foregroundColor: StripRenderer.color(layer.color),
                ])
                let measure = text.size()
                text.draw(at: CGPoint(x: (size.width - measure.width) / 2, y: (size.height - measure.height) / 2))
            }
        default:
            return nil
        }
        guard let photo = image.cgImage else { return nil }
        let source = CIImage(cgImage: photo)
        let alpha = CIVector(x: 0, y: 0, z: 0, w: 1)
        let mask = source.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": alpha, "inputGVector": alpha, "inputBVector": alpha,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": alpha,
        ])
        let changed = styledCutout(style, image: source, mask: mask)
        guard let pixels = context.createCGImage(changed, from: source.extent) else { return nil }
        return UIImage(cgImage: pixels).pngData()
    }

    private static func visionMask(_ photo: CGImage, point: CGPoint?) throws -> UIImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: photo)
        try handler.perform([request])
        guard let observation = request.results?.first, let first = observation.allInstances.first else {
            throw CameraFailure.invalidPhoto
        }
        let instance: Int
        if let point {
            let labels = observation.instanceMask
            CVPixelBufferLockBaseAddress(labels, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
            let width = CVPixelBufferGetWidth(labels)
            let height = CVPixelBufferGetHeight(labels)
            let x = min(width - 1, Int(CGFloat(width) * point.x))
            let y = min(height - 1, Int(CGFloat(height) * point.y))
            guard let address = CVPixelBufferGetBaseAddress(labels) else { throw CameraFailure.invalidPhoto }
            instance = Int(address.load(fromByteOffset: y * CVPixelBufferGetBytesPerRow(labels) + x, as: UInt8.self))
            guard observation.allInstances.contains(instance) else { throw CameraFailure.invalidPhoto }
        } else { instance = first }
        let raw = try observation.generateScaledMaskForImage(forInstances: IndexSet(integer: instance), from: handler)
        let mask = CIImage(cvPixelBuffer: raw)
        guard let pixels = context.createCGImage(mask, from: mask.extent) else { throw CameraFailure.invalidPhoto }
        return UIImage(cgImage: pixels)
    }

    private static func styledCutout(_ style: PirikuraCore.ObjectStyle, image: CIImage, mask: CIImage) -> CIImage {
        let transparent = CIImage(color: .clear).cropped(to: image.extent)
        let parameters = [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: transparent]
        let front = filter(style, image).applyingFilter("CIBlendWithMask", parameters: parameters)
        guard style == .depthEffect else { return front }

        // Offset tinted copies of the selected silhouette to give the photo a flat extruded edge.
        let tint = CIImage(color: CIColor(red: 0.22, green: 0.12, blue: 0.27)).cropped(to: image.extent)
        let silhouette = tint.applyingFilter("CIBlendWithMask", parameters: parameters)
        let step = min(image.extent.width, image.extent.height) * 0.006
        var edge = transparent
        for layer in (1...6).reversed() {
            let offset = CGFloat(layer) * step
            edge = silhouette.transformed(by: CGAffineTransform(translationX: offset, y: -offset)).composited(over: edge)
        }
        return front.composited(over: edge).cropped(to: image.extent)
    }

    private static func filter(_ style: PirikuraCore.ObjectStyle, _ image: CIImage) -> CIImage {
        let mono = image.applyingFilter("CIPhotoEffectMono")
        switch style {
        case .original, .depthEffect:
            return image
        case .sketch:
            return mono.applyingFilter("CILineOverlay", parameters: ["inputEdgeIntensity": 0.65, "inputThreshold": 0.06])
        case .anime:
            return image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5])
                .applyingFilter("CIColorPosterize", parameters: ["inputLevels": 9.0])
                .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 3, kCIInputIntensityKey: 1.1])
        case .clipArt:
            return image.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.06, "inputSharpness": 0.1])
                .applyingFilter("CIColorPosterize", parameters: ["inputLevels": 4.0])
        case .manga:
            return mono.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 2.1])
                .applyingFilter("CIColorPosterize", parameters: ["inputLevels": 3.0])
        case .clay:
            return image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 2.2])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.84, kCIInputContrastKey: 0.91])
                .cropped(to: image.extent)
        }
    }
}

private struct ObjectCamera: UIViewControllerRepresentable {
    let completion: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let completion: (Data?) -> Void
        init(completion: @escaping (Data?) -> Void) { self.completion = completion }

        func imagePickerController(
            _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let image = info[.originalImage] as? UIImage
            completion(image?.jpegData(compressionQuality: 0.96))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
    }
}
