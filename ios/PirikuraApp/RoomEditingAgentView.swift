import AVKit
import CryptoKit
import PirikuraCore
import SwiftUI
import UIKit

struct RoomEditingAgentView: View {
    let access: RoomAccess
    let client: RoomClient
    let layout: PirikuraCore.Layout
    @Binding var snapshot: RoomSnapshot?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var enteringMessage: Bool
    @State private var selected: String?
    @State private var message = ""
    @State private var conversation: [String] = []
    @State private var notice: LocalizedStringKey?
    @State private var proposal: Proposal?
    @State private var reviewing: Task<Void, Never>?
    @State private var applying = false
    @State private var before = false
    @State private var speech = EditDictation()
    @State private var language = StudioLanguage(preferredLanguage: Locale.preferredLanguages.first ?? "en")
    @State private var undo: History?
    @State private var redo: History?
    @State private var loadingTake: Task<Void, Never>?
    @State private var takePreview: URL?
    @State private var takePlayer: AVPlayer?
    /// The participant's consent to send typed or spoken requests to DeepThought.
    @State private var useDeepThought = false
    @State private var serverPlan: RoomAgentPlan?
    @State private var serverPlanRevision: String?
    @State private var serverRecorder: AVAudioRecorder?
    @State private var serverRecording: URL?
    @State private var serverSpeechBytes = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("agent.roomHelp").foregroundStyle(.secondary)
                    ForEach(Array(conversation.enumerated()), id: \.offset) { _, prompt in
                        Text(verbatim: prompt).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(StudioPanel(cornerRadius: 12))
                    }
                    Picker("agent.roomLayer", selection: $selected) {
                        Text("agent.selectRoomLayer").tag(String?.none)
                        ForEach(ownedLayers) { row in
                            layerLabel(row).tag(Optional(row.id))
                        }
                        ForEach(ownedTakes) { take in
                            Text(take.kind == "voice" ? "room.voiceFrame \(take.slot + 1)" : "room.motionFrame \(take.slot + 1)")
                                .tag(Optional(take.id))
                        }
                    }.disabled(applying || proposal?.batch != nil)
                    TextField("agent.message", text: $message, axis: .vertical).textFieldStyle(.roundedBorder)
                        .focused($enteringMessage)
                    if current?.editAgent != nil {
                        Toggle("agent.deepThought", isOn: $useDeepThought).disabled(applying)
                            .accessibilityIdentifier("agent.deepThought")
                    }
                    HStack {
                        Button("agent.review", action: review).buttonStyle(.pirikuraGlassProminent)
                            .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || blocked || isRecording)
                        Button(isRecording ? "agent.stop" : "agent.speak", action: dictate)
                            .buttonStyle(.pirikuraGlass).disabled(blocked)
                    }
                    if isRecording { Label("agent.recording", systemImage: "record.circle").foregroundStyle(.red) }
                    Picker("agent.language", selection: $language) {
                        Text("English").tag(StudioLanguage.english)
                        Text("日本語").tag(StudioLanguage.japanese)
                        Text("한국어").tag(StudioLanguage.korean)
                    }.disabled(isRecording)
                    if let serverPlan {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("agent.serverPlan").font(.headline)
                            ForEach(Array(serverPlan.actions.enumerated()), id: \.offset) { _, action in
                                Label(actionLabel(action), systemImage: "wand.and.stars")
                            }
                        }
                        Button("agent.apply", action: applyServerPlan)
                            .disabled(applying || isRecording || current == nil).buttonStyle(.pirikuraGlassProminent)
                        Button("scan.cancel", role: .cancel) { self.serverPlan = nil }.disabled(applying)
                    }
                    if let proposal {
                        if proposal.draft.matches(snapshot) {
                            if let image = before ? proposal.before : proposal.after {
                                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 460)
                                    .accessibilityLabel(Text("agent.preview"))
                            }
                            if let change = proposal.take {
                                let take = before ? change.before : change.after
                                if let duration = take.duration { Text("agent.takeDuration \(duration.formatted(.number))") }
                                if take.muted { Text("agent.takeMuted") }
                                Button("agent.preview", action: previewTake).disabled(loadingTake != nil || applying)
                                if let takePlayer { VideoPlayer(player: takePlayer).frame(minHeight: 160) }
                            }
                            Button(before ? "agent.after" : "agent.before") { stopTakePreview(); before.toggle() }
                        }
                        Button(proposal.batch == nil ? "agent.apply" : "agent.retry", action: apply)
                            .disabled(applying || isRecording || current == nil).buttonStyle(.pirikuraGlassProminent)
                        Button("scan.cancel", role: .cancel) { stopTakePreview(); self.proposal = nil }.disabled(applying)
                    }
                    if reviewing != nil || applying { ProgressView() }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                    Button("agent.clear", role: .destructive, action: clear).disabled(applying)
                }.padding()
            }
            .navigationTitle("agent.title")
            .toolbar {
                Button("common.done") { dismiss() }
                    .accessibilityIdentifier("room.agent.done")
                    .disabled(applying)
            }
            .interactiveDismissDisabled(applying)
            .onChange(of: selected) { _, _ in if proposal?.batch == nil { stopTakePreview(); proposal = nil } }
            .onChange(of: snapshot) { _, _ in update() }
            .onChange(of: scenePhase) { _, phase in if phase == .background { speech.cancel(); cancelServerRecording(); stopTakePreview() } }
            .onDisappear(perform: clear)
        }
    }

    private var current: RoomSnapshot? {
        guard let snapshot, !snapshot.finalized, snapshot.roomId == access.roomId,
              snapshot.memberId == access.memberId else { return nil }
        return snapshot
    }

    private var ownedLayers: [RoomLayer] { current?.layers.filter { $0.author == access.memberId } ?? [] }
    private var ownedTakes: [SharedTake] { current?.motion?.filter { $0.author == access.memberId } ?? [] }
    private var blocked: Bool { current == nil || reviewing != nil || applying || proposal?.batch != nil || serverPlan != nil }

    private func layerLabel(_ row: RoomLayer) -> Text {
        if let text = row.text { return Text(verbatim: text) }
        if row.kind == "sticker", let name = row.asset {
            return Text(verbatim: ["star": "★", "heart": "♥", "sparkle": "✦", "flower": "✿"][name] ?? "•")
        }
        return Text(row.kind == "drawing" ? "room.shareDrawing" : "room.shareImage")
    }

    private func review() {
        guard let current, !blocked, !isRecording else { return }
        let draft = RoomAgentDraft(current, layout: layout)
        let target = draft.items.first { $0.id == selected }
        let selectedTake = draft.ownedTakes.first { $0.id == selected }
        let request = message
        guard request.count <= 800 else { notice = "agent.roomUnsupported"; return }
        enteringMessage = false
        conversation = Array((conversation + [request]).suffix(8))
        message = ""
        notice = nil
        stopTakePreview()
        proposal = nil
        serverPlan = nil
        let local = EditingAgent.interpret(request, project: draft.project, selectedLayer: target?.layer.id, selectedRoomTake: selectedTake)
        let history = local == .proposal([.undo]) || local == .proposal([.redo])
        if useDeepThought, current.editAgent != nil, !history {
            reviewing = Task {
                let handled = await reviewWithDeepThought(request, current: current)
                guard !Task.isCancelled else { return }
                reviewing = nil
                if !handled { reviewLocally(request, draft: draft, target: target, selectedTake: selectedTake) }
            }
            return
        }
        reviewLocally(request, draft: draft, target: target, selectedTake: selectedTake)
    }

    /// Plans the request on DeepThought. Returns false to leave it to the on-device editor
    /// (restyles, unsupported requests, a busy or unavailable interpreter).
    private func reviewWithDeepThought(_ request: String, current: RoomSnapshot) async -> Bool {
        do {
            let plan = try await client.planEdit(request, locale: language.rawValue, baseRevision: current.revision,
                                                 selectedId: selected, in: access)
            try Task.checkCancellation()
            guard snapshot?.revision == current.revision else { notice = "agent.changed"; return true }
            switch plan.outcome {
            case "plan":
                guard plan.batch != nil, plan.previewId != nil else { return false }
                serverPlan = plan
                serverPlanRevision = current.revision
                notice = "agent.serverReview"
                return true
            case "clarify", "select", "compare":
                if let target = plan.targets.first(where: { id in ownedLayers.contains { $0.id == id } || ownedTakes.contains { $0.id == id } }) {
                    selected = target
                }
                notice = "agent.selectRoomLayer"
                return true
            default:
                return false
            }
        } catch is CancellationError {
            return true
        } catch let failure as RoomFailure where failure.code == "revision_conflict" || failure.code == "host_offline" {
            notice = failure.code == "host_offline" ? "room.offline" : "agent.changed"
            return true
        } catch {
            return false
        }
    }

    private func actionLabel(_ action: RoomAgentPlan.Action) -> String {
        let target = ownedLayers.first { $0.id == action.targetId }
        let name = target?.text ?? target.flatMap { row in row.kind == "sticker" ? ["star": "★", "heart": "♥", "sparkle": "✦", "flower": "✿"][row.asset ?? ""] : nil } ?? ""
        let verb = Bundle.main.localizedString(forKey: "agent.op." + action.operation, value: action.operation, table: nil)
        return name.isEmpty ? verb : verb + " · " + name
    }

    private func applyServerPlan() {
        guard let plan = serverPlan, let batch = plan.batch, let previewId = plan.previewId, current != nil, !applying else { return }
        applying = true
        Task {
            defer { applying = false }
            do {
                _ = try await client.confirmEdit(batch, previewId: previewId, in: access)
                serverPlan = nil
                // DeepThought edits are kept out of the on-device undo history; ask DeepThought to undo instead.
                undo = nil
                redo = nil
                let seen = snapshot
                if let refreshed = try? await client.snapshot(access), snapshot == seen, current != nil { snapshot = refreshed }
                notice = "agent.applied"
            } catch let failure as RoomFailure {
                serverPlan = nil
                notice = failure.code == "host_offline" ? "room.offline" : "agent.changed"
            } catch {
                notice = "agent.roomRetry"
            }
        }
    }

    private func reviewLocally(_ request: String, draft: RoomAgentDraft, target: RoomAgentDraft.Item?, selectedTake: SharedTake?) {
        guard let current else { return }
        let operations: [EditorOperation]
        switch EditingAgent.interpret(request, project: draft.project, selectedLayer: target?.layer.id, selectedRoomTake: selectedTake) {
        case let .proposal(edits): operations = edits
        case .selectLayer: notice = "agent.selectRoomLayer"; return
        case .quoteCaption: notice = "agent.quote"; return
        case .unsupported: notice = "agent.roomUnsupported"; return
        }
        reviewing = Task {
            defer { if !Task.isCancelled { reviewing = nil } }
            do {
                let mode: Mode = operations == [.undo] ? .undo : operations == [.redo] ? .redo : .edit
                var executable: [EditorOperation] = []
                var derivatives: [MediaReference: Data] = [:]
                if mode == .edit {
                    for operation in operations where operation.mediaSlot == nil {
                        if case let .restyle(id, style) = operation {
                            guard let target = draft.items.first(where: { $0.layer.id == id }) else { throw ProjectError.invalidManifest }
                            let bytes = try await restyle(target, as: style)
                            let reference = MediaReference(format: .png)
                            derivatives[reference] = bytes
                            executable.append(.replaceAsset(id, reference))
                        } else { executable.append(operation) }
                    }
                }
                let changes: [RoomAgentDraft.Change]
                let original: [RoomAgentDraft.Change]
                let take: RoomAgentDraft.TakeChange?
                let originalTake: RoomAgentDraft.TakeChange?
                if mode == .edit {
                    changes = try draft.changes(for: executable, renderedAssets: Set(derivatives.keys))
                    take = try draft.takeChange(for: operations, selected: selectedTake?.id)
                    original = []
                    originalTake = nil
                } else {
                    guard let entry = mode == .undo ? undo : redo, entry.matches(current) else {
                        notice = "agent.changed"
                        return
                    }
                    original = entry.changes
                    changes = mode == .undo ? entry.changes.map(\.reversed) : entry.changes
                    originalTake = entry.take
                    take = mode == .undo ? entry.take?.reversed : entry.take
                }
                guard !changes.isEmpty || take != nil else { throw ProjectError.invalidManifest }
                var media = derivatives
                var fetched: [String: Data] = [:]
                for (reference, id) in changes.isEmpty ? [:] : draft.media(for: changes) {
                    try Task.checkCancellation()
                    if let bytes = fetched[id] {
                        media[reference] = bytes
                    } else {
                        let bytes = try await client.asset(id, in: access)
                        fetched[id] = bytes
                        media[reference] = bytes
                    }
                }
                try Task.checkCancellation()
                guard draft.matches(snapshot) else { notice = "agent.changed"; return }
                before = false
                proposal = .init(draft: draft, changes: changes, original: original, take: take, originalTake: originalTake,
                                 mode: mode, derivatives: derivatives,
                                 before: changes.isEmpty ? nil : StripRenderer.render(draft.project, media: media, width: 400),
                                 after: changes.isEmpty ? nil : StripRenderer.render(draft.preview(changes), media: media, width: 400))
                if mode != .edit { notice = "agent.historyAction" }
            } catch is CancellationError {
            } catch is RoomFailure { notice = "agent.changed" }
            catch is URLError { notice = "room.offline" }
            catch { notice = "agent.roomUnsupported" }
        }
    }

    private func previewTake() {
        guard let proposal, let change = proposal.take, proposal.draft.matches(snapshot),
              let source = ownedTakes.first(where: { $0.id == change.after.takeId }) else { return }
        let edit = before ? change.before : change.after
        stopTakePreview()
        loadingTake = Task {
            defer { if !Task.isCancelled { loadingTake = nil } }
            do {
                let data = try await client.asset(source.id, in: access)
                try Task.checkCancellation()
                guard proposal.draft.matches(snapshot) else { notice = "agent.changed"; return }
                let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + (source.kind == "voice" ? ".m4a" : ".mp4"))
                try data.write(to: url, options: .atomic)
                takePreview = url
                takePlayer = MediaComposer.player(for: url, duration: edit.duration, muted: edit.muted)
            } catch { if !Task.isCancelled { notice = "media.failed" } }
        }
    }

    private func stopTakePreview() {
        loadingTake?.cancel()
        loadingTake = nil
        takePlayer?.pause()
        takePlayer = nil
        if let takePreview { try? FileManager.default.removeItem(at: takePreview) }
        takePreview = nil
    }

    private func restyle(_ item: RoomAgentDraft.Item, as style: PirikuraCore.ObjectStyle) async throws -> Data {
        var media: [MediaReference: Data] = [:]
        if case let .image(reference) = item.layer.content {
            guard item.canRestyleAsset, let asset = item.asset else { throw ProjectError.invalidManifest }
            media[reference] = try await client.asset(asset, in: access)
        }
        guard let result = ObjectRender.restyle(item.layer, media: media, as: style, limit: 700),
              result.count <= 2 * 1024 * 1024 else { throw ProjectError.invalidManifest }
        return result
    }

    private func apply() {
        guard var pending = proposal, current != nil, !applying else { return }
        stopTakePreview()
        applying = true
        Task {
            defer { applying = false }
            do {
                if pending.batch == nil {
                    guard pending.draft.matches(snapshot) else { throw ProjectError.invalidManifest }
                    var uploaded: [MediaReference: String] = [:]
                    for (reference, bytes) in pending.derivatives {
                        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                        let asset = try await client.uploadLayerAsset(bytes, digest: hash, in: access)
                        guard pending.draft.matches(snapshot) else { throw ProjectError.invalidManifest }
                        uploaded[reference] = asset.assetId
                    }
                    pending.batch = try pending.draft.batch(for: pending.changes, take: pending.take, uploaded: uploaded)
                    pending.changes = pending.changes.map { $0.recordingUploads(uploaded) }
                    proposal = pending
                }
                guard let batch = pending.batch else { throw ProjectError.invalidManifest }
                let receipt = try await client.apply(batch, in: access)
                guard current != nil, receipt.applied.count == pending.changes.count else {
                    throw ProjectError.invalidManifest
                }
                let checks = zip(pending.changes, receipt.applied).map { change, result in
                    LayerVersion(id: change.id, version: change.after == nil ? nil : result.version)
                }
                let media = receipt.takes?.first
                guard media?.id == pending.take?.after.takeId else { throw ProjectError.invalidManifest }
                if pending.mode == .undo {
                    redo = History(changes: pending.original, take: pending.originalTake, takeVersion: media?.version, checks: checks)
                    undo = nil
                } else {
                    undo = History(changes: pending.changes, take: pending.take, takeVersion: media?.version, checks: checks)
                    redo = nil
                }
                proposal = nil
                let seen = snapshot
                if let refreshed = try? await client.snapshot(access), snapshot == seen, current != nil {
                    snapshot = refreshed
                }
                if pending.mode == .edit, let changed = pending.changes.last(where: { $0.after != nil }) {
                    selected = changed.id
                }
                notice = "agent.applied"
            } catch is RoomFailure {
                proposal = nil
                notice = "agent.changed"
            } catch is ProjectError {
                proposal = nil
                notice = "agent.changed"
            } catch {
                notice = "agent.roomRetry"
            }
        }
    }

    private var isRecording: Bool { speech.isRecording || serverRecorder != nil }

    private func dictate() {
        if serverRecorder != nil { finishServerRecording(); return }
        if speech.isRecording { speech.finish(); return }
        if useDeepThought, let speech = current?.editAgentSpeech, speech.languages.contains(language.rawValue),
           speech.formats.contains("audio/mp4") {
            startServerRecording(seconds: speech.maxSeconds, bytes: speech.maxBytes)
            return
        }
        Task {
            do { try await speech.start(language: language) { message = String($0.prefix(800)) } }
            catch is CancellationError { }
            catch { notice = "agent.speechUnavailable" }
        }
    }

    /// Records one push-to-talk clip (AAC in MP4) for DeepThought, within the room's advertised limits.
    private func startServerRecording(seconds: Int, bytes: Int) {
        Task {
            guard await AVAudioApplication.requestRecordPermission() else { notice = "agent.speechUnavailable"; return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record, mode: .default)
                try session.setActive(true)
                let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
                let recorder = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 16_000,
                    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
                ])
                guard recorder.record(forDuration: TimeInterval(seconds)) else { throw CameraFailure.unavailable }
                serverRecorder = recorder
                serverRecording = url
                serverSpeechBytes = bytes
                notice = nil
                try? await Task.sleep(for: .seconds(seconds))
                if serverRecorder === recorder { finishServerRecording() }
            } catch {
                notice = "agent.speechUnavailable"
            }
        }
    }

    /// Stops the clip and puts DeepThought's transcript in the message field for the participant to review.
    private func finishServerRecording() {
        guard let recorder = serverRecorder, let url = serverRecording else { return }
        recorder.stop()
        serverRecorder = nil
        serverRecording = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let limit = serverSpeechBytes
        Task {
            defer { try? FileManager.default.removeItem(at: url) }
            guard let clip = try? Data(contentsOf: url), !clip.isEmpty, clip.count <= limit else {
                notice = "agent.speechUnavailable"
                return
            }
            do {
                let transcript = try await client.transcribeEdit(clip, mime: "audio/mp4", locale: language.rawValue, in: access)
                message = String(transcript.prefix(800))
                notice = "agent.checkTranscript"
            } catch {
                notice = "agent.speechUnavailable"
            }
        }
    }

    private func cancelServerRecording() {
        guard let recorder = serverRecorder else { return }
        recorder.stop()
        if let serverRecording { try? FileManager.default.removeItem(at: serverRecording) }
        serverRecorder = nil
        serverRecording = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func update() {
        if current == nil {
            clear()
            notice = "room.unavailable"
        } else if serverPlan != nil, !applying, snapshot?.revision != nil, serverPlanRevision != snapshot?.revision {
            serverPlan = nil
            notice = "agent.changed"
        } else if let proposal, !applying, proposal.batch == nil, !proposal.draft.matches(snapshot) {
            stopTakePreview()
            self.proposal = nil
            notice = "agent.changed"
        }
        if !ownedLayers.contains(where: { $0.id == selected }) && !ownedTakes.contains(where: { $0.id == selected }) { selected = nil }
    }

    private func clear() {
        stopTakePreview()
        reviewing?.cancel()
        reviewing = nil
        speech.cancel()
        cancelServerRecording()
        conversation = []
        message = ""
        proposal = nil
        serverPlan = nil
        notice = nil
        if current == nil { undo = nil; redo = nil }
    }

    private enum Mode { case edit, undo, redo }

    private struct Proposal {
        let draft: RoomAgentDraft
        var changes: [RoomAgentDraft.Change]
        let original: [RoomAgentDraft.Change]
        let take: RoomAgentDraft.TakeChange?
        let originalTake: RoomAgentDraft.TakeChange?
        let mode: Mode
        let derivatives: [MediaReference: Data]
        let before: UIImage?
        let after: UIImage?
        var batch: RoomEditBatch?
    }

    private struct LayerVersion {
        let id: String
        let version: String?
    }

    private struct History {
        let changes: [RoomAgentDraft.Change]
        let take: RoomAgentDraft.TakeChange?
        let takeVersion: String?
        let checks: [LayerVersion]

        func matches(_ snapshot: RoomSnapshot) -> Bool {
            guard checks.allSatisfy({ check in snapshot.layers.first { $0.id == check.id }?.version == check.version }) else { return false }
            guard let take else { return true }
            return snapshot.motion?.contains { $0.id == take.after.takeId && $0.version == takeVersion && $0.author == snapshot.memberId } == true
        }
    }
}
