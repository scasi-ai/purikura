import PirikuraCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RoomDownloadsView: View {
    let model: BoothModel
    let projectID: UUID
    var access: RoomAccess?
    @State private var saved: [SavedRoomOutput] = []
    @State private var available: [RoomOutputKind] = []
    @State private var document: RoomOutputDocument?
    @State private var postcard: RoomPostcard?
    @State private var exporting = false
    @State private var busy = false
    @State private var loaded = false
    @State private var message: LocalizedStringKey?
    private let client = RoomClient(origin: PirikuraEndpoint.origin)

    private enum Action: Equatable { case photos, files, keep }

    var body: some View {
        List {
            if !available.isEmpty {
                Section("room.availableDownloads") {
                    ForEach(available, id: \.self) { kind in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(title(kind))
                            HStack {
                                Button("output.photos") { download(kind, action: .photos) }
                                    .disabled(model.savingToPhotos)
                                Button("output.files") { download(kind, action: .files) }
                                Button("room.keepDownload") { download(kind, action: .keep) }
                            }.buttonStyle(.borderless).disabled(busy)
                        }
                    }
                }
            }
            if !saved.isEmpty {
                Section("room.savedDownloads") {
                    ForEach(saved) { output in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(title(output.kind))
                            Text(output.savedAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button("output.photos") {
                                    run {
                                        try await model.saveRoomOutputToPhotos(output, in: projectID)
                                        message = model.message
                                    }
                                }.disabled(model.savingToPhotos)
                                Button("output.files") {
                                    run {
                                        let file = try await model.roomOutputURL(output, in: projectID)
                                        prepareFile(try Data(contentsOf: file), kind: output.kind)
                                    }
                                }
                                if output.kind == .strip {
                                    Button("output.postcard") {
                                        run {
                                            let file = try await model.roomOutputURL(output, in: projectID)
                                            let bytes = try Data(contentsOf: file)
                                            guard let image = UIImage(data: bytes) else { throw ProjectError.invalidManifest }
                                            postcard = RoomPostcard(still: image, originalJPEG: bytes, recipient: nil)
                                        }
                                    }
                                }
                            }.buttonStyle(.borderless).disabled(busy)
                        }
                        .swipeActions {
                            Button("album.delete", role: .destructive) {
                                run {
                                    try await model.removeRoomOutput(output, in: projectID)
                                    saved.removeAll { $0.id == output.id }
                                }
                            }.disabled(busy)
                        }
                    }
                }
            }
            if busy || !loaded { ProgressView() }
            if let message { Text(message).foregroundStyle(.secondary) }
            if loaded && available.isEmpty && saved.isEmpty && message == nil {
                Text("room.noDownloads").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("room.downloadTitle")
        .task { await load() }
        .sheet(item: $postcard) { RoomPostcardView(postcard: $0) }
        .fileExporter(isPresented: $exporting, document: document, contentType: document?.type ?? .jpeg,
                      defaultFilename: document?.filename) { result in
            switch result {
            case .success: message = "room.filesSaved"
            case .failure: message = "error.export"
            }
            document = nil
        }
    }

    private func load() async {
        defer { loaded = true }
        do { saved = try await model.roomOutputs(in: projectID) }
        catch { message = "error.draft" }
        guard let access else { return }
        do {
            let snapshot = try await client.snapshot(access)
            guard snapshot.finalAvailable else { return }
            available = [.strip] + snapshot.admittedPreviews.map { .frame($0.slot) }
            if snapshot.filmAvailable == true { available.append(.livingStrip) }
        } catch {
            message = "room.downloadOffline"
        }
    }

    private func download(_ kind: RoomOutputKind, action: Action) {
        guard let access else { return }
        run {
            let bytes = try await client.download(kind, in: access)
            let output: SavedRoomOutput
            do {
                output = try await model.keepRoomOutput(bytes, kind: kind, in: projectID)
            } catch {
                if action == .files { prepareFile(bytes, kind: kind); return }
                throw error
            }
            if !saved.contains(where: { $0.id == output.id }) { saved.insert(output, at: 0) }
            switch action {
            case .keep: message = "room.downloadKept"
            case .files: prepareFile(bytes, kind: kind)
            case .photos:
                try await model.saveRoomOutputToPhotos(output, in: projectID)
                message = model.message
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy, !exporting else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do { try await operation() }
            catch let error as RoomFailure where error.code == "room_unavailable" {
                available = []
                message = "room.downloadOffline"
            }
            catch is RoomFailure { message = "room.approvalRequired" }
            catch is URLError { message = "room.downloadOffline" }
            catch { message = "error.export" }
        }
    }

    private func prepareFile(_ bytes: Data, kind: RoomOutputKind) {
        document = RoomOutputDocument(data: bytes, type: kind == .livingStrip ? .mpeg4Movie : .jpeg,
                                      filename: (kind.filename as NSString).deletingPathExtension)
        exporting = true
    }

    private func title(_ kind: RoomOutputKind) -> LocalizedStringKey {
        switch kind {
        case .strip: "output.still"
        case .frame(let slot): "camera.slot \(slot + 1)"
        case .livingStrip: "media.livingStrip"
        }
    }
}

private struct RoomOutputDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.jpeg, .mpeg4Movie]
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
        self.init(data: data, type: configuration.contentType, filename: "Pirikura")
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
