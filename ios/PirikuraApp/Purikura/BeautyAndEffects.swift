import PirikuraCore
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import Vision

/// Beauty (boards §7.2 and round 2): a level (Off, Natural by default, Kawaii, Max) plus optional fine-tuning, and
/// smart auto-enhance. Applied on this phone only; friends only ever receive the finished cut-out.
struct BeautySettings: Codable, Equatable {
    enum Level: String, Codable, CaseIterable, Identifiable { case off, natural, kawaii, max; var id: String { rawValue } }

    var level: Level = .natural
    /// 0…1 adjustments on top of the level; nil means "use the level's default".
    var skin: Double?
    var eyes: Double?
    var faceShape: Double?
    var brightness: Double?
    var autoEnhance = true

    var resolved: (skin: Double, eyes: Double, face: Double, bright: Double) {
        let base: (Double, Double, Double, Double) = switch level {
        case .off: (0, 0, 0, 0)
        case .natural: (0.35, 0.15, 0.1, 0.2)
        case .kawaii: (0.6, 0.45, 0.3, 0.35)
        case .max: (0.85, 0.7, 0.5, 0.5)
        }
        return (skin ?? base.0, eyes ?? base.1, faceShape ?? base.2, brightness ?? base.3)
    }

    static func load() -> BeautySettings {
        guard let data = UserDefaults.standard.data(forKey: "pk.beautySettings"),
              let value = try? JSONDecoder().decode(BeautySettings.self, from: data) else { return BeautySettings() }
        return value
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "pk.beautySettings") }
}

enum Beauty {
    /// One face's geometry (pixel space, matching the image's own extent), kept to just what the effects need so
    /// the same detection can drive the live preview and the exported still with identical results.
    struct Face {
        let confidence: Float
        /// Vision's whole-face box.
        let boundingBox: CGRect
        let leftEye: [CGPoint]
        let rightEye: [CGPoint]
        let outerLips: [CGPoint]
    }

    /// Below this, a detection is treated as no face at all rather than risk warping something that might not
    /// be one.
    static let minFaceConfidence: Float = 0.5

    /// Detects faces with landmarks in `image`'s own pixel space. Low-confidence results are dropped; an empty
    /// array must be treated by callers exactly like "no face in frame", never like "skip the check".
    static func faces(in image: CIImage) -> [Face] {
        let origin = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let request = VNDetectFaceLandmarksRequest()
        #if targetEnvironment(simulator)
        // The Simulator can't create Vision's default inference context, which would read as "no face" in every photo.
        // On the CPU it finds the face, though its landmarks are off; a device or a Mac is needed to judge placement.
        if let cpu = try? request.supportedComputeStageDevices[.main]?.first(where: { if case .cpu = $0 { true } else { false } }) {
            request.setComputeDevice(cpu, for: .main)
        }
        #endif
        guard (try? VNImageRequestHandler(ciImage: origin).perform([request])) != nil else { return [] }
        let size = image.extent.size
        return (request.results ?? []).compactMap { face in
            guard face.confidence >= minFaceConfidence, let landmarks = face.landmarks else { return nil }
            let box = face.boundingBox
            let rect = CGRect(x: image.extent.minX + box.minX * size.width, y: image.extent.minY + box.minY * size.height,
                               width: box.width * size.width, height: box.height * size.height)
            func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                (region?.pointsInImage(imageSize: size) ?? []).map { CGPoint(x: $0.x + image.extent.minX, y: $0.y + image.extent.minY) }
            }
            return Face(confidence: face.confidence, boundingBox: rect, leftEye: points(landmarks.leftEye),
                        rightEye: points(landmarks.rightEye), outerLips: points(landmarks.outerLips))
        }
    }

    /// The one effect contract: live preview and the exported still both call this with the same settings and
    /// the same kind of face geometry, so what you see while shooting is what you get afterwards. Pass an empty
    /// `faces` for "no face detected" — every face-dependent effect is then a clean no-op, never a guess.
    static func apply(_ image: CIImage, _ settings: BeautySettings, faces: [Face]) -> CIImage {
        let v = settings.resolved
        var out = image
        if v.skin > 0 { out = skin(out, faces: faces, amount: v.skin) }
        if v.eyes > 0 { out = eyes(out, faces: faces, amount: v.eyes) }
        if v.face > 0 { out = faceShape(out, faces: faces, amount: v.face) }
        if v.bright > 0 { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: v.bright * 0.5]) }
        if settings.autoEnhance {
            out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.25])
                .applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.3, "inputHighlightAmount": 0.95])
        }
        return out.cropped(to: image.extent)
    }

    // MARK: Skin

    /// Softens texture inside each face only; eyes, lips and everything outside the face (hair included) are
    /// untouched. A no-op without a detected face, instead of smoothing the whole frame.
    private static func skin(_ image: CIImage, faces: [Face], amount: Double) -> CIImage {
        guard !faces.isEmpty else { return image }
        let soften = image.clampedToExtent().applyingGaussianBlur(sigma: 1.5 + amount * 3.5).cropped(to: image.extent)
        let styled = soften.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount * 0.45))])
            .composited(over: image)
        var out = image
        for face in faces {
            guard let mask = faceMask(for: face, in: image.extent) else { continue }
            out = styled.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: out, kCIInputMaskImageKey: mask])
        }
        return out.cropped(to: image.extent)
    }

    // MARK: Eyes

    /// A localized, masked bump on each eye alone: the warp can only ever show up inside that eye's own
    /// silhouette, never on the brow, cheek or eyelid crease around it.
    private static func eyes(_ image: CIImage, faces: [Face], amount: Double) -> CIImage {
        guard !faces.isEmpty else { return image }
        var out = image
        for face in faces {
            for eye in [face.leftEye, face.rightEye] {
                guard let box = bounds(of: eye), box.width > 1, box.height > 1, let mask = eyeMask(for: eye, in: image.extent) else { continue }
                let widened = out.applyingFilter("CIBumpDistortion", parameters: [
                    kCIInputCenterKey: CIVector(x: box.midX, y: box.midY),
                    kCIInputRadiusKey: max(box.width, box.height) * 0.9, kCIInputScaleKey: amount * 0.35,
                ]).cropped(to: image.extent)
                out = widened.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: out, kCIInputMaskImageKey: mask])
            }
        }
        return out.cropped(to: image.extent)
    }

    // MARK: Face shape

    /// A masked pinch toward a point at cheek height: the mask keeps the warp inside the face oval (so it never
    /// reaches hair or background) and cuts the eyes and lips back out of it (so expression is never touched).
    private static func faceShape(_ image: CIImage, faces: [Face], amount: Double) -> CIImage {
        guard !faces.isEmpty else { return image }
        var out = image
        for face in faces {
            guard let mask = faceMask(for: face, in: image.extent) else { continue }
            let box = face.boundingBox
            let center = CGPoint(x: box.midX, y: box.minY + box.height * 0.32)
            let pinched = out.applyingFilter("CIPinchDistortion", parameters: [
                kCIInputCenterKey: CIVector(cgPoint: center),
                kCIInputRadiusKey: max(box.width, box.height) * 0.6, kCIInputScaleKey: amount * 0.22,
            ]).cropped(to: image.extent)
            out = pinched.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: out, kCIInputMaskImageKey: mask])
        }
        return out.cropped(to: image.extent)
    }

    // MARK: Masks

    /// The face, as a soft oval inscribed in its bounding box, with the eyes and lips cut back out so skin and
    /// face-shape effects never touch them (and never reach past the box into hair or background).
    private static func faceMask(for face: Face, in extent: CGRect) -> CIImage? {
        guard var base = oval(fitting: face.boundingBox, inset: 0.04, feather: 0.14, in: extent) else { return nil }
        // Eyes are thin slits, so they need generous padding to cover the lids and lashes. Lips are already a full
        // shape: the same padding there would cover most of the lower face and cancel the face-shape effect.
        for (region, padX, padY) in [(face.leftEye, 0.45, 0.8), (face.rightEye, 0.45, 0.8), (face.outerLips, 0.2, 0.3)] as [([CGPoint], CGFloat, CGFloat)] {
            guard let box = bounds(of: region) else { continue }
            let padded = box.insetBy(dx: -box.width * padX, dy: -box.height * padY)
            guard let cut = oval(fitting: padded, inset: 0, feather: 0.3, in: extent) else { continue }
            base = subtracting(cut, from: base)
        }
        return base
    }

    /// One eye's own soft oval, padded a little beyond its contour so the bump has somewhere to push into.
    private static func eyeMask(for eye: [CGPoint], in extent: CGRect) -> CIImage? {
        guard let box = bounds(of: eye) else { return nil }
        let padded = box.insetBy(dx: -box.width * 0.55, dy: -box.height * 1.1)
        return oval(fitting: padded, inset: 0, feather: 0.4, in: extent)
    }

    /// An oval mask (white inside, feathering to black at the edge) fit to `rect`. The gradient is made at the oval's
    /// real size and place: a shared unit gradient told apart only by its transform renders wrongly once several are
    /// combined in one Core Image graph (the second eye cancelled the first, so Eyes did nothing at all).
    private static func oval(fitting rect: CGRect, inset: CGFloat, feather: CGFloat, in extent: CGRect) -> CIImage? {
        let w = rect.width * (1 - inset), h = rect.height * (1 - inset)
        let radius = max(w, h) / 2
        guard w > 1, h > 1, let base = CIFilter(name: "CIRadialGradient", parameters: [
            kCIInputCenterKey: CIVector(x: rect.midX, y: rect.midY),
            "inputRadius0": radius * (1 - feather), "inputRadius1": radius,
            "inputColor0": CIColor.white, "inputColor1": CIColor.black,
        ])?.outputImage else { return nil }
        let squash = CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
            .concatenating(CGAffineTransform(scaleX: w / (radius * 2), y: h / (radius * 2)))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
        return base.transformed(by: squash).cropped(to: extent)
    }

    /// `base` with `cut` removed (`base AND NOT cut`, both treated as 0...1 masks).
    private static func subtracting(_ cut: CIImage, from base: CIImage) -> CIImage {
        base.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: cut.applyingFilter("CIColorInvert")])
    }

    private static func bounds(of points: [CGPoint]) -> CGRect? {
        guard let first = points.first else { return nil }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }
}

/// One place for the live face effects, 3D props and beauty (boards: AI face effects, 3D props, Beauty fine-tuning).
/// Face effects and props are face-tracked on this phone with the existing face sticker sets.
struct EffectsSheet: View {
    let camera: CameraController
    @Binding var beauty: BeautySettings
    @Binding var faceSet: FaceStickerSet?
    @Binding var colours: FaceColours
    @Binding var look: LookRecipe
    @Environment(\.themePack) private var theme
    @State private var still: CGImage?

    var body: some View {
        NavigationStack { Group {
            Form {
                Section("filters.title") {
                    FilterPicker(source: still, recipe: $look)
                }
                .panelRows()
                .onAppear { still = camera.preview }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: PKSpace.s) {
                            effect(nil, "circle.slash", "pk.effects.none")
                            ForEach(FaceStickerSet.allCases.filter { !$0.isProp || $0 == .cat }) { set in
                                effect(set, nil, LocalizedStringKey("pk.effects." + String(describing: set.rawValue)))
                            }
                            tile("🎨", "pk.effects.paint", on: colours.paint) { colours.paint.toggle() }
                            tile("💜", "pk.effects.hair", on: colours.hair != nil) { colours.hair = colours.hair == nil ? .pink : nil }
                        }
                    }
                    if colours.hair != nil {
                        HStack(spacing: PKSpace.s) {
                            ForEach(HairShade.allCases) { shade in
                                let (r, g, b) = shade.rgb
                                Button { colours.hair = shade } label: {
                                    Circle().fill(Color(red: r, green: g, blue: b)).frame(width: 30, height: 30)
                                        .overlay(Circle().strokeBorder(colours.hair == shade ? theme.pop : .white, lineWidth: 3))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(LocalizedStringKey("pk.effects.hair." + String(describing: shade.rawValue))))
                                .accessibilityAddTraits(colours.hair == shade ? .isSelected : [])
                            }
                        }
                    }
                } header: {
                    Text("pk.effects.faceLive")
                } footer: {
                    Text("pk.effects.faceLivePrivate")
                }
                .panelRows()
                Section("pk.effects.props") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: PKSpace.s) {
                            ForEach(FaceStickerSet.allCases.filter(\.isProp)) { set in
                                effect(set, nil, LocalizedStringKey("pk.effects." + String(describing: set.rawValue)), tile: true)
                            }
                        }
                    }
                }
                .panelRows()
                Section("pk.camera.light") {
                    HStack {
                        Image(systemName: "sun.min")
                        Slider(value: Binding(get: { Double(camera.exposureBias) }, set: { camera.setExposure(Float($0)) }), in: -2...2, step: 0.1)
                            .accessibilityLabel(Text("pk.camera.brightness"))
                        Image(systemName: "sun.max.fill")
                    }
                    if camera.hasTorch {
                        Toggle("pk.camera.fillLight", isOn: Binding(get: { camera.torchOn }, set: { camera.setTorch($0) }))
                    }
                }
                .panelRows()
                Section("pk.camera.lens") {
                    if camera.zoomPresets.count > 1 {
                        Picker("pk.camera.zoom", selection: Binding(get: { camera.zoom }, set: { camera.setZoom($0) })) {
                            ForEach(camera.zoomPresets, id: \.self) { Text(verbatim: "\($0.formatted())×").tag($0) }
                        }
                        .adaptiveSegmented()
                    }
                    Button("pk.camera.flip") { Task { await camera.toggle() } }
                    Toggle(LocalizedStringKey(camera.position == .front ? "pk.camera.screenFlash" : "pk.camera.flash"),
                           isOn: Binding(get: { camera.flashOn }, set: { camera.flashOn = $0 }))
                    if camera.centerStageAvailable {
                        Toggle("pk.camera.centerStage", isOn: Binding(get: { camera.centerStage }, set: { camera.centerStage = $0 }))
                    }
                }
                .panelRows()
                // Board beautyTune: the level, Reset on the right above the fine-tuning, smart auto-enhance, the four
                // sliders with their values, and the privacy note.
                Section("pk.beauty") {
                    PKSegmented(selection: $beauty.level,
                                options: BeautySettings.Level.allCases.map { (value: $0, title: LocalizedStringKey("pk.beauty." + $0.rawValue)) })
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(Text("pk.beauty"))
                    HStack {
                        Spacer(minLength: 0)
                        Button("pk.beauty.reset") { beauty = BeautySettings(level: beauty.level, autoEnhance: beauty.autoEnhance) }
                            .buttonStyle(.pkQuiet)
                    }
                    Toggle(isOn: $beauty.autoEnhance) { Label("pk.beauty.auto", glyph: "✨").pkFont(.bodyStrong) }
                    slider("pk.beauty.skin", \.skin, 0)
                    slider("pk.beauty.eyes", \.eyes, 1)
                    slider("pk.beauty.face", \.faceShape, 2)
                    slider("pk.beauty.bright", \.brightness, 3)
                    Text("pk.beauty.private").pkFont(.caption).pkSecondaryInk()
                }
                .panelRows()
            }
            .purikuraForm()
            .navigationTitle("pk.cameraOptions").navigationBarTitleDisplayMode(.inline)
        }.pkBackdrop() }
        .onChange(of: beauty) { _, value in value.save(); camera.beauty = value }
        .onChange(of: faceSet) { _, value in camera.faceSet = value }
        .onChange(of: colours) { _, value in camera.faceColours = value }
    }

    /// A face effect (board faceFx: a round glass button with a pop ring when on, the word under it) or, with `tile`,
    /// a 3D prop (board props3D: a rounded square tile).
    private func effect(_ set: FaceStickerSet?, _ symbol: String?, _ label: LocalizedStringKey, tile: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: tile ? PKRadius.s : 24, style: .continuous)
        return Button { faceSet = set } label: {
            VStack(spacing: PKSpace.xxs) {
                Group {
                    if let symbol { Image(systemName: symbol) } else { Text(verbatim: FaceStickerSet.preview(set)) }
                }
                .pkFont(.headline).frame(width: 48, height: 48)
                .background(shape.fill(theme.chip))
                .overlay(shape.strokeBorder(faceSet == set ? theme.pop : .clear, lineWidth: 3))
                Text(label).pkFont(.micro)
            }
            // The emoji is decoration: VoiceOver reads only the effect's name.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(faceSet == set ? .isSelected : [])
    }

    /// A face effect that isn't a sticker set (paint, hair colour): toggles on its own.
    private func tile(_ glyph: String, _ label: LocalizedStringKey, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: PKSpace.xxs) {
                Text(verbatim: glyph)
                    .pkFont(.headline).frame(width: 48, height: 48)
                    .background(Circle().fill(theme.chip))
                    .overlay(Circle().strokeBorder(on ? theme.pop : .clear, lineWidth: 3))
                Text(label).pkFont(.micro)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func slider(_ label: LocalizedStringKey, _ path: WritableKeyPath<BeautySettings, Double?>, _ index: Int) -> some View {
        let fallback = [beauty.resolved.skin, beauty.resolved.eyes, beauty.resolved.face, beauty.resolved.bright][index]
        return PKSliderRow(label, value: Binding(get: { beauty[keyPath: path] ?? fallback }, set: { beauty[keyPath: path] = $0 }), in: 0...1)
    }
}

extension FaceStickerSet {
    static func preview(_ set: FaceStickerSet?) -> String {
        switch set {
        case .glasses: "🕶️"
        case .bunny: "🐰"
        case .crown: "👑"
        case .blush: "🌸"
        case .hearts: "💖"
        case .cat: "🐱"
        case .sparkle: "✨"
        case .topHat: "🎩"
        case .ribbon: "🎀"
        case .bear: "🐻"
        case nil: ""
        }
    }
}
