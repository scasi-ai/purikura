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
    /// The live preview: soft skin, brightness and auto-enhance; cheap enough for every frame.
    static func preview(_ image: CIImage, _ settings: BeautySettings) -> CIImage {
        let v = settings.resolved
        var out = image
        if v.skin > 0 {
            let soft = image.clampedToExtent().applyingGaussianBlur(sigma: 3 + v.skin * 5).cropped(to: image.extent)
            out = soft.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(v.skin * 0.45))])
                .composited(over: image)
        }
        if v.bright > 0 { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: v.bright * 0.5]) }
        if settings.autoEnhance {
            out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.25])
                .applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.3, "inputHighlightAmount": 0.95])
        }
        return out.cropped(to: image.extent)
    }

    /// The full still: everything in the preview, plus bigger eyes and a slimmer face from the face's landmarks.
    static func still(_ image: CIImage, _ settings: BeautySettings) -> CIImage {
        var out = preview(image, settings)
        let v = settings.resolved
        guard v.eyes > 0 || v.face > 0 else { return out }
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(ciImage: image).perform([request])
        let extent = image.extent
        for face in request.results ?? [] {
            let box = face.boundingBox
            let w = box.width * extent.width
            func point(_ p: CGPoint) -> CIVector {
                CIVector(x: extent.minX + (box.minX + p.x * box.width) * extent.width, y: extent.minY + (box.minY + p.y * box.height) * extent.height)
            }
            if v.eyes > 0, let left = face.landmarks?.leftPupil?.normalizedPoints.first, let right = face.landmarks?.rightPupil?.normalizedPoints.first {
                for eye in [left, right] {
                    out = out.applyingFilter("CIBumpDistortion", parameters: [
                        kCIInputCenterKey: point(eye), kCIInputRadiusKey: w * 0.14, kCIInputScaleKey: v.eyes * 0.35,
                    ])
                }
            }
            if v.face > 0 {
                out = out.applyingFilter("CIPinchDistortion", parameters: [
                    kCIInputCenterKey: point(CGPoint(x: 0.5, y: 0.25)), kCIInputRadiusKey: w * 0.75, kCIInputScaleKey: v.face * 0.18,
                ])
            }
        }
        return out.cropped(to: extent)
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
