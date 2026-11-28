import PirikuraCore
import SwiftUI
import UIKit

/// Output shapes for saving and sharing. Pixel sizes follow each app's recommended upload size.
enum SocialFormat: String, CaseIterable, Identifiable {
    case strip, square, portrait, vertical
    var id: String { rawValue }

    var size: CGSize? {
        switch self {
        case .strip: nil
        case .square: CGSize(width: 1080, height: 1080)
        case .portrait: CGSize(width: 1080, height: 1350)
        case .vertical: CGSize(width: 1080, height: 1920)
        }
    }

    /// Areas that apps cover with their own buttons and captions, as fractions of the height.
    var safeInsets: (top: CGFloat, bottom: CGFloat) {
        self == .vertical ? (0.13, 0.18) : (0.04, 0.04)
    }
}

enum SocialRenderer {
    /// Places the finished strip on a canvas of the chosen shape over a soft, blurred copy of itself,
    /// keeping it clear of the areas apps cover. The strip itself is never cropped.
    static func render(_ strip: UIImage, as format: SocialFormat) -> UIImage {
        guard let size = format.size else { return strip }
        let insets = format.safeInsets
        let available = CGRect(x: size.width * 0.06, y: size.height * insets.top,
                               width: size.width * 0.88, height: size.height * (1 - insets.top - insets.bottom))
        let scale = min(available.width / strip.size.width, available.height / strip.size.height)
        let fitted = CGSize(width: strip.size.width * scale, height: strip.size.height * scale)
        let target = CGRect(x: available.midX - fitted.width / 2, y: available.midY - fitted.height / 2,
                            width: fitted.width, height: fitted.height)
        let backdrop = blurred(strip, filling: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.98, green: 0.94, blue: 0.92, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            backdrop?.draw(in: CGRect(origin: .zero, size: size))
            UIColor.black.withAlphaComponent(0.08).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.setShadow(offset: CGSize(width: 0, height: 10), blur: 30,
                                        color: UIColor.black.withAlphaComponent(0.3).cgColor)
            strip.draw(in: target)
        }
    }

    private static func blurred(_ image: UIImage, filling size: CGSize) -> UIImage? {
        guard let input = image.cgImage.map(CIImage.init(cgImage:)) else { return nil }
        let scale = max(size.width / input.extent.width, size.height / input.extent.height)
        let scaled = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let x = (scaled.extent.width - size.width) / 2, y = (scaled.extent.height - size.height) / 2
        let blur = scaled.clampedToExtent().applyingGaussianBlur(sigma: 40)
            .cropped(to: CGRect(x: x, y: y, width: size.width, height: size.height))
        guard let cg = GPU.context.createCGImage(blur, from: blur.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Finished strip: preview in each shape, save, share to a chosen app, and print.
struct ResultView: View {
    let model: BoothModel
    let project: Project
    let done: () -> Void
    @State private var shape = ResultTab.strip
    @State private var showDestinations = false
    @State private var showPrint = false
    @State private var saveFailed = false
    @State private var saved = false
    @State private var file: SharedFile?
    @State private var postToCircle = false

    enum ResultTab: String, CaseIterable, Identifiable {
        case strip, frames, square, portrait, vertical
        var id: String { rawValue }
        var format: SocialFormat? {
            switch self {
            case .strip: .strip
            case .square: .square
            case .portrait: .portrait
            case .vertical: .vertical
            case .frames: nil
            }
        }
    }

    private var strip: UIImage { StripRenderer.render(project, media: model.media) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("result.shape", selection: $shape) {
                        ForEach(ResultTab.allCases) { Text(LocalizedStringKey("result.tab." + $0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    preview
                        .frame(maxHeight: 460)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)

                    HStack(spacing: 8) {
                        StatusBadge(kind: .approved)
                        Text("result.savedPrivately").font(.footnote).foregroundStyle(.secondary)
                    }

                    VStack(spacing: 10) {
                        Button { Task { await save() } } label: {
                            Label(saved ? "result.savedToPhotos" : "output.photos",
                                  systemImage: saved ? "checkmark.circle.fill" : "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pirikuraGlassProminent)
                        .controlSize(.large)
                        .disabled(model.savingToPhotos)

                        Button { showDestinations = true } label: {
                            Label("output.apps", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pirikuraGlass)
                        .controlSize(.large)


                        HStack(spacing: 10) {
                            Button { showPrint = true } label: {
                                Label("output.print", systemImage: "printer").frame(maxWidth: .infinity)
                            }
                            Button { share(StripRenderer.postcardPDF(project, media: model.media), named: "Pirikura-Postcard.pdf") } label: {
                                Label("result.postcard", systemImage: "envelope").frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.pirikuraGlass)
                    }
                    if let message = model.message, message != "status.photosSaved" {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("result.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("common.done", action: done) }
            .sheet(isPresented: $showDestinations) {
                ShareDestinationsSheet(strip: strip, frames: frameImages, groupMade: project.madeTogether == true)
            }
            .sheet(isPresented: $showPrint) { PrintPreviewSheet(model: model, project: project) }
            .sheet(isPresented: $saveFailed) {
                SaveFailedSheet(image: currentImage) {
                    saveFailed = false
                    Task { await save() }
                }
            }
            .sheet(item: $file) { item in ActivityView(items: [item.url]) { _, _ in file = nil } }
            .sheet(isPresented: $postToCircle) {
                PostToCircleSheet(jpeg: strip.jpegData(compressionQuality: 0.9) ?? Data(), preview: strip,
                                  madeTogether: project.madeTogether == true)
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if shape == .frames {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Array(frameImages.enumerated()), id: \.offset) { _, image in
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        } else {
            Image(uiImage: currentImage).resizable().scaledToFit()
                .accessibilityLabel(Text("editor.preview"))
        }
    }

    private var frameImages: [UIImage] {
        project.slots.compactMap { slot in slot.shot == nil ? nil : StripRenderer.frame(slot, in: project, media: model.media) }
    }

    private var currentImage: UIImage {
        SocialRenderer.render(strip, as: shape.format ?? .strip)
    }

    private func save() async {
        let images = shape == .frames ? frameImages : [currentImage]
        for image in images {
            guard let jpeg = image.jpegData(compressionQuality: 0.94) else { continue }
            await model.savePhoto(jpeg)
            if model.message == "error.photosPermission" || model.message == "error.photosSave" {
                saveFailed = true
                return
            }
        }
        saved = model.message == "status.photosSaved"
    }

    private func share(_ bytes: Data, named name: String) {
        guard let url = SharedFile.write(bytes, named: name) else { model.message = "error.export"; return }
        file = SharedFile(url: url)
    }
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }

    static func write(_ bytes: Data, named name: String) -> URL? {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(name)
            try bytes.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch { return nil }
    }
}

/// The system share sheet with a completion report, so the app can say honestly what happened.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    let completion: (UIActivity.ActivityType?, Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { type, completed, _, _ in completion(type, completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Pick an app, see what it accepts, choose a shape, and hand off. The status afterwards only says
/// what Pirikura knows: which app received the file. It never claims the post was published.
private struct ShareDestinationsSheet: View {
    let strip: UIImage
    let frames: [UIImage]
    let groupMade: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var pending: Handoff?
    @State private var status: LocalizedStringKey?

    struct Destination: Identifiable {
        let id: String
        let symbol: String
        let formats: [SocialFormat]
    }

    private let destinations = [
        Destination(id: "instagram", symbol: "camera.circle", formats: [.portrait, .square, .vertical]),
        Destination(id: "line", symbol: "message.circle", formats: [.strip, .square]),
        Destination(id: "whatsapp", symbol: "phone.bubble", formats: [.strip, .square]),
        Destination(id: "messages", symbol: "message", formats: [.strip, .square]),
        Destination(id: "facebook", symbol: "person.2.circle", formats: [.portrait, .square, .vertical]),
        Destination(id: "tiktok", symbol: "music.note", formats: [.vertical]),
        Destination(id: "youtube", symbol: "play.rectangle", formats: [.vertical]),
        Destination(id: "other", symbol: "ellipsis.circle", formats: [.strip, .square, .portrait, .vertical]),
    ]

    struct Handoff: Identifiable {
        let id = UUID()
        let destination: String
        let urls: [URL]
    }

    var body: some View {
        NavigationStack {
            List {
                if groupMade {
                    Section { Label("share.groupNote", systemImage: "person.2.badge.key") }
                }
                if let status {
                    Section { Label(status, systemImage: "info.circle") } footer: { Text("share.statusFooter") }
                }
                ForEach(destinations) { destination in
                    Section {
                        ForEach(destination.formats) { format in
                            Button { handOff(destination.id, format: format) } label: {
                                HStack {
                                    Text(LocalizedStringKey("share.format." + format.rawValue))
                                    Spacer()
                                    Image(systemName: "square.and.arrow.up").foregroundStyle(.tint)
                                }
                            }
                        }
                        if destination.id == "line" || destination.id == "whatsapp" || destination.id == "messages" {
                            Button { handOffFrames(destination.id) } label: { Text("share.eachFrame") }
                                .disabled(frames.isEmpty)
                        }
                    } header: {
                        Label(LocalizedStringKey("share.app." + destination.id), systemImage: destination.symbol)
                    } footer: {
                        Text(LocalizedStringKey("share.accepts." + destination.id))
                    }
                }
            }
            .navigationTitle("output.apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("common.done") { dismiss() } }
            .sheet(item: $pending) { handoff in
                ActivityView(items: handoff.urls) { type, completed in
                    status = Self.describe(type, completed: completed)
                    pending = nil
                }
            }
        }
    }

    private func handOff(_ destination: String, format: SocialFormat) {
        let image = SocialRenderer.render(strip, as: format)
        guard let jpeg = image.jpegData(compressionQuality: 0.93),
              let url = SharedFile.write(jpeg, named: "Pirikura-\(format.rawValue).jpg") else { return }
        pending = Handoff(destination: destination, urls: [url])
    }

    private func handOffFrames(_ destination: String) {
        let urls = frames.enumerated().compactMap { index, image in
            image.jpegData(compressionQuality: 0.93).flatMap { SharedFile.write($0, named: "Pirikura-frame-\(index + 1).jpg") }
        }
        pending = Handoff(destination: destination, urls: urls)
    }

    /// Only what the system reports back: the receiving app, or that nothing was sent.
    static func describe(_ type: UIActivity.ActivityType?, completed: Bool) -> LocalizedStringKey {
        guard completed, let type else { return "share.status.cancelled" }
        let raw = type.rawValue.lowercased()
        switch true {
        case type == .saveToCameraRoll: return "share.status.photos"
        case type == .message: return "share.status.messages"
        case type == .mail: return "share.status.mail"
        case type == .airDrop: return "share.status.airdrop"
        case raw.contains("instagram"): return "share.status.instagram"
        case raw.contains("line"): return "share.status.line"
        case raw.contains("whatsapp"): return "share.status.whatsapp"
        case raw.contains("facebook"): return "share.status.facebook"
        case raw.contains("musically") || raw.contains("tiktok"): return "share.status.tiktok"
        case raw.contains("youtube"): return "share.status.youtube"
        default: return "share.status.other"
        }
    }
}

/// Paper choice, safe area and a true-to-shape preview before the system print dialog.
private struct PrintPreviewSheet: View {
    let model: BoothModel
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var paper = Paper.postcard

    enum Paper: String, CaseIterable, Identifiable {
        case l, twoL, postcard
        var id: String { rawValue }
        /// Millimetres, portrait.
        var size: CGSize {
            switch self {
            case .l: CGSize(width: 89, height: 127)
            case .twoL: CGSize(width: 127, height: 178)
            case .postcard: CGSize(width: 100, height: 148)
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("print.paper", selection: $paper) {
                        ForEach(Paper.allCases) { Text(LocalizedStringKey("print.paper." + $0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Image(uiImage: page(dpi: 72)).resizable().scaledToFit().frame(maxHeight: 360)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("print.preview"))
                } footer: { Text("print.safeArea") }
                Section {
                    Button { printPage() } label: { Label("output.print", systemImage: "printer").frame(maxWidth: .infinity) }
                        .buttonStyle(.pirikuraGlassProminent)
                } footer: { Text("print.copiesHint") }
            }
            .navigationTitle("print.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("common.done") { dismiss() } }
        }
    }

    /// The strip fitted inside a 4 mm safe area on the chosen paper, with no QR code.
    private func page(dpi: CGFloat) -> UIImage {
        let points = CGSize(width: paper.size.width / 25.4 * dpi, height: paper.size.height / 25.4 * dpi)
        let margin = 4 / 25.4 * dpi
        let safe = CGRect(origin: .zero, size: points).insetBy(dx: margin, dy: margin)
        let strip = StripRenderer.render(project, media: model.media, width: max(600, safe.width * 2))
        let scale = min(safe.width / strip.size.width, safe.height / strip.size.height)
        let fitted = CGRect(x: safe.midX - strip.size.width * scale / 2, y: safe.midY - strip.size.height * scale / 2,
                            width: strip.size.width * scale, height: strip.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: points, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: points))
            strip.draw(in: fitted)
            if dpi < 100 {
                UIColor.systemPink.withAlphaComponent(0.6).setStroke()
                let path = UIBezierPath(rect: safe)
                path.setLineDash([4, 4], count: 2, phase: 0)
                path.stroke()
            }
        }
    }

    private func printPage() {
        let info = UIPrintInfo.printInfo()
        info.outputType = .photo
        info.jobName = "Pirikura"
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = page(dpi: 300)
        controller.present(animated: true)
    }
}

/// Saving to Photos failed: say why, and offer real ways forward.
private struct SaveFailedSheet: View {
    let image: UIImage
    let retry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var file: SharedFile?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 40)).foregroundStyle(.orange)
                Text("save.failedTitle").font(.title3.weight(.bold))
                Text("save.failedBody").multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } label: {
                    Label("save.allowInSettings", systemImage: "gearshape").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pirikuraGlassProminent)
                Button {
                    if let jpeg = image.jpegData(compressionQuality: 0.94),
                       let url = SharedFile.write(jpeg, named: "Pirikura.jpg") { file = SharedFile(url: url) }
                } label: { Label("output.files", systemImage: "folder").frame(maxWidth: .infinity) }
                    .buttonStyle(.pirikuraGlass)
                Button("save.tryAgain", action: retry)
            }
            .padding(24)
            .toolbar { Button("common.done") { dismiss() } }
            .sheet(item: $file) { item in ActivityView(items: [item.url]) { _, _ in file = nil } }
        }
        .presentationDetents([.medium])
    }
}
