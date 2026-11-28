import AVFoundation
import AVKit
import CoreTransferable
import PhotosUI
import PirikuraCore
import SwiftUI
import UniformTypeIdentifiers

struct MediaStudioView: View {
    @Bindable var model: BoothModel
    let repeatCamera: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var experience: MediaExperience = .livingStrip
    @State private var slotIndex = 0
    @State private var candidate: PhotosPickerItem?
    @State private var movie: URL?
    @State private var player: AVPlayer?
    @State private var audioPlayer: AVAudioPlayer?
    @State private var recorder = AudioTake()
    @State private var selectedLayer: UUID?
    @State private var soundCaption = ""
    @State private var soundTarget: SoundTarget?
    @State private var soundRequest: UUID?
    @State private var playbackRequest: UUID?
    @State private var job = false
    @State private var message: LocalizedStringKey?
    @State private var hostMode: HostMode = .playback
    @State private var keepDays = 30
    @State private var worldScene = WorldScene.nightSky
    @State private var captionsOn = true
    @State private var allowPhotoReplies = true
    @State private var frameTimes: [(start: Double, length: Double)] = []
    @State private var hosted: HostedAccess?
    @State private var remote: HostedSnapshot?
    @State private var grants: [HostedRecipient] = []
    @State private var consent = false
    @State private var unlock = Date.now.addingTimeInterval(3600)
    @State private var label = ""
    @State private var recordingSlot: ShotSlot?
    @State private var printFiles: [String: URL] = [:]
    @State private var propReplyID: String?
    @State private var propPreview: PropPreview?
    @State private var senderCut: Double?
    @State private var recipientCut: Double?
    @State private var propSideBySide: Bool?
    @State private var capsuleMovie = false
    @State private var showing = false

    private let service = HostedKeepsake()
    private enum HostMode: String { case echo, playback, pair, capsule, passProp }
    private enum SoundTarget: Equatable { case frame(UUID), sticker(UUID) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(MediaExperience.allCases) { feature in
                                Button { experience = feature } label: { ExperienceCard(feature: feature, selected: experience == feature) }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(experience == feature ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(soundTarget != nil || job)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                } header: { Text("media.experience") }
                if experience == .livingStrip {
                    Toggle("media.captionsOn", isOn: $captionsOn)
                        .onChange(of: captionsOn) { clearFilm() }
                }
                if experience == .drawnWorld {
                    Picker("world.scene", selection: $worldScene) {
                        ForEach(WorldScene.allCases) { Text(LocalizedStringKey("world." + $0.rawValue)).tag($0) }
                    }
                    Text("world.sceneFooter").font(.footnote).foregroundStyle(.secondary)
                }
                if let project = model.project {
                    if experience == .soundSticker {
                        stickerControls(project)
                    } else {
                        clipControls(project)
                        if !model.together || (experience == .capsule && hosted != nil) { hosting(project) }
                        if experience == .capsule, let origin = project.capsuleSource,
                           let sealed = HostedKeychain.load(origin, kind: HostMode.capsule.rawValue) {
                            Section("media.capsule") {
                                Button("media.capsuleCompare") { renderCapsule(sealed, repeatProject: project) }
                                    .disabled(job || !project.slots.contains { $0.shot != nil })
                            }
                        }
                        if experience == .pairedPrint && !model.together {
                            Section("media.pairedPrint") {
                                ForEach(1...2, id: \.self) { edition in pairedFile(project, edition: edition) }
                            }
                        }
                    }
                }
                if let player {
                    if let propSideBySide { Text(LocalizedStringKey(propSideBySide ? "media.propSideBySide" : "media.propMatchCut")) }
                    if experience == .drawnWorld && movie != nil { Text("media.worldIllustrated") }
                    VideoPlayer(player: player).frame(minHeight: 235)
                        .accessibilityLabel(Text("media.filmPreview"))
                    if experience == .livingStrip && !frameTimes.isEmpty {
                        Button { player.seek(to: .zero); player.play() } label: { Label("media.playAll", systemImage: "play.fill") }
                        ForEach(Array(frameTimes.enumerated()), id: \.offset) { index, time in
                            Button {
                                player.seek(to: CMTime(seconds: time.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                                player.play()
                            } label: {
                                LabeledContent {
                                    Text("media.frameLength \(time.length.formatted(.number.precision(.fractionLength(1))))")
                                } label: { Text("camera.slot \(index + 1)") }
                            }
                        }
                    }
                    if experience == .livingStrip || experience == .soundSticker, let project = model.project {
                        interactiveStickers(project)
                    }
                }
                if let movie, !model.together, !(capsuleMovie && remote?.template == "groupCapsule") {
                    if experience == .passProp, let preview = propPreview, let hosted {
                        propOutput(movie, preview: preview, access: hosted)
                    } else if experience != .passProp {
                        Button("output.photos") { Task { await model.saveMovie(movie) } }.disabled(model.savingToPhotos)
                        ShareLink(item: movie) { Label("output.apps", systemImage: "square.and.arrow.up") }
                    }
                }
                if job { ProgressView("media.processing") }
                if let message { Text(message) }
                if let status = model.message { Text(status) }
            }
            .navigationTitle("media.title")
            .toolbar { Button("common.done") { dismiss() } }
            .task {
                showing = true
                if model.project?.capsuleSource != nil { experience = .capsule }
                choose(experience)
            }
            .onChange(of: experience) { _, feature in choose(feature) }
            .onChange(of: propReplyID) { _, _ in clearPropPreview() }
            .onChange(of: candidate) { _, item in importMotion(item) }
            .onChange(of: model.project) { _, _ in clearFilm(); stopSoundPlayback(); printFiles = [:] }
            .onChange(of: scenePhase) { _, phase in if phase == .background { cancelSound(); stopSoundPlayback() } }
            .onDisappear {
                showing = false
                cancelSound()
                player?.pause()
                stopSoundPlayback()
                propReplyID = nil
                clearPropPreview()
                if capsuleMovie { clearFilm() }
            }
            .sheet(item: $recordingSlot) { slot in
                MotionCameraView(recipe: model.project?.recipe(for: slot.id).look ?? LookRecipe(), passProp: experience == .passProp) { data in
                    Task { await model.attach(data, format: .mp4, to: slot.id, sound: false) }
                }
            }
        }
    }

    @ViewBuilder
    private func clipControls(_ project: Project) -> some View {
        let slot = project.slots[slotIndex]
        let included = project.mediaPlan?.audibleSlots.contains(slot.id) == true
        Section("media.slots") {
            Picker("camera.frame", selection: $slotIndex) {
                ForEach(0..<4) { index in Text("camera.slot \(index + 1)").tag(index) }
            }.disabled(soundTarget != nil)
            if let still = StripRenderer.frame(slot, in: project, media: model.media) {
                Image(uiImage: still).resizable().scaledToFit().frame(maxHeight: 180)
                    .accessibilityLabel(Text("media.framePreview"))
                PhotosPicker("media.importClip", selection: $candidate, matching: .videos).disabled(soundTarget != nil)
                Button("media.recordClip") { recordingSlot = slot }.disabled(soundTarget != nil)
                Button(recorder.isRecording ? "media.finishSound" : "media.recordSound") { captureSound(for: .frame(slot.id)) }
                    .disabled(job || (soundTarget != nil && !recorder.isRecording))
                Toggle("media.approveSound", isOn: Binding(get: { included }, set: { model.allowSound($0, slot: slot.id) }))
                TextField("media.cue", text: Binding(
                    get: { model.project?.mediaPlan?.captions[slot.id] ?? "" },
                    set: { model.setCaption(String($0.prefix(200)), slot: slot.id) }
                ))
                if let shot = slot.shot {
                    if let motion = shot.motion {
                        Button("media.playTake") {
                            Task {
                                let url = await model.fileURL(motion, project: project.id)
                                guard model.project == project else { return }
                                let item = AVPlayerItem(url: url)
                                if let seconds = project.playback(for: slot.id)?.durationLimit {
                                    item.forwardPlaybackEndTime = CMTime(seconds: seconds, preferredTimescale: 600)
                                }
                                let take = AVPlayer(playerItem: item)
                                take.isMuted = !included
                                player = take
                                take.play()
                            }
                        }
                    }
                    if let sound = shot.sound {
                        Button("media.playSound") { play(sound, project: project.id) }
                    }
                }
            }
        }
        if !model.together && experience != .passProp {
            if experience == .livingStrip && !StripRenderer.frameTrim(project.design.theme).isEmpty {
                Toggle("media.seasonalMotion", isOn: Binding(get: { project.mediaPlan?.seasonalMotion == true },
                                                            set: { model.setSeasonalMotion($0) }))
                    .disabled(job || soundTarget != nil)
            }
            Button("media.render", action: render).disabled(job || soundTarget != nil || !project.slots.contains { $0.shot != nil })
        }
    }

    @ViewBuilder
    private func stickerControls(_ project: Project) -> some View {
        let layers = project.design.layers.filter {
            $0.category == .sticker || $0.category == .object || project.mediaPlan?.stickerSounds[$0.id] != nil
        }
        Section("media.soundSticker") {
            Picker("editor.layer", selection: $selectedLayer) {
                Text("editor.noLayer").tag(UUID?.none)
                ForEach(Array(layers.enumerated()), id: \.element.id) { index, layer in
                    Text("media.layer \(index + 1)").tag(Optional(layer.id))
                }
            }.disabled(soundTarget != nil || job)
            if let selectedLayer {
                TextField("media.cue", text: $soundCaption)
                Button(recorder.isRecording ? "media.finishSound" : "media.recordSound") {
                    captureSound(for: .sticker(selectedLayer))
                }.disabled(job || (soundTarget != nil && !recorder.isRecording))
                if let attached = project.mediaPlan?.stickerSounds[selectedLayer] {
                    if !attached.caption.isEmpty { Text(verbatim: attached.caption) }
                    Button("media.playSound") { play(attached.reference, project: project.id) }
                        .disabled(attached.isMuted || soundTarget != nil)
                    Toggle("media.muteSticker", isOn: Binding(get: { attached.isMuted }, set: { value in
                        model.editStickerSound(selectedLayer) { $0.muted = value }
                    }))
                    if !model.together {
                        Toggle("media.approveSound", isOn: Binding(get: { attached.includedInFilm }, set: { value in
                            model.editStickerSound(selectedLayer) { $0.includedInFilm = value }
                        })).disabled(attached.isMuted)
                        if attached.includedInFilm && !attached.isMuted {
                            Stepper(value: Binding(get: { attached.offset }, set: { value in
                                model.editStickerSound(selectedLayer) { $0.offset = value }
                            }), in: 0...15.75, step: 0.25) {
                                Text("media.soundOffset \(attached.offset.formatted(.number.precision(.fractionLength(0...2))))")
                            }
                        }
                    }
                    Button("media.removeSound", role: .destructive) { model.removeStickerSound(selectedLayer) }
                        .disabled(soundTarget != nil || job)
                }
            }
        }
        if !model.together {
            Button("media.render", action: render).disabled(job || soundTarget != nil || !project.slots.contains { $0.shot != nil })
        }
    }

    @ViewBuilder
    private func interactiveStickers(_ project: Project) -> some View {
        let layers = project.design.layers.filter { project.mediaPlan?.stickerSounds[$0.id] != nil }
        if !layers.isEmpty {
            Section("media.soundSticker") {
                ForEach(Array(layers.enumerated()), id: \.element.id) { index, layer in
                    if let sound = project.mediaPlan?.stickerSounds[layer.id] {
                        Button { play(sound.reference, project: project.id) } label: {
                            HStack {
                                stickerThumbnail(layer)
                                if sound.caption.isEmpty { Text("media.layer \(index + 1)") }
                                else { Text(verbatim: sound.caption) }
                                Spacer()
                                Image(systemName: sound.isMuted ? "speaker.slash" : "speaker.wave.2")
                            }
                        }.disabled(sound.isMuted || soundTarget != nil)
                        .accessibilityHint(Text("media.playSound"))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func stickerThumbnail(_ layer: Layer) -> some View {
        if case let .sticker(glyph) = layer.content {
            Text(verbatim: glyph).font(.title2).foregroundStyle(Color(uiColor: StripRenderer.color(layer.color)))
        } else if let reference = layer.content.media.first(where: { $0.format == .png }),
                  let data = model.media[reference], let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: 44, height: 44).accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func hosting(_ project: Project) -> some View {
        Section("media.private") {
            if let hosted {
                if hostMode == .capsule {
                    capsuleControls(project, access: hosted)
                }
                if hostMode == .echo || hostMode == .passProp {
                    Button("media.refreshReplies") { run { try await refreshReplies(hosted) } }.disabled(job)
                    if hostMode == .passProp {
                        propControls(hosted)
                    } else if remote?.media.contains(where: { $0.role == "reply" }) == true {
                        Button("media.renderReplies") { renderReplies(project, access: hosted) }.disabled(job)
                    }
                }
                Button("media.newRecipient") { issueRecipient(hosted) }.disabled(job || (hostMode == .pair && grants.count >= 2))
                ForEach(grants) { grant in
                    VStack(alignment: .leading) {
                        ShareLink(item: grant.url) { Label("media.shareLink", systemImage: "square.and.arrow.up") }
                        Text("media.code \(grant.passcode)").textSelection(.enabled)
                        Text("media.grantExpiry \(Date(timeIntervalSince1970: Double(grant.expires)).formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote)
                        if let edition = grant.edition {
                            pairedFile(project, edition: edition, grant: grant)
                        }
                        Button("room.revoke", role: .destructive) {
                            run {
                                try await service.revoke(grant, access: hosted)
                                grants.removeAll { $0.id == grant.id }
                                printFiles[grant.id] = nil
                                try HostedKeychain.storeRecipients(grants, for: hosted)
                                if hostMode == .passProp { try await refreshReplies(hosted) }
                            }
                        }.disabled(job)
                    }
                }
                Button("album.delete", role: .destructive) {
                    run {
                        try await service.delete(hosted)
                        HostedKeychain.delete(project.id, kind: hostMode.rawValue)
                        HostedKeychain.deleteRecipients(for: hosted)
                        self.hosted = nil
                        remote = nil
                        grants = []
                        clearPropPreview()
                    }
                }.disabled(job)
            } else {
                TextField("media.titleField", text: $label)
                if hostMode == .capsule {
                    DatePicker("media.unlock", selection: $unlock,
                               in: Date.now...Date.now.addingTimeInterval(364 * 86_400))
                    Text("media.capsuleRetention").font(.footnote)
                } else {
                    Picker("media.keepFor", selection: $keepDays) {
                        Text("circles.days1").tag(1)
                        Text("circles.days7").tag(7)
                        if hostMode != .echo && hostMode != .passProp { Text("circles.days30").tag(30) }
                    }
                    .onChange(of: hostMode) { _, mode in if mode == .echo || mode == .passProp { keepDays = min(keepDays, 7) } }
                    if hostMode == .echo { Toggle("media.allowPhotoReplies", isOn: $allowPhotoReplies) }
                    Text("media.keepForFooter").font(.footnote)
                }
                Toggle("media.hostTerms", isOn: $consent)
                Button("media.createPrivate") { createHosted(project) }
                    .disabled(job || !consent || !project.slots.contains { slot in
                        hostMode == .passProp ? slot.shot?.motion != nil : slot.shot != nil
                    })
            }
        }
    }

    @ViewBuilder
    private func capsuleControls(_ project: Project, access: HostedAccess) -> some View {
        Button("media.capsuleCheck") { run { remote = try await service.snapshot(access) } }.disabled(job)
        if let capsuleSnapshot = remote, let unlock = capsuleSnapshot.unlockAt {
            let opens = Date(timeIntervalSince1970: Double(unlock)).formatted(date: .abbreviated, time: .shortened)
            Text("media.capsuleOpens \(opens)")
            if capsuleSnapshot.available {
                Button("media.capsulePlay") { renderCapsule(access, repeatProject: nil) }.disabled(job)
                if project.capsuleSource == nil {
                    Button("media.capsuleRepeat") {
                        run {
                            let source = try await service.snapshot(access)
                            guard source.available else { remote = source; return }
                            if await model.create(together: source.template == "groupCapsule" || project.madeTogether == true,
                                                  capsuleSource: project.id,
                                                  poseCues: source.cues ?? []) {
                                repeatCamera()
                            }
                        }
                    }.disabled(job)
                }
            }
        }
        let expiry = Date(timeIntervalSince1970: Double(access.expires)).formatted(date: .abbreviated, time: .shortened)
        Text("media.grantExpiry \(expiry)").font(.footnote)
    }

    private func choose(_ feature: MediaExperience) {
        hostMode = switch feature {
        case .echo: .echo
        case .passProp: .passProp
        case .capsule: .capsule
        case .pairedPrint: .pair
        default: .playback
        }
        grants = []
        printFiles = [:]
        remote = nil
        propReplyID = nil
        clearPropPreview()
        consent = false
        clearFilm()
        stopSoundPlayback()
        hosted = model.project.flatMap { HostedKeychain.load($0.id, kind: hostMode.rawValue) }
        if let hosted, let project = model.project {
            if hosted.expires > Int(Date.now.timeIntervalSince1970) {
                grants = HostedKeychain.recipients(for: hosted)
                if hostMode == .capsule { run { remote = try await service.snapshot(hosted) } }
            } else {
                HostedKeychain.deleteRecipients(for: hosted)
                HostedKeychain.delete(project.id, kind: hostMode.rawValue)
                self.hosted = nil
            }
        }
    }

    private func importMotion(_ item: PhotosPickerItem?) {
        guard let item, let slot = model.project?.slots[slotIndex].id else { return }
        run {
            guard let bytes = try await item.loadTransferable(type: Data.self) else { throw MediaComposer.Failure.invalidVideo }
            let format: MediaReference.Format = item.supportedContentTypes.contains(.quickTimeMovie) ? .mov : .mp4
            await model.attach(bytes, format: format, to: slot, sound: false)
            candidate = nil
        }
    }

    private func captureSound(for target: SoundTarget) {
        if soundTarget == target, recorder.isRecording {
            let bytes = recorder.finish()
            soundTarget = nil
            soundRequest = nil
            guard let bytes, !bytes.isEmpty else { message = "media.failed"; return }
            let caption = soundCaption
            run {
                switch target {
                case let .frame(slot): await model.attach(bytes, format: .m4a, to: slot, sound: true)
                case let .sticker(layer): await model.attachStickerSound(bytes, layer: layer, caption: caption)
                }
            }
            return
        }
        guard soundTarget == nil, !job else { return }
        player?.pause()
        stopSoundPlayback()
        let request = UUID()
        soundTarget = target
        soundRequest = request
        run {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard soundRequest == request else { return }
            guard granted else { cancelSound(); message = "media.micDenied"; return }
            do { try recorder.start() }
            catch { cancelSound(); throw error }
        }
    }

    private func cancelSound() {
        soundTarget = nil
        soundRequest = nil
        recorder.cancel()
    }

    private func clearFilm() {
        player?.pause()
        if propSideBySide != nil || capsuleMovie, let movie {
            try? FileManager.default.removeItem(at: movie.deletingLastPathComponent())
        }
        movie = nil
        player = nil
        propSideBySide = nil
        capsuleMovie = false
    }

    private func play(_ reference: MediaReference, project: UUID) {
        let request = UUID()
        playbackRequest = request
        Task {
            do {
                let url = await model.fileURL(reference, project: project)
                guard playbackRequest == request, model.project?.id == project, soundTarget == nil else { return }
                player?.pause()
                audioPlayer?.stop()
                try AVAudioSession.sharedInstance().setCategory(.playback)
                audioPlayer = try AVAudioPlayer(contentsOf: url)
                audioPlayer?.play()
            } catch { message = "media.failed" }
        }
    }

    private func stopSoundPlayback() {
        playbackRequest = nil
        audioPlayer?.stop()
    }

    private func render() {
        guard let draft = model.project else { return }
        let feature = experience
        let selectedSlot = slotIndex
        run {
            let local = await localScenes(draft)
            var scenes = local.map(\.scene)
            if feature == .livingStrip && !captionsOn {
                scenes = scenes.map { .init(image: $0.image, video: $0.video, sound: $0.sound, carrySourceAudio: $0.carrySourceAudio,
                                            caption: nil, durationLimit: $0.durationLimit, startAt: $0.startAt, requiresMotion: $0.requiresMotion) }
            }
            if feature == .freeze, let host = local.first(where: { $0.slot == selectedSlot }) ?? local.first {
                scenes = [.init(image: host.scene.image, video: nil, sound: host.scene.sound,
                                carrySourceAudio: false, caption: host.scene.caption)]
            }
            let drawing = draft.design.layers.compactMap { layer -> UIColor? in
                if case .drawing = layer.content { return StripRenderer.color(layer.color) }
                return nil
            }
            let accentColors = drawing.isEmpty ? [StripRenderer.color("#f1b85b"), StripRenderer.color("#c6568c"),
                                                   StripRenderer.color("#ffc77e"), StripRenderer.color("#e7d0eb")] : drawing
            var overlay = feature == .remix ? MediaComposer.remix(scenes.compactMap(\.sound), duration: Double(scenes.count) * 3.75) : []
            if feature == .remix && !overlay.isEmpty {
                scenes = scenes.map { .init(image: $0.image, video: $0.video, sound: nil, carrySourceAudio: false,
                                           caption: $0.caption, durationLimit: $0.durationLimit) }
            }
            let size = CGSize(width: 1080, height: 1920)
            var decoration: UIImage?
            if feature == .livingStrip || feature == .soundSticker {
                decoration = StripRenderer.stickerArtwork(draft, media: model.media, size: size)
                for sound in draft.mediaPlan?.filmSounds(for: draft.design.layers) ?? [] {
                    let url = await model.fileURL(sound.reference, project: draft.id)
                    overlay.append(.init(url: url, at: sound.offset, required: true))
                }
            }
            if feature == .drawnWorld {
                let foreground = draft.design.layers.filter { $0.transform.z >= 0 }
                let doodles = StripRenderer.overlayArtwork(foreground, media: model.media, size: size)
                decoration = WorldScene.compose(worldScene.render(size: size), under: doodles, size: size)
            }
            let seasonalColors = feature == .livingStrip && draft.mediaPlan?.seasonalMotion == true
                ? StripRenderer.frameTrim(draft.design.theme) : []
            let accent: MediaComposer.SceneAccent?
            if !seasonalColors.isEmpty {
                accent = MediaComposer.SceneAccent(colors: seasonalColors, pulse: 1.2, animate: !reducedMotion)
            } else if (feature == .drawnWorld && decoration == nil) || (feature == .remix && !overlay.isEmpty) {
                accent = MediaComposer.SceneAccent(colors: accentColors, pulse: 0.55, animate: !reducedMotion)
            } else {
                accent = nil
            }
            let film = try await MediaComposer.makeFilm(scenes, overlay: overlay, size: size, accent: accent, decoration: decoration,
                                                        animateDecoration: feature == .drawnWorld && !reducedMotion,
                                                        sceneLabel: feature == .drawnWorld ? String(localized: "media.worldIllustrated") : nil)
            guard model.project == draft, experience == feature else {
                try? FileManager.default.removeItem(at: film.deletingLastPathComponent())
                message = "agent.changed"
                return
            }
            movie = film
            player = AVPlayer(url: film)
            frameTimes = feature == .livingStrip ? await Self.timeline(scenes) : []
        }
    }

    /// Where each frame starts in the rendered film, by the composer's rule: clips up to their limit (4 s), stills 3.75 s.
    private static func timeline(_ scenes: [MediaComposer.Segment]) async -> [(start: Double, length: Double)] {
        var start = 0.0
        var times: [(start: Double, length: Double)] = []
        for scene in scenes {
            var length = 3.75
            if let video = scene.video, let duration = try? await AVURLAsset(url: video).load(.duration).seconds, duration.isFinite {
                length = min(max(0.1, duration - scene.startAt), scene.durationLimit ?? 4)
            }
            times.append((start, length))
            start += length
        }
        return times
    }

    private func localScenes(_ draft: Project) async -> [(slot: Int, scene: MediaComposer.Segment)] {
        var scenes: [(slot: Int, scene: MediaComposer.Segment)] = []
        for (index, slot) in draft.slots.enumerated() {
            if let scene = await model.mediaScene(for: slot, in: draft) { scenes.append((index, scene)) }
        }
        return scenes
    }

    private func createHosted(_ project: Project) {
        let mode = hostMode
        run {
            let kind = mode == .passProp ? "echo" : mode.rawValue
            let captions: [String]
            if mode == .capsule {
                captions = project.capsulePoseCues(together: project.madeTogether == true)
            } else {
                captions = kind == "echo" ? project.slots.map { project.mediaPlan?.captions[$0.id] ?? "" } : []
            }
            let template = mode == .echo && !allowPhotoReplies ? "echoVideo" : mode.rawValue
            let request = try await service.create(kind: kind, template: template, title: String(label.prefix(80)),
                                                   cues: captions, unlock: mode == .capsule ? unlock : nil,
                                                   keepDays: mode == .capsule ? nil : min(keepDays, kind == "echo" ? 7 : 30))
            do {
                var revision = request.revision
                if kind == "echo" {
                    var motionContributed = false
                    for (index, slot) in project.slots.enumerated() {
                        guard let frame = StripRenderer.frame(slot, in: project, media: model.media),
                              let bytes = frame.jpegData(compressionQuality: 0.86) else { continue }
                        if var candidate = await model.mediaScene(for: slot, in: project), candidate.video != nil {
                            let approved = candidate.carrySourceAudio
                            candidate.requiresMotion = mode == .passProp
                            let film = try await MediaComposer.makeFilm([candidate], size: CGSize(width: 720, height: 960))
                            defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
                            revision = try await service.upload(Data(contentsOf: film), mime: "video/mp4", slot: index,
                                                                access: request, includeAudio: approved)
                            motionContributed = true
                        } else if mode != .passProp {
                            revision = try await service.upload(bytes, mime: "image/jpeg", slot: index, access: request)
                        }
                    }
                    if mode == .passProp && !motionContributed { throw MediaComposer.Failure.invalidVideo }
                } else if mode == .capsule {
                    for (index, scene) in await localScenes(project) {
                        if scene.video != nil || scene.sound != nil {
                            let film = try await MediaComposer.makeFilm([scene], size: CGSize(width: 640, height: 960))
                            defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
                            revision = try await service.upload(Data(contentsOf: film), mime: "video/mp4", slot: index,
                                                                access: request, includeAudio: scene.carrySourceAudio)
                        } else if let bytes = scene.image.jpegData(compressionQuality: 0.88) {
                            revision = try await service.upload(bytes, mime: "image/jpeg", slot: index, access: request)
                        }
                    }
                } else if let movie {
                    revision = try await service.upload(Data(contentsOf: movie), mime: "video/mp4", slot: 0, access: request)
                } else if let still = StripRenderer.render(project, media: model.media).jpegData(compressionQuality: 0.91) {
                    revision = try await service.upload(still, mime: "image/jpeg", slot: 0, access: request)
                }
                try await service.seal(revision, access: request)
                try HostedKeychain.store(request, project: project.id, kind: mode.rawValue)
                hosted = request
                if mode == .capsule { remote = try? await service.snapshot(request) }
            } catch {
                try? await service.delete(request)
                throw error
            }
        }
    }

    private func renderCapsule(_ access: HostedAccess, repeatProject: Project?) {
        run {
            clearFilm()
            let snapshot = try await service.snapshot(access)
            if repeatProject == nil { remote = snapshot }
            guard snapshot.available else { message = "media.capsuleLocked"; return }
            let scratch = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let current: [(slot: Int, scene: MediaComposer.Segment)] =
                if let repeatProject { await localScenes(repeatProject) } else { [] }
            let group = snapshot.template == "groupCapsule"
            var originals: [MediaComposer.Segment] = []
            var pairs: [(MediaComposer.Segment, MediaComposer.Segment)] = []
            for asset in snapshot.media where asset.role == "keepsake" {
                if repeatProject != nil && !group && !current.contains(where: { $0.slot == asset.slot }) { continue }
                let data = try await service.download(asset, access: access)
                let cue = snapshot.cues.flatMap { $0.indices.contains(asset.slot) ? $0[asset.slot] : nil }
                let original: MediaComposer.Segment
                if asset.mime == "video/mp4" {
                    let file = scratch.appendingPathComponent("original-\(asset.slot).mp4")
                    try data.write(to: file, options: .atomic)
                    original = .init(image: UIImage(), video: file, sound: nil, carrySourceAudio: true,
                                     caption: cue, durationLimit: 45, requiresMotion: true)
                } else if let still = UIImage(data: data) {
                    original = .init(image: still, video: nil, sound: nil, carrySourceAudio: false, caption: cue)
                } else { throw MediaComposer.Failure.invalidVideo }
                originals.append(original)
                if let take = current.first(where: { $0.slot == asset.slot }) { pairs.append((original, take.scene)) }
            }
            if group, repeatProject != nil, let source = originals.first, let image = current.first?.scene.image {
                let film = try await MediaComposer.makeFilm(current.map { $0.scene }, size: CGSize(width: 640, height: 960))
                let later = scratch.appendingPathComponent("repeat.mp4")
                defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
                try FileManager.default.moveItem(at: film, to: later)
                pairs = [(source, .init(image: image, video: later, sound: nil, carrySourceAudio: true,
                                        caption: nil, durationLimit: 45, requiresMotion: true))]
            }
            let result = if repeatProject != nil {
                try await MediaComposer.compareCapsule(pairs)
            } else {
                try await MediaComposer.makeFilm(originals, size: CGSize(width: 640, height: 960))
            }
            let confirmation = try? await service.snapshot(access)
            guard showing, confirmation?.available == true, confirmation?.revision == snapshot.revision else {
                try? FileManager.default.removeItem(at: result.deletingLastPathComponent())
                message = "media.capsuleLocked"
                return
            }
            movie = result
            capsuleMovie = true
            player = AVPlayer(url: result)
        }
    }

    private func issueRecipient(_ access: HostedAccess) {
        let availableEdition = (1...2).first { edition in !grants.contains { $0.edition == edition } }
        run {
            var grant = try await service.issue(access)
            if hostMode == .pair { grant.edition = availableEdition }
            do {
                let published = grants + [grant]
                try HostedKeychain.storeRecipients(published, for: access)
                grants = published
            } catch {
                try? await service.revoke(grant, access: access)
                throw error
            }
        }
    }

    private func pairedFile(_ project: Project, edition: Int, grant: HostedRecipient? = nil) -> some View {
        let key = grant?.id ?? "offline-\(edition)"
        let title: LocalizedStringKey = if grant == nil { "media.pairedOffline \(edition)" } else { "media.pairedPostcard \(edition)" }
        return Group {
            if let print = printFiles[key] {
                ShareLink(item: print) { Label(title, systemImage: "printer") }
            } else {
                Button(title) { createPairedPrint(project, playback: grant?.url, edition: edition, key: key) }
                    .disabled(!project.slots.contains { $0.shot != nil })
            }
        }
    }

    private func createPairedPrint(_ project: Project, playback: URL?, edition: Int, key: String) {
        do {
            let pdf = StripRenderer.postcardPDF(project, media: model.media, playback: playback, edition: edition)
            let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let output = folder.appendingPathComponent("Pirikura-\(edition).pdf")
            try pdf.write(to: output, options: .atomic)
            printFiles[key] = output
        } catch { message = "error.export" }
    }

    @ViewBuilder
    private func propControls(_ access: HostedAccess) -> some View {
        let replies = remote?.media.filter { $0.role == "reply" && $0.mime == "video/mp4" } ?? []
        if !replies.isEmpty {
            Picker("media.propReply", selection: $propReplyID) {
                Text("media.propChooseReply").tag(String?.none)
                ForEach(Array(replies.enumerated()), id: \.element.id) { index, reply in
                    Text("media.propReplySlot \(index + 1) \(reply.slot + 1)").tag(Optional(reply.id))
                }
            }.disabled(job)
            if propPreview == nil {
                Button("media.propPreview") { preparePropPreview(access) }.disabled(job || propReplyID == nil)
            }
        }
        if let preview = propPreview {
            Text("media.propCutInstructions").font(.footnote)
            propTake(preview.senderPlayer, title: "media.propSender", mark: "media.propMarkExit", cut: $senderCut)
            propTake(preview.recipientPlayer, title: "media.propReply", mark: "media.propMarkEntry", cut: $recipientCut)
            Button("media.propMatchCut") { renderProp(preview, access: access, sideBySide: false) }
                .disabled(job || senderCut == nil || recipientCut == nil)
            Button("media.propSideBySide") { renderProp(preview, access: access, sideBySide: true) }.disabled(job)
            Text("media.propRetake").font(.footnote)
        }
    }

    private func propTake(_ video: AVPlayer, title: LocalizedStringKey, mark: LocalizedStringKey, cut: Binding<Double?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            VideoPlayer(player: video).frame(minHeight: 160).accessibilityLabel(Text(title))
            Button(mark) {
                video.pause()
                let point = video.currentTime().seconds
                let duration = video.currentItem?.duration.seconds ?? 0
                guard duration.isFinite, (0.08..<max(0.08, duration - 0.08)).contains(point) else {
                    message = "media.propInvalidMark"
                    return
                }
                message = nil
                cut.wrappedValue = point
                clearFilm()
            }.disabled(job)
            if let point = cut.wrappedValue {
                let duration = video.currentItem?.duration.seconds ?? 0
                if duration.isFinite, duration > 0.2 {
                    // Drag the marker; the video follows so the exact frame is visible.
                    Slider(value: Binding(get: { point }, set: { value in
                        cut.wrappedValue = value
                        video.seek(to: CMTime(seconds: value, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    }), in: 0.08...(duration - 0.08)) { editing in
                        if !editing { clearFilm() }
                    } label: { Text(mark) }
                    .disabled(job)
                }
                Text("media.propMark \(point.formatted(.number.precision(.fractionLength(2))))").font(.caption)
            }
        }
    }

    @ViewBuilder
    private func propOutput(_ url: URL, preview: PropPreview, access: HostedAccess) -> some View {
        if preview.reply.downloadApproved == true {
            Button("output.photos") {
                run {
                    let reply = try await currentPropReply(preview, access: access)
                    guard reply.downloadApproved == true else { throw URLError(.noPermissionsToReadFile) }
                    await model.saveMovie(url)
                }
            }.disabled(job || model.savingToPhotos)
        }
        if preview.reply.externalApproved == true {
            ShareLink(item: PropShare(movie: url, access: access, sender: preview.sender.id, reply: preview.reply.id),
                      preview: SharePreview(Text("media.passProp"))) {
                Label("output.apps", systemImage: "square.and.arrow.up")
            }.disabled(job)
        }
        if preview.reply.downloadApproved != true || preview.reply.externalApproved != true {
            Text("media.propOutputPermission").font(.footnote)
        }
    }

    private func refreshReplies(_ access: HostedAccess) async throws {
        let snapshot = try await service.snapshot(access)
        remote = snapshot
        if let selection = propReplyID, !snapshot.media.contains(where: { $0.id == selection }) {
            propReplyID = nil
            clearPropPreview()
        }
    }

    private func preparePropPreview(_ access: HostedAccess) {
        guard let replyID = propReplyID else { return }
        run {
            let snapshot = try await service.snapshot(access)
            remote = snapshot
            guard let reply = snapshot.media.first(where: { $0.id == replyID && $0.role == "reply" && $0.mime == "video/mp4" }),
                  let sender = snapshot.media.first(where: { $0.slot == reply.slot && $0.role == "cue" && $0.mime == "video/mp4" }) else {
                throw URLError(.resourceUnavailable)
            }
            let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let senderURL = folder.appendingPathComponent("sender.mp4")
            let replyURL = folder.appendingPathComponent("reply.mp4")
            do {
                try await service.download(sender, access: access).write(to: senderURL, options: [.atomic, .completeFileProtection])
                try await service.download(reply, access: access).write(to: replyURL, options: [.atomic, .completeFileProtection])
                guard hosted?.id == access.id, propReplyID == replyID else { throw CancellationError() }
                propPreview = PropPreview(folder: folder, sender: sender, reply: reply, senderURL: senderURL, replyURL: replyURL,
                                         senderPlayer: AVPlayer(url: senderURL), recipientPlayer: AVPlayer(url: replyURL))
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }

    private func clearPropPreview() {
        if let preview = propPreview {
            preview.senderPlayer.pause()
            preview.recipientPlayer.pause()
            try? FileManager.default.removeItem(at: preview.folder)
            clearFilm()
        }
        propPreview = nil
        senderCut = nil
        recipientCut = nil
    }

    private func currentPropReply(_ preview: PropPreview, access: HostedAccess) async throws -> HostedAsset {
        let snapshot = try await service.snapshot(access)
        guard let reply = snapshot.media.first(where: { $0.id == preview.reply.id }),
              snapshot.media.contains(where: { $0.id == preview.sender.id }) else {
            remote = snapshot
            propReplyID = nil
            clearPropPreview()
            throw URLError(.resourceUnavailable)
        }
        return reply
    }

    private func renderProp(_ preview: PropPreview, access: HostedAccess, sideBySide: Bool) {
        let out = senderCut
        let entry = recipientCut
        run {
            _ = try await currentPropReply(preview, access: access)
            preview.senderPlayer.pause()
            preview.recipientPlayer.pause()
            clearFilm()
            let sender = MediaComposer.Segment(image: UIImage(), video: preview.senderURL, sound: nil, carrySourceAudio: true,
                                               caption: nil, durationLimit: out, requiresMotion: true)
            let reply = MediaComposer.Segment(image: UIImage(), video: preview.replyURL, sound: nil, carrySourceAudio: true,
                                              caption: nil, durationLimit: 8, startAt: entry ?? 0, requiresMotion: true)
            let url: URL
            if sideBySide {
                url = try await MediaComposer.makeSideBySide(sender, reply)
            } else {
                guard out != nil, entry != nil else { throw MediaComposer.Failure.invalidVideo }
                url = try await MediaComposer.makeFilm([sender, reply], size: CGSize(width: 720, height: 960))
            }
            do {
                _ = try await currentPropReply(preview, access: access)
                guard propPreview?.reply.id == preview.reply.id else { throw CancellationError() }
            } catch {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                throw error
            }
            movie = url
            propSideBySide = sideBySide
            player = AVPlayer(url: url)
        }
    }

    private struct PropPreview {
        let folder: URL
        let sender: HostedAsset
        let reply: HostedAsset
        let senderURL: URL
        let replyURL: URL
        let senderPlayer: AVPlayer
        let recipientPlayer: AVPlayer
    }

    private struct PropShare: Transferable {
        let movie: URL
        let access: HostedAccess
        let sender: String
        let reply: String

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(exportedContentType: .mpeg4Movie) { item in
                let current = try await HostedKeepsake().snapshot(item.access).media
                guard current.contains(where: { $0.id == item.sender }),
                      current.contains(where: { $0.id == item.reply && $0.externalApproved == true }) else {
                    throw URLError(.noPermissionsToReadFile)
                }
                return SentTransferredFile(item.movie)
            }
        }
    }

    private func renderReplies(_ project: Project, access: HostedAccess) {
        run {
            let shared = try await service.snapshot(access)
            let local = await localScenes(project)
            var timeline: [MediaComposer.Segment] = []
            var scratch: [URL] = []
            defer { for file in scratch { try? FileManager.default.removeItem(at: file) } }
            for (index, scene) in local {
                timeline.append(scene)
                guard let asset = shared.media.first(where: { $0.role == "reply" && $0.slot == index }) else { continue }
                let bytes = try await service.download(asset, access: access)
                if let photo = UIImage(data: bytes) {
                    timeline.append(.init(image: photo, video: nil, sound: nil, carrySourceAudio: false, caption: nil))
                } else if asset.mime == "video/mp4" {
                    let path = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
                    try bytes.write(to: path, options: .atomic)
                    scratch.append(path)
                    timeline.append(.init(image: scene.image, video: path, sound: nil, carrySourceAudio: false, caption: nil))
                }
            }
            let result = try await MediaComposer.makeFilm(timeline)
            movie = result
            player = AVPlayer(url: result)
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !job else { return }
        job = true
        message = nil
        Task { @MainActor in
            defer { job = false }
            do { try await operation() }
            catch MediaComposer.Failure.invalidSoundPosition { message = "media.soundOutsideFilm" }
            catch { message = "media.failed" }
        }
    }
}

@Observable @MainActor
final class AudioTake {
    private var recorder: AVAudioRecorder?
    private(set) var isRecording = false

    func start() throws {
        guard recorder == nil else { return }
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        defer {
            if self.recorder == nil {
                try? session.setActive(false)
                try? FileManager.default.removeItem(at: url)
            }
        }
        let recorder = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000,
        ])
        guard recorder.record(forDuration: 6) else { throw MediaComposer.Failure.encoding }
        self.recorder = recorder
        isRecording = true
    }

    func finish() -> Data? {
        guard let recorder else { return nil }
        recorder.stop()
        let bytes = try? Data(contentsOf: recorder.url)
        cancel()
        return bytes
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        try? FileManager.default.removeItem(at: recorder.url)
        self.recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}
