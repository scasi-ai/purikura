import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RoomPostcard: Identifiable {
    let id = UUID()
    let still: UIImage
    let originalJPEG: Data
    let recipient: HostedRecipient?
}

struct RoomPostcardView: View {
    let postcard: RoomPostcard
    @Environment(\.dismiss) private var dismiss
    @State private var includePlayback = false
    @State private var export: Export?
    @State private var saving = false
    @State private var message: LocalizedStringKey?

    private var playback: URL? {
        guard let recipient = postcard.recipient, recipient.expires > Int(Date.now.timeIntervalSince1970) else { return nil }
        return recipient.url
    }

    var body: some View {
        NavigationStack {
            List {
                if let sheet = StripRenderer.approvedPostcard(postcard.still, playback: includePlayback ? playback : nil) {
                    Image(uiImage: sheet.preview())
                        .resizable().scaledToFit().frame(maxHeight: 340)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("output.postcard"))
                }
                if playback != nil {
                    Toggle("output.postcardPlayback", isOn: $includePlayback)
                    if includePlayback { Text("output.postcardPlaybackCode").font(.footnote) }
                }
                Button("output.pdf") { save(.pdf) }
                Button("output.postcardJpeg") { save(.jpeg) }
                Button("output.stillFiles") { exportFile(postcard.originalJPEG, as: .jpeg, filename: "Pirikura-Strip") }
                if UIPrintInteractionController.isPrintingAvailable {
                    PrintPostcardButton(document: { makePostcard()?.pdf() }, onFailure: { message = "error.export" })
                        .frame(minHeight: 44)
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle("output.postcard")
            .toolbar { Button("common.done") { dismiss() } }
        }
        .fileExporter(isPresented: $saving, document: export, contentType: export?.type ?? .pdf,
                      defaultFilename: export?.filename) { result in
            if case .failure = result { message = "error.export" }
            export = nil
        }
    }

    private func makePostcard() -> StripRenderer.ApprovedPostcard? {
        if includePlayback && playback == nil { return nil }
        return StripRenderer.approvedPostcard(postcard.still, playback: includePlayback ? playback : nil)
    }

    private func save(_ type: UTType) {
        message = nil
        guard let sheet = makePostcard(), let bytes = type == .pdf ? sheet.pdf() : sheet.jpeg() else {
            message = "error.export"
            return
        }
        exportFile(bytes, as: type, filename: includePlayback ? "Pirikura-Playback-Postcard" : "Pirikura-Postcard")
    }

    private func exportFile(_ bytes: Data, as type: UTType, filename: String) {
        message = nil
        export = Export(data: bytes, type: type, filename: filename)
        saving = true
    }

    private struct Export: FileDocument {
        static let readableContentTypes: [UTType] = [.pdf, .jpeg]
        let data: Data
        let type: UTType
        let filename: String

        init(data: Data, type: UTType, filename: String) {
            self.data = data
            self.type = type
            self.filename = filename
        }

        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
            self.init(data: data, type: configuration.contentType, filename: "Pirikura-Postcard")
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }
}

private struct PrintPostcardButton: UIViewRepresentable {
    let document: () -> Data?
    let onFailure: () -> Void

    func makeUIView(context: Context) -> UIButton { UIButton(type: .system) }

    func updateUIView(_ button: UIButton, context: Context) {
        button.setTitle(String(localized: "output.print"), for: .normal)
        button.contentHorizontalAlignment = .leading
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        let id = UIAction.Identifier("Pirikura.PrintPostcard")
        button.removeAction(identifiedBy: id, for: .touchUpInside)
        button.addAction(UIAction(identifier: id) { [weak button] _ in
            guard let button, let pdf = document() else { onFailure(); return }
            let controller = UIPrintInteractionController.shared
            let info = UIPrintInfo(dictionary: nil)
            info.jobName = "Pirikura"
            info.outputType = .photo
            controller.printInfo = info
            controller.printingItem = pdf
            if !controller.present(from: button.bounds, in: button, animated: true, completionHandler: { _, _, error in
                if error != nil { onFailure() }
            }) { onFailure() }
        }, for: .touchUpInside)
    }
}
