import AVFoundation
import AVKit
import Observation
import PirikuraCore
import Speech
import SwiftUI
import UIKit

struct EditingAgentView: View {
    @Bindable var model: BoothModel
    @Binding var selectedLayer: UUID?
    @Binding var compare: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var input = ""
    @State private var notice: LocalizedStringKey?
    @State private var changes: [EditorOperation]?
    @State private var expected: Project?
    @State private var proposed: Project?
    @State private var before = false
    @State private var speech = EditDictation()
    @State private var language = StudioLanguage(preferredLanguage: Locale.preferredLanguages.first ?? "en")
    @State private var history: [String] = []
    @State private var newAssets: [MediaReference: Data] = [:]
    @State private var applying = false
    @State private var mediaPreviewTask: Task<Void, Never>?
    @State private var mediaPreviewURL: URL?
    @State private var mediaPlayer: AVPlayer?
    @State private var identity = AgentIdentity.shared
    @State private var reply: [String] = []
    @State private var showProfile = false
    @State private var suggestions = false

    private var mediaSlots: [Int] {
        let slots = changes?.compactMap { operation -> Int? in
            switch operation {
            case let .trim(slot, _), let .mute(slot), let .unmute(slot): slot
            default: nil
            }
        } ?? []
        return Set(slots).sorted()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Text(verbatim: identity.avatar).font(.title)
                            .frame(width: 48, height: 48).modifier(StudioPanel(cornerRadius: 999))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            identity.title.font(.headline)
                            Text("agent.help").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let layers = model.project?.design.layers.filter({ !$0.locked }), !layers.isEmpty {
                        Picker("editor.layer", selection: $selectedLayer) {
                            Text("agent.selectLayer").tag(UUID?.none)
                            ForEach(Array(layers.enumerated()), id: \.element.id) { index, layer in
                                layerName(layer, number: index + 1).tag(Optional(layer.id))
                            }
                        }.disabled(applying)
                    }
                    if !history.isEmpty {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, prompt in
                            Text(verbatim: prompt).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .modifier(StudioPanel(cornerRadius: 12))
                        }
                    }
                    if !reply.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(reply.enumerated()), id: \.offset) { index, line in
                                if index == 0 { Text(verbatim: line).font(.subheadline.weight(.semibold)) }
                                else { Label { Text(verbatim: line) } icon: { Text(verbatim: "\(index).").monospacedDigit() } }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(StudioPanel(cornerRadius: 14, tint: Color.pirikuraFill.opacity(0.18)))
                        .accessibilityElement(children: .combine)
                    }
                    if suggestions {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(["agent.chip.smaller", "agent.chip.bigger", "agent.chip.undo"], id: \.self) { key in
                                    Button(LocalizedStringKey(key)) {
                                        input = identity.say(String.LocalizationValue(key))
                                        review()
                                    }
                                    .buttonStyle(.pirikuraGlass)
                                }
                            }
                        }
                    }
                    TextField("agent.message", text: $input, axis: .vertical).textFieldStyle(.roundedBorder)
                    HStack {
                        Button("agent.review", action: review).buttonStyle(.pirikuraGlassProminent)
                            .disabled(input.isEmpty || speech.isRecording)
                        Button(speech.isRecording ? "agent.stop" : "agent.speak") {
                            if speech.isRecording { speech.finish() }
                            else { dictate() }
                        }.buttonStyle(.pirikuraGlass)
                    }
                    if speech.isRecording { Label("agent.recording", systemImage: "record.circle").foregroundStyle(.red) }
                    Picker("agent.language", selection: $language) {
                        Text("English").tag(StudioLanguage.english)
                        Text("日本語").tag(StudioLanguage.japanese)
                        Text("한국어").tag(StudioLanguage.korean)
                    }.disabled(speech.isRecording)
                    if let expected, let proposed {
                        let media = model.media.merging(newAssets) { original, _ in original }
                        let image = StripRenderer.render(before ? expected : proposed, media: media, width: 460)
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 460)
                            .accessibilityLabel(Text("agent.preview"))
                        Button(before ? "agent.after" : "agent.before") { stopMediaPreview(); before.toggle() }
                        ForEach(mediaSlots, id: \.self) { slot in
                            Button("agent.previewFrame \(slot + 1)") {
                                previewMedia(slot, in: before ? expected : proposed, expected: expected)
                            }.disabled(model.project != expected || mediaPreviewTask != nil || applying)
                        }
                        if let mediaPlayer { VideoPlayer(player: mediaPlayer).frame(minHeight: 180) }
                        if mediaPreviewTask != nil { ProgressView("media.processing") }
                        Button("agent.apply", action: apply).disabled(model.project != expected || applying).buttonStyle(.pirikuraGlassProminent)
                        Button("scan.cancel", role: .cancel, action: clearProposal)
                    }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                    Button("agent.clear", role: .destructive) {
                        speech.cancel()
                        history = []
                        input = ""
                        notice = nil
                        reply = []
                        suggestions = false
                        identity.stopSpeaking()
                        clearProposal()
                    }
                }.padding()
            }
            .navigationTitle(identity.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { showProfile = true } label: { Label("agent.customize", systemImage: "person.crop.circle.badge.questionmark") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("common.done") { identity.stopSpeaking(); dismiss() } }
            }
            .sheet(isPresented: $showProfile) { AgentProfileView(identity: identity) }
            .onChange(of: selectedLayer) { _, _ in clearProposal() }
            .onChange(of: model.project) { _, project in if project != expected { stopMediaPreview() } }
            .onChange(of: scenePhase) { _, phase in if phase == .background { speech.cancel(); stopMediaPreview() } }
            .onDisappear { speech.cancel(); clearProposal(); history = []; input = "" }
        }
    }

    private func layerName(_ layer: Layer, number: Int) -> Text {
        switch layer.content {
        case let .sticker(glyph), let .text(glyph): Text(verbatim: glyph)
        default: Text("media.layer \(number)")
        }
    }

    private func review() {
        guard let project = model.project else { return }
        clearProposal()
        let command = input
        history = Array((history + [command]).suffix(8))
        input = ""
        let interpretation = EditingAgent.interpret(command, project: project, selectedLayer: selectedLayer)
        if case .unsupported = interpretation, OnDeviceAgent.isAvailable {
            // Apple's on-device model rewrites the request into a command the parser knows; the result is still
            // previewed and confirmed like any other proposal.
            notice = "agent.thinking"
            Task {
                guard let rewritten = await OnDeviceAgent.rewrite(command), let current = model.project else {
                    notice = "agent.unsupported"
                    return
                }
                handle(EditingAgent.interpret(rewritten, project: current, selectedLayer: selectedLayer), project: current)
            }
            return
        }
        handle(interpretation, project: project)
    }

    private func handle(_ interpretation: EditorInterpretation, project: Project) {
        notice = nil
        switch interpretation {
        case let .proposal(operations):
            do {
                let executable = try operations.map { try makeExecutable($0, project: project) }
                expected = project
                changes = executable
                proposed = try EditingAgent.apply(executable, to: project)
                before = false
                notice = operations == [.undo] || operations == [.redo] ? "agent.historyAction" : nil
                suggestions = false
                var lines = [identity.intro()] + operations.map { identity.describe($0, project: project) }
                if identity.detail == .detailed { lines.append(identity.say("agent.detailNote")) }
                reply = lines
                identity.speak(lines.joined(separator: ". "))
            } catch { notice = "agent.unsupported"; clearProposal() }
        case .selectLayer: notice = "agent.selectLayer"
        case .quoteCaption: notice = "agent.quote"
        case .unsupported: notice = "agent.unsupported"
        }
    }

    private func apply() {
        guard let changes, let expected, model.project == expected else { notice = "agent.changed"; clearProposal(); return }
        stopMediaPreview()
        applying = true
        let assets = newAssets
        Task {
            defer { applying = false; clearProposal() }
            do {
                if changes == [.compare] { compare.toggle(); dismiss() }
                else {
                    try await model.applyAgent(changes, expected: expected, newAssets: assets)
                    if let target = changes.compactMap(\.layerTarget).first { selectedLayer = target }
                    notice = "agent.applied"
                    reply = [identity.say("agent.doneReply")]
                    identity.speak(reply[0])
                    suggestions = identity.initiative == .suggests && changes.contains { $0.layerTarget != nil }
                }
            } catch { notice = "agent.changed" }
        }
    }

    private func previewMedia(_ index: Int, in project: Project, expected: Project) {
        stopMediaPreview()
        notice = nil
        mediaPreviewTask = Task {
            defer { if !Task.isCancelled { mediaPreviewTask = nil } }
            do {
                guard var scene = await model.mediaScene(for: project.slots[index], in: project) else {
                    throw MediaComposer.Failure.noFrames
                }
                scene.requiresMotion = scene.video != nil
                let url = try await MediaComposer.makeFilm([scene], size: CGSize(width: 480, height: 640))
                guard !Task.isCancelled, model.project == expected else {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                    return
                }
                mediaPreviewURL = url
                mediaPlayer = AVPlayer(url: url)
            } catch { if !Task.isCancelled { notice = "media.failed" } }
        }
    }

    private func stopMediaPreview() {
        mediaPreviewTask?.cancel()
        mediaPreviewTask = nil
        mediaPlayer?.pause()
        mediaPlayer = nil
        if let mediaPreviewURL { try? FileManager.default.removeItem(at: mediaPreviewURL.deletingLastPathComponent()) }
        mediaPreviewURL = nil
    }

    private func makeExecutable(_ operation: EditorOperation, project: Project) throws -> EditorOperation {
        guard case let .restyle(id, style) = operation else { return operation }
        guard let item = project.design.layers.first(where: { $0.id == id && !$0.locked }) else {
            throw ProjectError.invalidManifest
        }
        guard let styled = ObjectRender.restyle(item, media: model.media, as: style) else { throw ProjectError.invalidManifest }
        let reference = MediaReference(format: .png)
        newAssets[reference] = styled
        return .replaceAsset(id, reference)
    }

    private func dictate() {
        Task {
            do {
                try await speech.start(language: language) { transcript in input = String(transcript.prefix(800)) }
            } catch is CancellationError {
            } catch { notice = "agent.speechUnavailable" }
        }
    }

    private func clearProposal() {
        stopMediaPreview()
        changes = nil
        expected = nil
        proposed = nil
        newAssets = [:]
    }
}

@Observable @MainActor
final class EditDictation {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var installed = false
    private var audioActive = false
    private var sessionID: UUID?
    private var limit: Task<Void, Never>?
    private(set) var isRecording = false

    func start(language: StudioLanguage, transcript: @escaping @MainActor (String) -> Void) async throws {
        cancel()
        let locale = switch language {
        case .english: Locale(identifier: "en-US")
        case .japanese: Locale(identifier: "ja-JP")
        case .korean: Locale(identifier: "ko-KR")
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition,
              recognizer.isAvailable else { throw MediaComposer.Failure.encoding }
        let id = UUID()
        sessionID = id
        defer { if sessionID == id && !isRecording { sessionID = nil } }
        let permission = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard sessionID == id else { throw CancellationError() }
        guard permission == .authorized else { throw MediaComposer.Failure.encoding }
        let microphoneAllowed = await AVAudioApplication.requestRecordPermission()
        guard sessionID == id else { throw CancellationError() }
        guard microphoneAllowed else { throw MediaComposer.Failure.encoding }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        audioActive = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { cancel(); throw MediaComposer.Failure.encoding }
        let buffer = SFSpeechAudioBufferRecognitionRequest()
        buffer.requiresOnDeviceRecognition = true
        buffer.shouldReportPartialResults = true
        request = buffer
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { samples, _ in buffer.append(samples) }
        installed = true
        recognition = recognizer.recognitionTask(with: buffer) { [weak self] result, error in
            let spoken = result?.bestTranscription.formattedString
            let end = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self, self.sessionID == id else { return }
                if let spoken { transcript(spoken) }
                if end {
                    self.finish()
                    self.sessionID = nil
                    self.recognition = nil
                }
            }
        }
        do { try engine.start() }
        catch { cancel(); throw error }
        isRecording = true
        limit = Task {
            do { try await Task.sleep(for: .seconds(12)); finish() }
            catch {}
        }
    }

    func finish() {
        limit?.cancel()
        limit = nil
        if installed { engine.inputNode.removeTap(onBus: 0); installed = false }
        engine.stop()
        request?.endAudio()
        request = nil
        isRecording = false
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false)
            audioActive = false
        }
    }

    func cancel() {
        sessionID = nil
        finish()
        recognition?.cancel()
        recognition = nil
    }
}
