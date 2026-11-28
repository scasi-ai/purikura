import AVKit
import CryptoKit
import PirikuraCore
import SwiftUI

struct GroupMotionView: View {
    let access: RoomAccess
    let model: BoothModel
    let projectID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var snapshot: RoomSnapshot?
    @State private var candidate: Candidate?
    @State private var editingTake: SharedTake?
    @State private var checkedMembers: Set<String> = []
    @State private var attested = false
    @State private var selectedTakes: Set<String> = []
    @State private var selectedCues: Set<String> = []
    @State private var filmMode = RoomFilmMode.living
    @State private var freezeSlot: Int?
    @State private var viewpoints: [String] = []
    @State private var primaryVoice: String?
    @State private var player: AVPlayer?
    @State private var worldReviewFile: URL?
    @State private var presenting = false
    @State private var busy = false
    @State private var message: LocalizedStringKey?
    private let client = RoomClient(origin: PirikuraEndpoint.origin)

    private struct Candidate {
        let slot: Int
        let slotID: UUID
        let projectID: UUID
        let voice: Bool
        let reference: MediaReference
        let durationLimit: Double?
        let source: URL
        let isDerivative: Bool

        func matches(_ project: Project?) -> Bool {
            guard let project, project.id == projectID, project.slots.indices.contains(slot),
                  project.slots[slot].id == slotID, let playback = project.playback(for: slotID) else { return false }
            return (voice ? playback.recording : playback.motion) == reference && playback.durationLimit == durationLimit
        }

        func removeDerivative() {
            if isDerivative { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let project = model.project, snapshot?.finalized == false {
                    Section("room.motion") {
                        ForEach(Array(project.slots.enumerated()), id: \.element.id) { index, slot in
                            if slot.shot?.motion != nil {
                                Button("room.motionFrame \(index + 1)") { prepare(project, slot: index, voice: false) }.disabled(busy)
                            }
                            if slot.shot?.sound != nil {
                                Toggle("room.includeVoiceFrame \(index + 1)", isOn: Binding(
                                    get: { model.project?.playback(for: slot.id)?.recording != nil },
                                    set: { model.allowSound($0, slot: slot.id) }
                                )).disabled(busy)
                                if project.playback(for: slot.id)?.recording != nil {
                                    Button("room.voiceFrame \(index + 1)") { prepare(project, slot: index, voice: true) }.disabled(busy)
                                }
                            }
                        }
                    }
                }
                if let player { VideoPlayer(player: player).frame(minHeight: 220) }
                if let candidate, let snapshot { review(candidate, snapshot: snapshot) }
                if let snapshot {
                    roomTakes(snapshot)
                    if snapshot.finalAvailable { renderControls(snapshot) }
                }
                if busy { ProgressView() }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle("room.motion")
            .toolbar {
                Button("common.done") { dismiss() }
                Button("media.refreshReplies") { run {} }.disabled(busy)
            }
            .task { presenting = true; await refresh() }
            .sheet(item: $editingTake) { take in
                TakeSettingsView(take: take) { edit in
                    editingTake = nil
                    run {
                        guard let drafted = snapshot, !drafted.finalized,
                              let latest = try? await client.snapshot(access), latest.revision == drafted.revision,
                              latest.motion?.contains(take) == true else { message = "agent.changed"; return }
                        _ = try await client.apply(RoomEditBatch(baseRevision: latest.revision, edits: [], takes: [edit]), in: access)
                    }
                }
            }
            .task(id: filmMode) {
                guard filmMode == .world else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    if !busy { await refresh() }
                }
            }
            .onChange(of: filmMode) { _, _ in
                selectedTakes = []
                clearWorldReview()
                player?.pause()
                player = nil
            }
            .onChange(of: freezeSlot) { _, _ in viewpoints = [] }
            .onChange(of: model.project) { _, project in
                if let candidate, !candidate.matches(project) { discardCandidate(); message = "agent.changed" }
            }
            .onDisappear { presenting = false; discardCandidate(); clearWorldReview(); player?.pause() }
        }
    }

    private func review(_ take: Candidate, snapshot: RoomSnapshot) -> some View {
        let people = snapshot.members.filter { ["host", "approved"].contains($0.status) }
        return Section("room.preview") {
            Text(take.voice ? "room.voiceNotice" : "room.reviewNotice")
            ForEach(people) { person in
                Toggle(isOn: Binding(get: { checkedMembers.contains(person.id) }, set: { yes in
                    if yes { checkedMembers.insert(person.id) } else { checkedMembers.remove(person.id) }
                })) { Text(verbatim: person.name) }
            }
            Toggle("room.allVisibleApproved", isOn: $attested)
            Button("room.publish") { upload(take, people: people.filter { checkedMembers.contains($0.id) }) }
                .disabled(!attested || checkedMembers.isEmpty || busy)
            Button("scan.cancel", role: .cancel) { discardCandidate() }.disabled(busy)
        }
    }

    private func roomTakes(_ snapshot: RoomSnapshot) -> some View {
        Section("room.motion") {
            ForEach(snapshot.motion ?? []) { take in
                Button {
                    run {
                        let bytes = try await client.asset(take.id, in: access)
                        let url = try temporary(bytes, suffix: take.kind == "voice" ? "m4a" : "mp4")
                        player = MediaComposer.player(for: url, duration: take.duration, muted: take.muted == true)
                    }
                } label: {
                    takeTitle(take, snapshot: snapshot)
                }
                if !snapshot.finalized, take.author == access.memberId {
                    Button("room.editTake") { editingTake = take }.disabled(busy)
                }
                if take.muted != true, take.participants.contains(access.memberId) {
                    let granted = snapshot.approvals.contains {
                        $0.subject == take.subject && $0.member == access.memberId && $0.purpose == "download" && $0.granted == 1
                    }
                    Button(granted ? "room.withdrawMotion" : "room.approveMotion") {
                        run {
                            try await client.consent(subject: take.subject, purpose: "download", audience: "room",
                                                     granted: !granted, in: access)
                        }
                    }
                }
            }
        }
    }

    private func takeTitle(_ take: SharedTake, snapshot: RoomSnapshot) -> some View {
        VStack(alignment: .leading) {
            Text(take.kind == "voice" ? "room.voiceFrame \(take.slot + 1)" : "room.motionFrame \(take.slot + 1)")
            if let member = snapshot.members.first(where: { $0.id == take.author }) {
                Text(verbatim: member.name).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func renderControls(_ snapshot: RoomSnapshot) -> some View {
        let ready = switch filmMode {
        case .living: snapshot.filmAvailable == true
        case .remix: snapshot.remixAvailable == true
        case .freeze: snapshot.freezeViewpoints != nil
        case .world: snapshot.world != nil
        }
        let frames = Set(snapshot.admittedPreviews.map(\.slot))
        let eligible = snapshot.motion?.filter { take in
            take.downloadApproved && (frames.contains(take.slot) || (filmMode == .remix && take.kind == "voice"))
        } ?? []
        let willIncludeVoice = eligible.contains { $0.kind == "voice" && selectedTakes.contains($0.id) }
        let sounds = snapshot.stickerSounds ?? []
        let cues = filmMode == .living ? (snapshot.stickerFilmCues ?? []).filter {
            $0.layerId != nil && $0.downloadApproved && $0.offsetMs < frames.count * 3750
        } : []
        return Section("media.render") {
            Picker("media.experience", selection: $filmMode) {
                Text("media.livingStrip").tag(RoomFilmMode.living)
                Text("media.remix").tag(RoomFilmMode.remix)
                Text("media.freeze").tag(RoomFilmMode.freeze)
                Text("media.drawnWorld").tag(RoomFilmMode.world)
            }.disabled(busy)
            if ready {
                if filmMode == .world, let world = snapshot.world {
                    worldControls(world, snapshot: snapshot)
                } else {
                    availableFilmControls(snapshot)
                }
            } else if filmMode == .freeze {
                freezeControls(snapshot)
            } else {
                if filmMode == .world { Text("media.roomWorldReview").font(.footnote) }
                if filmMode == .remix { Text("media.remixSelectVoice").font(.footnote) }
                ForEach(eligible) { take in
                    Toggle(isOn: Binding(get: { selectedTakes.contains(take.id) }, set: { enabled in
                        if enabled {
                            var updated = selectedTakes
                            if filmMode != .remix || take.kind != "voice" {
                                let sameFrame = eligible.filter { $0.kind == take.kind && $0.slot == take.slot }.map(\.id)
                                updated.subtract(sameFrame)
                            }
                            guard updated.count < 8 else { message = "media.takeLimit"; return }
                            updated.insert(take.id)
                            selectedTakes = updated
                        } else { selectedTakes.remove(take.id) }
                    })) {
                        takeTitle(take, snapshot: snapshot)
                    }
                }
                ForEach(cues) { cue in
                    Toggle(isOn: Binding(get: { selectedCues.contains(cue.subject) }, set: { enabled in
                        if enabled {
                            var updated = selectedCues.intersection(cues.map(\.subject))
                            updated.subtract(cues.filter { $0.layerId == cue.layerId }.map(\.subject))
                            guard updated.count < 4 else { message = "room.stickerCueLimit"; return }
                            updated.insert(cue.subject)
                            selectedCues = updated
                        } else { selectedCues.remove(cue.subject) }
                    })) {
                        let index = sounds.firstIndex { $0.subject == cue.soundSubject } ?? 0
                        Text("room.includeStickerCue \(index + 1) \((Double(cue.offsetMs) / 1000).formatted())")
                    }
                }
                Button("media.render") {
                    run {
                        try await client.finishFilm(assets: selectedTakes.intersection(eligible.map(\.id)).sorted(),
                                                    revision: snapshot.revision, mode: filmMode, animateDoodles: !reduceMotion,
                                                    stickerCues: selectedCues.intersection(cues.map(\.subject)).sorted(), in: access)
                    }
                }.disabled(busy || (filmMode == .remix && !willIncludeVoice))
            }
        }
    }

    @ViewBuilder
    private func availableFilmControls(_ snapshot: RoomSnapshot) -> some View {
        if filmMode == .remix {
            // The service lays voices on a fixed 0.55 s beat (about 109 BPM).
            Label { Text("media.remixBeat \(109)") } icon: { Image(systemName: "metronome") }.font(.footnote)
        }
        if filmMode == .remix && snapshot.remixRhythmic == false {
            Text("media.remixUnmixed").font(.footnote)
        }
        if filmMode == .freeze, let count = snapshot.freezeViewpoints {
            Text(count == 1 ? "media.freezeHostStill" : "media.freezeRenderedViews \(count)").font(.footnote)
        }
        Button("media.filmPreview") {
            run { player = AVPlayer(url: try temporary(try await client.finalFilm(access, mode: filmMode), suffix: "mp4")) }
        }
        Button("output.photos") {
            let mode = filmMode
            run {
                let bytes = try await client.finalFilm(access, mode: mode)
                if mode == .living {
                    let output = try await model.keepRoomOutput(bytes, kind: .livingStrip, in: projectID)
                    try await model.saveRoomOutputToPhotos(output, in: projectID)
                    message = model.message
                } else {
                    let file = try temporary(bytes, suffix: "mp4")
                    defer { try? FileManager.default.removeItem(at: file) }
                    await model.saveMovie(file)
                }
            }
        }.disabled(busy || model.savingToPhotos)
    }

    @ViewBuilder
    private func worldControls(_ world: RoomWorld, snapshot: RoomSnapshot) -> some View {
        Text("media.worldIllustrated")
        Text("media.roomWorldReview").font(.footnote)
        Button("media.filmPreview") {
            run {
                let bytes = try await client.finalFilm(access, mode: .world, review: true)
                let authorized = try await client.snapshot(access)
                guard presenting, authorized.world?.subject == world.subject else { return }
                clearWorldReview()
                let file = try temporary(bytes, suffix: "mp4")
                worldReviewFile = file
                player = AVPlayer(url: file)
            }
        }
        if world.reviewers.contains(access.memberId) {
            let granted = snapshot.approvals.contains {
                $0.member == access.memberId && $0.subject == world.subject && $0.purpose == "world" && $0.granted == 1
            }
            Button(granted ? "media.worldWithdraw" : "media.worldApprove") {
                run { try await client.consent(subject: world.subject, purpose: "world", audience: "room", granted: !granted, in: access) }
            }.disabled(busy)
        }
        if world.downloadApproved {
            Button("output.photos") {
                run {
                    let file = try temporary(try await client.finalFilm(access, mode: .world), suffix: "mp4")
                    defer { try? FileManager.default.removeItem(at: file) }
                    await model.saveMovie(file)
                }
            }.disabled(busy)
        }
    }

    private func clearWorldReview() {
        guard let file = worldReviewFile else { return }
        player?.pause()
        player = nil
        worldReviewFile = nil
        try? FileManager.default.removeItem(at: file)
    }

    @ViewBuilder
    private func freezeControls(_ snapshot: RoomSnapshot) -> some View {
        let frames = snapshot.remote?.frames.filter { $0.downloadApproved == true } ?? []
        let poses = Set(snapshot.admittedPreviews.map(\.slot) + frames.filter { $0.member == access.memberId }.map(\.slot)).sorted()
        let voices = snapshot.motion?.filter { $0.kind == "voice" && $0.downloadApproved } ?? []
        Picker("media.freezePose", selection: $freezeSlot) {
            Text("media.freezeChoosePose").tag(Int?.none)
            ForEach(poses, id: \.self) { slot in Text("camera.slot \(slot + 1)").tag(Optional(slot)) }
        }.disabled(busy)
        if let slot = freezeSlot {
            let views = frames.filter { $0.slot == slot && ($0.freezeEligible == true || $0.member == access.memberId) }
            Text("media.freezeChooseViews").font(.footnote)
            let late = frames.filter { $0.slot == slot && $0.freezeEligible != true && $0.member != access.memberId }
                .compactMap { frame in snapshot.members.first { $0.id == frame.member }?.name }
            if !late.isEmpty {
                Label { Text("media.freezeLate \(late.joined(separator: ", "))") } icon: { Image(systemName: "clock.badge.exclamationmark") }
                    .font(.footnote).foregroundStyle(.orange)
            }
            ForEach(views) { view in
                if let member = snapshot.members.first(where: { $0.id == view.member }) {
                    Toggle(isOn: Binding(get: { viewpoints.contains(view.id) }, set: { selected in
                        if selected && viewpoints.count < 3 { viewpoints.append(view.id) }
                        if !selected { viewpoints.removeAll { $0 == view.id } }
                    })) {
                        Text(verbatim: member.name)
                        if let index = viewpoints.firstIndex(of: view.id) { Text("media.freezeViewOrder \(index + 1)") }
                    }.disabled(busy || (viewpoints.count == 3 && !viewpoints.contains(view.id)))
                }
            }
            Picker("media.freezePrimaryVoice", selection: $primaryVoice) {
                Text("media.freezeSilent").tag(String?.none)
                ForEach(voices) { voice in takeTitle(voice, snapshot: snapshot).tag(Optional(voice.id)) }
            }.disabled(busy)
            Button("media.render") {
                run {
                    var assets = viewpoints.filter { id in views.contains { $0.id == id } }
                    if let primaryVoice, voices.contains(where: { $0.id == primaryVoice }) { assets.append(primaryVoice) }
                    try await client.finishFilm(assets: assets, revision: snapshot.revision, mode: .freeze, slot: slot,
                                                animateDoodles: !reduceMotion, in: access)
                }
            }.disabled(busy || !poses.contains(slot))
        }
    }

    private func prepare(_ project: Project, slot: Int, voice: Bool) {
        let frame = project.slots[slot]
        guard let playback = project.playback(for: frame.id), let reference = voice ? playback.recording : playback.motion else { return }
        run {
            discardCandidate()
            let url = await model.fileURL(reference, project: project.id)
            let actual: URL
            if voice {
                if let duration = playback.durationLimit { actual = try await MediaComposer.trimRecording(url, duration: duration) }
                else { actual = url }
            } else {
                guard let still = StripRenderer.frame(frame, in: project, media: model.media) else {
                    throw MediaComposer.Failure.noFrames
                }
                actual = try await MediaComposer.makeFilm([
                    .init(image: still, video: url, sound: nil, carrySourceAudio: false, caption: nil,
                          durationLimit: playback.durationLimit, requiresMotion: true),
                ], size: CGSize(width: 720, height: 960))
            }
            let prepared = Candidate(slot: slot, slotID: frame.id, projectID: project.id, voice: voice, reference: reference,
                                     durationLimit: playback.durationLimit, source: actual, isDerivative: actual != url)
            guard presenting, prepared.matches(model.project) else {
                prepared.removeDerivative()
                message = "agent.changed"
                return
            }
            candidate = prepared
            checkedMembers = []
            attested = false
            player = AVPlayer(url: actual)
        }
    }

    private func discardCandidate() {
        guard let candidate else { return }
        player?.pause()
        player = nil
        candidate.removeDerivative()
        self.candidate = nil
    }

    private func upload(_ take: Candidate, people: [RoomMember]) {
        run {
            guard presenting, take.matches(model.project) else { message = "agent.changed"; return }
            let bytes = try Data(contentsOf: take.source)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            for person in people {
                try await client.localPreviewReview(subject: digest, member: person, granted: true,
                                                    purpose: take.voice ? "voice" : "preview", in: access)
            }
            guard presenting, take.matches(model.project) else { message = "agent.changed"; return }
            try await client.uploadSharedTake(bytes, digest: digest, slot: take.slot, voice: take.voice, members: people, in: access)
            discardCandidate()
        }
    }

    private func refresh() async {
        do {
            let updated = try await client.snapshot(access)
            if updated.world?.subject != snapshot?.world?.subject { clearWorldReview() }
            snapshot = updated
        } catch let failure as RoomFailure where failure.code == "room_unavailable" {
            clearWorldReview()
            snapshot = nil
            message = "room.offline"
        } catch { message = "room.offline" }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do { try await operation(); await refresh() }
            catch let error as RoomFailure where error.code == "approval_required" { message = "room.approvalRequired" }
            catch { message = "media.failed" }
        }
    }

    private func temporary(_ bytes: Data, suffix: String) throws -> URL {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + suffix)
        try bytes.write(to: file, options: .atomic)
        return file
    }

    private struct TakeSettingsView: View {
        let take: SharedTake
        let apply: (RoomTakeEdit) -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var limited: Bool
        @State private var duration: Double
        @State private var muted: Bool

        init(take: SharedTake, apply: @escaping (RoomTakeEdit) -> Void) {
            self.take = take
            self.apply = apply
            _limited = State(initialValue: take.duration != nil)
            _duration = State(initialValue: take.duration ?? 2)
            _muted = State(initialValue: take.muted == true)
        }

        var body: some View {
            NavigationStack {
                Form {
                    Toggle("room.limitTake", isOn: $limited)
                    if limited {
                        Stepper(value: $duration, in: 0.4...(take.kind == "voice" ? 6.0 : 4.0), step: 0.1) {
                            Text("agent.takeDuration \(duration.formatted(.number.precision(.fractionLength(0...3))))")
                        }
                    }
                    if take.kind == "voice" { Toggle("agent.takeMuted", isOn: $muted) }
                }
                .navigationTitle("room.editTake")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("scan.cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("agent.apply") {
                            apply(.init(takeId: take.id, duration: limited ? duration : nil, muted: muted))
                        }
                    }
                }
            }
        }
    }
}
