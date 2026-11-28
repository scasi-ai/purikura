import CoreImage
import ImageIO
import PirikuraCore
import SwiftUI
import UIKit
import Vision
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: Effects

/// Messages-style finishes for stickers, rendered on the GPU from the sticker's own alpha.
enum StickerEffects {
    static func render(_ image: UIImage, effect: StickerEffect) -> UIImage {
        guard effect != .none, let pixels = image.cgImage else { return image }
        let source = CIImage(cgImage: pixels)
        let side = max(source.extent.width, source.extent.height)
        let pad = side * 0.09
        let canvas = source.extent.insetBy(dx: -pad, dy: -pad)
        let clear = CIImage(color: .clear).cropped(to: canvas)
        let padded = source.composited(over: clear)
        func silhouette(_ color: CIColor, alpha: Double = 1) -> CIImage {
            padded.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
                "inputBiasVector": CIVector(x: color.red, y: color.green, z: color.blue, w: 0),
            ])
        }
        func dilated(_ color: CIColor, radius: Double) -> CIImage {
            silhouette(color).applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius]).cropped(to: canvas)
        }
        func dropShadow(_ art: CIImage, radius: Double, opacity: Double) -> CIImage {
            let shadow = silhouette(CIColor(red: 0, green: 0, blue: 0), alpha: opacity).clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
                .transformed(by: CGAffineTransform(translationX: 0, y: -radius * 0.6))
                .cropped(to: canvas)
            return art.composited(over: shadow.composited(over: clear))
        }
        let border = side * 0.035
        let white = CIColor(red: 1, green: 1, blue: 1)
        let result: CIImage
        switch effect {
        case .none:
            result = padded
        case .outline:
            result = dropShadow(padded.composited(over: dilated(white, radius: border)), radius: border, opacity: 0.35)
        case .shadow:
            result = dropShadow(padded, radius: side * 0.03, opacity: 0.5)
        case .shiny:
            let foil = CIFilter(name: "CISmoothLinearGradient", parameters: [
                "inputPoint0": CIVector(x: canvas.minX, y: canvas.maxY), "inputPoint1": CIVector(x: canvas.maxX, y: canvas.minY),
                "inputColor0": CIColor(red: 1, green: 0.55, blue: 0.85), "inputColor1": CIColor(red: 0.45, green: 0.95, blue: 1),
            ])?.outputImage?.cropped(to: canvas) ?? padded
            let sheen = foil.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: padded])
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: padded])
            let sparkle = padded.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: side * 0.02, kCIInputIntensityKey: 0.8]).cropped(to: canvas)
            result = sheen.composited(over: sparkle).composited(over: dilated(white, radius: border * 0.6))
        case .puffy:
            let mask = silhouette(white).composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas))
            let height = mask.applyingFilter("CIHeightFieldFromMask", parameters: [kCIInputRadiusKey: side * 0.06])
            let ball = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: 80, y: 120), "inputRadius0": 10, "inputRadius1": 140,
                "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": CIColor(red: 0.55, green: 0.55, blue: 0.6),
            ])?.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
            let shaded = ball.map {
                height.applyingFilter("CIShadedMaterial", parameters: ["inputShadingImage": $0, kCIInputScaleKey: 8]).cropped(to: canvas)
            } ?? padded
            let puffed = shaded.applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: padded])
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: padded])
            result = dropShadow(puffed.composited(over: dilated(white, radius: border)), radius: border, opacity: 0.3)
        case .comic:
            let inked = padded.applyingFilter("CIComicEffect")
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: padded])
            result = inked.composited(over: dilated(CIColor(red: 0, green: 0, blue: 0), radius: border * 0.7))
        }
        guard let output = GPU.cgImage(result.cropped(to: canvas), from: canvas) else { return image }
        return UIImage(cgImage: output)
    }
}

// MARK: Genmoji, Memoji and sticker glyphs

enum StickerImport {
    /// The largest bitmap in an adaptive image glyph's multi-resolution image, as a PNG with alpha.
    static func png(fromGlyphImage data: Data, maxSide: CGFloat = 1024) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        var best: CGImage?
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            if image.width > best?.width ?? 0 { best = image }
        }
        guard let best else { return nil }
        let scale = min(1, maxSide / CGFloat(max(best.width, best.height)))
        if scale >= 1 { return UIImage(cgImage: best).pngData() }
        let size = CGSize(width: CGFloat(best.width) * scale, height: CGFloat(best.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            UIImage(cgImage: best).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Lifts the subject out of a generated or photographed image with Vision, so it works as a sticker.
    /// Returns the original as a PNG when nothing stands out.
    static func liftedPNG(_ data: Data, maxSide: CGFloat = 1024) -> Data? {
        guard let image = UIImage(data: data), let pixels = image.cgImage else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: pixels, orientation: .up)
        if (try? handler.perform([request])) != nil, let observation = request.results?.first,
           let buffer = try? observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: true),
           let lifted = GPU.cgImage(CIImage(cvPixelBuffer: buffer)) {
            return png(fromGlyphImage: UIImage(cgImage: lifted).pngData() ?? Data(), maxSide: maxSide)
        }
        return png(fromGlyphImage: image.pngData() ?? Data(), maxSide: maxSide)
    }
}

/// What the emoji keyboard produced: a character, or an image glyph (Genmoji, Memoji, a saved sticker).
enum StickerInput: Equatable {
    case emoji(String)
    case image(Data, String)
}

/// A text view that opens straight to the emoji keyboard and accepts Genmoji and stickers (iOS 18 adaptive image glyphs).
final class EmojiInputView: UITextView {
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
    }
}

struct EmojiStickerField: UIViewRepresentable {
    let received: ([StickerInput]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(received: received) }

    func makeUIView(context: Context) -> EmojiInputView {
        let view = EmojiInputView()
        view.font = .systemFont(ofSize: 34)
        view.backgroundColor = .secondarySystemBackground
        view.layer.cornerRadius = 12
        view.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "stickers.emojiField"
        if #available(iOS 18.0, *) { view.supportsAdaptiveImageGlyph = true }
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: EmojiInputView, context: Context) {}

    final class Coordinator: NSObject, UITextViewDelegate {
        let received: ([StickerInput]) -> Void
        init(received: @escaping ([StickerInput]) -> Void) { self.received = received }

        func textViewDidChange(_ view: UITextView) {
            // Leave composing Japanese or Korean input alone until it's committed.
            guard view.markedTextRange == nil, let text = view.attributedText, text.length > 0 else { return }
            var items: [StickerInput] = []
            func characters(_ value: String) {
                for character in value where !character.isWhitespace && !character.isNewline {
                    items.append(.emoji(String(character)))
                }
            }
            let whole = NSRange(location: 0, length: text.length)
            // Stickers that arrive as plain attachments (older keyboards, pasted images).
            text.enumerateAttribute(.attachment, in: whole) { value, _, _ in
                guard let attachment = value as? NSTextAttachment else { return }
                let image = attachment.image ?? attachment.fileWrapper?.regularFileContents.flatMap(UIImage.init(data:))
                    ?? attachment.contents.flatMap(UIImage.init(data:))
                if let png = image?.pngData() { items.append(.image(png, "")) }
            }
            if #available(iOS 18.0, *) {
                text.enumerateAttribute(.adaptiveImageGlyph, in: whole) { value, range, _ in
                    if let glyph = value as? NSAdaptiveImageGlyph {
                        if let png = StickerImport.png(fromGlyphImage: glyph.imageContent) {
                            items.append(.image(png, glyph.contentDescription))
                        }
                    } else {
                        characters(text.attributedSubstring(from: range).string)
                    }
                }
            } else {
                characters(text.string)
            }
            view.attributedText = NSAttributedString(string: "")
            if !items.isEmpty { received(items) }
        }
    }
}

// MARK: Sheet

/// Emoji, Genmoji, Memoji and your own stickers from the emoji keyboard, Image Playground creations,
/// and a finish (outline, shine, puffy, comic) for each new sticker.
struct StickerStudioSheet: View {
    let reference: UIImage?
    let addEmoji: (String, StickerEffect) -> Void
    let addImage: (Data, StickerEffect) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var effect: StickerEffect = .outline
    @State private var added: [String] = []
    @State private var playground = false
    @State private var useReference = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    EmojiStickerField { items in
                        for item in items {
                            switch item {
                            case let .emoji(value):
                                addEmoji(value, effect)
                                added.append(value)
                            case let .image(data, description):
                                StickerShelf.save(data)
                                working = true
                                Task {
                                    await addImage(data, effect)
                                    added.append(description.isEmpty ? "✦" : description)
                                    working = false
                                }
                            }
                        }
                    }
                    .frame(height: 64)
                    if !added.isEmpty {
                        Text("stickers.added \(added.count)").font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("stickers.addedCount")
                    }
                } header: { Text("stickers.keyboard") } footer: { Text("stickers.keyboardHint") }

                Section("stickers.effect") {
                    Picker("stickers.effect", selection: $effect) {
                        ForEach(StickerEffect.allCases) { Text(LocalizedStringKey("stickers.effect." + $0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("stickers.effectPicker")
                }

                AppleStickerMaker(reference: reference?.cgImage) { data in
                    StickerShelf.save(data)
                    await addImage(data, effect)
                    added.append("✦")
                }

                PlaygroundSection(reference: reference, useReference: $useReference, presented: $playground, working: $working) { data in
                    await addImage(data, effect)
                    added.append("✦")
                }
                if working { ProgressView() }
            }
            .navigationTitle("stickers.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() }.accessibilityIdentifier("stickers.done") }
            }
        }
    }
}

/// Image Playground (Apple Intelligence, iOS 18.1+). Hidden where the device doesn't support it.
struct PlaygroundSection: View {
    let reference: UIImage?
    @Binding var useReference: Bool
    @Binding var presented: Bool
    @Binding var working: Bool
    let created: (Data) async -> Void

    var body: some View {
        #if canImport(ImagePlayground)
        if #available(iOS 18.1, *) {
            Available(reference: reference, useReference: $useReference, presented: $presented, working: $working, created: created)
        }
        #endif
    }

    #if canImport(ImagePlayground)
    @available(iOS 18.1, *)
    private struct Available: View {
        let reference: UIImage?
        @Binding var useReference: Bool
        @Binding var presented: Bool
        @Binding var working: Bool
        let created: (Data) async -> Void
        @Environment(\.supportsImagePlayground) private var supported

        var body: some View {
            if supported {
                Section {
                    if reference != nil { Toggle("stickers.playgroundReference", isOn: $useReference) }
                    // The sheet hangs off this one button: modifiers on a Form Section apply to every row.
                    Button { presented = true } label: { Label("stickers.playground", systemImage: "apple.image.playground") }
                        .accessibilityIdentifier("stickers.playground")
                        .imagePlaygroundSheet(
                    isPresented: $presented,
                    sourceImage: useReference ? reference.map { Image(uiImage: $0) } : nil
                ) { url in
                    working = true
                    Task {
                        defer { working = false }
                        guard let bytes = try? Data(contentsOf: url),
                              let sticker = await Task.detached(priority: .userInitiated, operation: { StickerImport.liftedPNG(bytes) }).value
                        else { return }
                        await created(sticker)
                    }
                }
                } footer: { Text("stickers.playgroundHint") }
            }
        }
    }
    #endif
}
