import CoreImage
import PencilKit
import PirikuraCore
import SwiftUI

/// AI art styles, all on the phone (owner decision). Core Image looks run everywhere; Image Playground styles appear
/// only where Apple Intelligence can really create images, and elsewhere Comic and Pop art stand in for them
/// (boards "On phones without Apple Intelligence"), so the control is never dead.
enum ArtStyle: String, CaseIterable, Identifiable {
    case anime, sketch, watercolour, oil, cartoon, playgroundAnimation, playgroundIllustration, comic, popArt
    var id: String { rawValue }

    var title: LocalizedStringKey { LocalizedStringKey("pk.style." + String(describing: rawValue)) }
    var needsPlayground: Bool { self == .playgroundAnimation || self == .playgroundIllustration }
    /// The on-device stand-ins for the Playground styles.
    var isStandIn: Bool { self == .comic || self == .popArt }

    @MainActor static var available: [ArtStyle] {
        let playground = AppleImageMaker.isAvailable
        return allCases.filter { $0.needsPlayground ? playground : $0.isStandIn ? !playground : true }
    }

    /// On-device looks.
    func apply(_ image: CIImage) -> CIImage {
        let e = image.extent
        switch self {
        case .anime:
            let flat = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 7])
                .applyingFilter("CIVibrance", parameters: ["inputAmount": 0.8])
            let lines = image.applyingFilter("CILineOverlay", parameters: ["inputEdgeIntensity": 0.8, "inputThreshold": 0.15])
            return lines.composited(over: flat).cropped(to: e)
        case .sketch:
            return image.applyingFilter("CIPhotoEffectNoir").applyingFilter("CILineOverlay")
                .composited(over: CIImage(color: .white).cropped(to: e)).cropped(to: e)
        case .watercolour:
            return image.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: 8, kCIInputIntensityKey: 0.6])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.75, kCIInputBrightnessKey: 0.06]).cropped(to: e)
        case .oil:
            return image.applyingGaussianBlur(sigma: 2).applyingFilter("CIColorPosterize", parameters: ["inputLevels": 10])
                .applyingFilter("CIVibrance", parameters: ["inputAmount": 0.5]).cropped(to: e)
        case .cartoon:
            return image.applyingFilter("CIComicEffect").composited(over: image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 6]))
                .cropped(to: e)
        case .comic:
            return image.applyingFilter("CIComicEffect").cropped(to: e)
        case .popArt:
            // Bold flat colour with a halftone dot screen softly over it.
            let flat = image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 4])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.9, kCIInputContrastKey: 1.15])
            let dots = image.applyingFilter("CIDotScreen", parameters: [kCIInputWidthKey: max(6, e.width / 120), "inputSharpness": 0.6])
            return dots.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: flat]).cropped(to: e)
        case .playgroundAnimation, .playgroundIllustration:
            return image
        }
    }
}

/// The 🪄 AI tool (boards "AI art styles", "AI background"): a style for this shot or all shots, or a background
/// made from a description.
struct AIToolSheet: View {
    let controller: SessionController
    let shot: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var tab = 0
    @State private var prompt = ""
    @State private var working = false
    @State private var failed = false
    @State private var picked: ArtStyle?
    @State private var choices: [Data] = []
    @State private var thumbs: [String: UIImage] = [:]

    var body: some View {
        NavigationStack { Group {
            Form {
                Picker("pk.ai", selection: $tab) {
                    Text("pk.ai.styles").tag(0)
                    Text("pk.ai.background").tag(1)
                }
                .adaptiveSegmented()
                if tab == 0 {
                    // Each style shown on your own shot (boards 7.4 "AI art styles"): three to a row, square, the
                    // chosen one ringed in pop, its name under it.
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.xs), count: 3), spacing: PKSpace.xs) {
                        ForEach(ArtStyle.available) { style in
                            Button { picked = style } label: {
                                VStack(spacing: 2) {
                                    Color.clear.aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            if let thumb = thumbs[style.rawValue] { Image(uiImage: thumb).resizable().scaledToFill() }
                                            else { Image(systemName: style.needsPlayground ? "apple.intelligence" : "wand.and.stars").pkFont(.title) }
                                        }
                                        .background(theme.chipSoft)
                                        .clipShape(RoundedRectangle(cornerRadius: PKRadius.s))
                                        .overlay(RoundedRectangle(cornerRadius: PKRadius.s).strokeBorder(picked == style ? theme.pop : .clear, lineWidth: 3))
                                    Text(style.title).pkFont(.micro).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(picked == style ? .isSelected : [])
                        }
                    }
                    if let picked {
                        // Board `row2`: the secondary choice left, the main one right (1 : 1.3).
                        PKSplitRow {
                            Button { Task { await apply(picked, all: true) } } label: { Text("pk.allShots").frame(maxWidth: .infinity) }
                                .buttonStyle(.pkSecondary)
                            Button { Task { await apply(picked, all: false) } } label: { Text("pk.filters.thisShot").frame(maxWidth: .infinity) }
                                .buttonStyle(.pkPrimary)
                        }
                    }
                    Button("pk.ai.noStyle") { controller.edit { $0.setStyle(nil, on: shot, by: $1) }; dismiss() }
                    if !AppleImageMaker.isAvailable { Text("pk.ai.noPlayground").pkFont(.caption) }
                } else {
                    TextField("pk.ai.describe", text: $prompt)
                    Button("pk.ai.make") { Task { await makeBackground() } }.disabled(prompt.isEmpty || working)
                    // Pick one of three (boards 7.4 "AI background").
                    if !choices.isEmpty {
                        HStack(spacing: PKSpace.xs) {
                            ForEach(choices.indices, id: \.self) { k in
                                Button {
                                    let ref = controller.storeImage(choices[k])
                                    controller.edit { $0.setBackground("img.\(ref)", on: shot, by: $1) }
                                    dismiss()
                                } label: {
                                    if let image = UIImage(data: choices[k]) {
                                        Image(uiImage: image).resizable().scaledToFill().frame(height: 120).frame(maxWidth: .infinity).clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: PKRadius.s))
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !AppleImageMaker.isAvailable { Text("pk.ai.noPlaygroundBackground").pkFont(.caption) }
                }
                if working { ProgressView("pk.ai.working") }
                if failed { Text("pk.ai.failed").pkFont(.caption) }
            }
            .purikuraForm()
            .navigationTitle("pk.ai").navigationBarTitleDisplayMode(.inline)
            .task { await PlaygroundEligibility.shared.check() }
            .task {
                guard let base = controller.baseThumbnail(shot) else { return }
                thumbs = await Task.detached(priority: .userInitiated) { () -> [String: UIImage] in
                    var out: [String: UIImage] = [:]
                    let input = CIImage(cgImage: base)
                    for style in ArtStyle.allCases where !style.needsPlayground {
                        if let cg = GPU.cgImage(style.apply(input), from: input.extent) { out[style.rawValue] = UIImage(cgImage: cg) }
                    }
                    return out
                }.value
            }
        }.pkBackdrop() }
    }

    private func apply(_ style: ArtStyle, all: Bool) async {
        working = true; failed = false
        controller.aiWorking = "pk.ai.applying"
        defer { working = false; controller.aiWorking = nil }
        if style.needsPlayground {
            // Image Playground draws each shot from its own photo, so "All shots" makes one picture per shot (this shot
            // first, so it shows soonest). The style goes only on shots that got a picture; the rest keep their look.
            let targets = all ? [shot] + controller.shotIndices.filter { $0 != shot } : [shot]
            var made: [Int] = []
            for target in targets {
                guard let reference = controller.photo(target)?.cgImage,
                      let data = await AppleImageMaker.image(prompt: "purikura photo", style: style == .playgroundAnimation ? .animation : .illustration, reference: reference)
                else { continue }
                controller.storeStyleImage(data, for: target, style: style.rawValue)
                made.append(target)
            }
            guard !made.isEmpty else { failed = true; return }
            if all {
                controller.edit { doc, me in doc.setStyle(style.rawValue, onShots: made, by: me) }
                dismiss()
                return
            }
        }
        controller.edit { doc, me in
            if all { doc.setStyleOnAllShots(style.rawValue, shotCount: controller.shotIndices.count, by: me) } else { doc.setStyle(style.rawValue, on: shot, by: me) }
        }
        dismiss()
    }

    private func makeBackground() async {
        working = true; failed = false; choices = []
        controller.aiWorking = "pk.ai.makingBackground"
        defer { working = false; controller.aiWorking = nil }
        var made: [Data] = []
        for style in [AppleImageMaker.Style.illustration, .animation, .sketch] {
            if let data = await AppleImageMaker.image(prompt: prompt, style: style, reference: nil) { made.append(data) }
        }
        if made.isEmpty { failed = true } else { choices = made }
    }
}

/// Handwritten text with a finger or Apple Pencil (boards "Handwritten text").
struct HandwriteSheet: View {
    let place: (Data) -> Void
    @Environment(\.themePack) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var drawing = PKDrawing()

    var body: some View {
        NavigationStack { Group {
            // Boards "Handwritten text": a dashed writing box.
            PencilCanvas(drawing: $drawing)
                .frame(maxWidth: .infinity, maxHeight: 260)
                .background(theme.field, in: RoundedRectangle(cornerRadius: PKRadius.s))
                .overlay(RoundedRectangle(cornerRadius: PKRadius.s).strokeBorder(theme.chipSoft, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).allowsHitTesting(false))
                .padding()
                .navigationTitle("pk.handwrite").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("pk.place") {
                            let bounds = drawing.bounds.insetBy(dx: -8, dy: -8)
                            if !drawing.strokes.isEmpty, let png = drawing.image(from: bounds, scale: 3).pngData() { place(png) }
                            dismiss()
                        }
                        .disabled(drawing.strokes.isEmpty)
                    }
                }
        }.pkBackdrop() }
    }
}

extension WorldScene {
    var title: LocalizedStringKey { LocalizedStringKey("pk.world." + String(describing: rawValue)) }
}
