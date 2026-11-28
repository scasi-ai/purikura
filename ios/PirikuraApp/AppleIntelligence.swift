import CoreGraphics
import Foundation
import PirikuraCore
import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(ImagePlayground)
import ImagePlayground
#endif

/// Apple's on-device language model as a translator for the offline editing agent: when the agent's own parser
/// doesn't understand a request, the model rewrites it into one command the parser does understand. The usual
/// preview-and-confirm flow then applies, so the model never edits anything directly. Nothing leaves the phone.
enum OnDeviceAgent {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    static let commands = """
    add caption "TEXT" · change caption "TEXT" · make it bigger · make it smaller · move it up · move it down · \
    move it left · move it right · rotate it · rotate it counterclockwise · bring it to the front · send it behind · \
    add a star · add a heart · add a flower · add a sparkle · film look · y2k look · natural look · original look · \
    christmas theme · winter theme · new year theme · retouch · no retouch · make it anime · make it a sketch · \
    make it clay · make it clip art · make it manga ink · mute frame N · unmute frame N · trim frame N · \
    undo · redo · compare
    """

    /// One parser command for `request`, or nil when the model is unavailable or the request doesn't map to one.
    static func rewrite(_ request: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable {
            let session = LanguageModelSession(instructions: """
            You help people edit a photo-booth strip. Turn their request (any language) into exactly ONE command from this \
            list, in English, keeping any caption text exactly as the person wrote it: \(commands)
            Reply with the command only. If nothing fits, or the request is about sharing, sending, deleting or inviting, \
            reply NONE.
            """)
            guard let response = try? await session.respond(to: request) else { return nil }
            let command = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "`'"))
            guard !command.isEmpty, command.count <= 200, command.uppercased() != "NONE" else { return nil }
            return command
        }
        #endif
        return nil
    }
}

/// Programmatic Image Playground (iOS 18.4+): makes a sticker from a description, in an Apple Intelligence style,
/// optionally starting from a photo. Runs on the device.
enum AppleImageMaker {
    enum Style: String, CaseIterable, Identifiable {
        case animation, illustration, sketch
        var id: String { rawValue }
    }

    /// True only once this phone has shown it can really create images (Apple Intelligence on and supported), not
    /// merely that it runs iOS 18.4. Views re-read it when the check finishes.
    @MainActor static var isAvailable: Bool { PlaygroundEligibility.shared.available }

    /// A transparent sticker PNG (subject lifted with Vision), or nil if the device can't create images.
    static func sticker(prompt: String, style: Style, reference: CGImage?) async -> Data? {
        guard let png = await image(prompt: prompt, style: style, reference: reference) else { return nil }
        return await Task.detached(priority: .userInitiated) { StickerImport.liftedPNG(png) }.value
    }

    /// The whole picture as a PNG, edge to edge with nothing lifted out: for AI backgrounds and art styles, which fill
    /// the frame. Nil if the device can't create images.
    static func image(prompt: String, style: Style, reference: CGImage?) async -> Data? {
        #if canImport(ImagePlayground)
        if #available(iOS 18.4, *) {
            guard let creator = try? await ImageCreator() else { return nil }
            let chosen: ImagePlaygroundStyle = switch style {
            case .animation: .animation
            case .illustration: .illustration
            case .sketch: .sketch
            }
            guard creator.availableStyles.contains(chosen) else { return nil }
            var concepts: [ImagePlaygroundConcept] = [.text(prompt)]
            if let reference { concepts.append(.image(reference)) }
            do {
                for try await made in creator.images(for: concepts, style: chosen, limit: 1) {
                    return UIImage(cgImage: made.cgImage).pngData()
                }
            } catch { return nil }
        }
        #endif
        return nil
    }
}

/// Whether Image Playground can actually run here: an ImageCreator can be made and offers at least one style. It
/// throws (not supported) on phones without Apple Intelligence or with it turned off.
@Observable @MainActor
final class PlaygroundEligibility {
    static let shared = PlaygroundEligibility()
    private(set) var available = false
    private var checked = false

    /// Checks once per launch; call again with `force` after the app returns to the foreground.
    func check(force: Bool = false) async {
        guard force || !checked else { return }
        checked = true
        #if canImport(ImagePlayground)
        if #available(iOS 18.4, *) {
            if let creator = try? await ImageCreator() {
                available = !creator.availableStyles.isEmpty
            } else {
                available = false
            }
        }
        #endif
    }
}

/// In the sticker studio: describe a sticker and Apple Intelligence draws it, no sheet needed.
struct AppleStickerMaker: View {
    let reference: CGImage?
    let created: (Data) async -> Void
    @State private var prompt = ""
    @State private var style: AppleImageMaker.Style = .animation
    @State private var useReference = false
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        Group { if AppleImageMaker.isAvailable {
            Section {
                TextField("stickers.describe", text: $prompt).accessibilityIdentifier("stickers.describe")
                Picker("stickers.aiStyle", selection: $style) {
                    ForEach(AppleImageMaker.Style.allCases) { Text(LocalizedStringKey("stickers.aiStyle." + $0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                if reference != nil { Toggle("stickers.playgroundReference", isOn: $useReference) }
                Button {
                    busy = true
                    failed = false
                    let text = prompt
                    Task {
                        defer { busy = false }
                        if let png = await AppleImageMaker.sticker(prompt: text, style: style, reference: useReference ? reference : nil) {
                            await created(png)
                            prompt = ""
                        } else { failed = true }
                    }
                } label: { Label("stickers.aiMake", systemImage: "apple.intelligence") }
                .disabled(busy || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("stickers.aiMake")
                if busy { ProgressView() }
                if failed { Text("stickers.aiUnavailable").font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("stickers.aiTitle") } footer: { Text("stickers.playgroundHint") }
        } }
        .task { await PlaygroundEligibility.shared.check() }
    }
}
