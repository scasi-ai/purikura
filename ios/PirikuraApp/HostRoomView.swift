import AVFoundation
import AVKit
import CoreImage.CIFilterBuiltins
import CoreTransferable
import CryptoKit
import PirikuraCore
import Security
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

struct HostRoomView: View {
    let model: BoothModel
    let projectID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var access: RoomAccess?
    @State private var snapshot: RoomSnapshot?
    @State private var invites: [RoomInvite] = []
    @State private var createName = ""
    @State private var busy = false
    @State private var offline = false
    @State private var notice: LocalizedStringKey?
    @State private var candidate: PublishedPreview?
    @State private var postcard: RoomPostcard?
    @State private var showClose = false
    @State private var final: UIImage?
    @State private var showRemote = false
    @State private var contactSheet: (version: String, image: UIImage)?
    @State private var queued: [RoomEdit] = []
    @State private var sendingQueue = false
    @State private var outboxUnreadable = false
    @State private var playback: HostedAccess?
    @State private var playbackInvite: HostedRecipient?
    @State private var playbackFilm = false
    @State private var capsule: HostedAccess?
    @State private var capsuleConsent = false
    @State private var capsuleFilm = false
    @State private var capsuleUnlock = Date.now.addingTimeInterval(3600)
    @State private var externalSound = false
    @State private var externalPreview: (subject: String, file: URL, player: AVPlayer)?
    @State private var showShareSafeArea = true
    @State private var showingMotion = false
    @State private var showingDownloads = false
    @State private var showingAgent = false
    @State private var stickerPlayer: AVAudioPlayer?
    @State private var playingSticker: String?
    @State private var stickerPlaybackRequest: UUID?
    @State private var stickerCueSeconds: [String: Int] = [:]

    private let service = RoomClient(origin: PirikuraEndpoint.origin)
    @State private var roomLimit = 10
    @State private var lastSynced: Date?
    private let hosting = HostedKeepsake()

    var body: some View {
        NavigationStack {
            List {
                if access != nil {
                    roomContent
                } else {
                    Section {
                        TextField("room.name", text: $createName)
                    } header: { Text("room.start") } footer: { Text("room.nameFooter") }
                    Section {
                        Stepper(value: $roomLimit, in: 2...10) {
                            LabeledContent("room.peopleLimit") { Text("room.peopleCount \(roomLimit)") }
                        }
                        if let project = model.project {
                            Picker("editor.theme", selection: Binding(
                                get: { project.design.theme.theme },
                                set: { theme in model.edit { $0.theme = ThemeReference(theme: theme) } }
                            )) {
                                ForEach(Theme.allCases) { Text(LocalizedStringKey("theme." + $0.rawValue)).tag($0) }
                            }
                        }
                    } header: { Text("room.setup") } footer: { Text("room.setupFooter") }
                    Section {
                        Label("room.guestsSee", systemImage: "eye")
                        Label("room.expiresNote", systemImage: "clock")
                    }
                    Section {
                        Button("room.start", action: create)
                            .buttonStyle(.pirikuraGlassProminent)
                            .disabled(createName.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    }
                }
                if model.roomOutputProjects.contains(projectID), snapshot?.finalAvailable != true {
                    Button("room.savedDownloads") { showingDownloads = true }
                }
                if let playback { hostedSection(playback) }
                if busy { ProgressView() }
                if offline {
                    Text("room.offline").foregroundStyle(.secondary)
                    if let lastSynced {
                        Label { Text("room.lastSynced \(Text(lastSynced, style: .relative))") } icon: { StatusBadge(kind: .notSynced) }
                            .font(.footnote)
                    }
                }
                if let notice { Text(notice).foregroundStyle(.secondary) }
            }
            .navigationTitle("room.title")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.done") { dismiss() }
                        .accessibilityIdentifier("room.done")
                }
                ToolbarItem(placement: .primaryAction) {
                    if access != nil, snapshot?.finalized == false, model.project != nil {
                        Button("agent.title") { showingAgent = true }
                            .accessibilityIdentifier("room.agent")
                            .disabled(busy)
                    }
                }
            }
            .onChange(of: roomLimit) { _, limit in UserDefaults.standard.set(limit, forKey: "roomLimit." + projectID.uuidString) }
            .task {
                if createName.isEmpty, let name = ProfileKeychain.local?.profile.displayName { createName = name }
                let saved = UserDefaults.standard.integer(forKey: "roomLimit." + projectID.uuidString)
                if (2...10).contains(saved) { roomLimit = saved }
                access = RoomKeychain.load(projectID)
                if let record = HostedKeychain.load(projectID, kind: "groupPlayback"),
                   record.expires > Int(Date.now.timeIntervalSince1970) {
                    playback = record
                    playbackInvite = HostedKeychain.recipients(for: record).first { $0.expires > Int(Date.now.timeIntervalSince1970) }
                }
                if let sealed = HostedKeychain.load(projectID, kind: "capsule"),
                   sealed.expires > Int(Date.now.timeIntervalSince1970) { capsule = sealed }
                if let access {
                    restoreQueue(access)
                    do { invites = try RoomKeychain.invites(for: access) }
                    catch { notice = "room.invitesUnavailable" }
                }
                while !Task.isCancelled {
                    if let access, !busy {
                        await refresh(access)
                        await flush(access)
                    }
                    do { try await Task.sleep(for: .seconds(2)) } catch { break }
                }
            }
            .sheet(item: $candidate) { review($0) }
            .sheet(item: $postcard) { RoomPostcardView(postcard: $0) }
            .sheet(isPresented: $showingDownloads) {
                NavigationStack {
                    RoomDownloadsView(model: model, projectID: projectID, access: access)
                        .toolbar { Button("common.done") { showingDownloads = false } }
                }
            }
            .sheet(isPresented: $showingMotion) {
                if let access { GroupMotionView(access: access, model: model, projectID: projectID) }
            }
            .sheet(isPresented: $showRemote) {
                if let access, let remote = snapshot?.remote { RemoteShootView(access: access, initial: remote) }
            }
            .sheet(isPresented: $showingAgent) {
                if let access, let project = model.project {
                    RoomEditingAgentView(access: access, client: service, layout: project.design.layout, snapshot: $snapshot)
                }
            }
            .confirmationDialog("room.closeConfirm", isPresented: $showClose, titleVisibility: .visible) {
                Button("room.close", role: .destructive) { close() }
                    .accessibilityIdentifier("room.close.confirm")
            }
            .onChange(of: snapshot?.stickerSounds) { _, sounds in
                if let playingSticker, sounds?.contains(where: { $0.subject == playingSticker && $0.shared }) != true {
                    stopStickerSound()
                }
            }
            .onChange(of: snapshot?.externalFilms?.map(\.subject)) { _, subjects in
                if let externalPreview, subjects?.contains(externalPreview.subject) != true { clearExternalPreview() }
            }
            .onChange(of: snapshot?.remote?.contactVersion) { _, version in
                if contactSheet?.version != version { contactSheet = nil }
            }
            .onDisappear { stopStickerSound(); clearExternalPreview() }
        }
    }

    @ViewBuilder
    private var roomContent: some View {
        if let snapshot, let access {
            Section("room.invite") {
                if !snapshot.finalized {
                    if invites.isEmpty {
                        Button("room.invite") { issueInvite(access, copy: false) }
                            .disabled(snapshot.locked || busy)
                    } else {
                        Button("room.copyNewInvite") { issueInvite(access, copy: true) }
                            .disabled(snapshot.locked || busy)
                    }
                    if SharePlayCoordinator.shared.canStart {
                        Button { startSharePlay(access) } label: { Label("shareplay.start", systemImage: "shareplay") }
                            .disabled(snapshot.locked || busy)
                            .accessibilityIdentifier("room.sharePlay")
                    }
                }
                ForEach(invites, id: \.inviteId) { invite in
                    VStack(alignment: .leading, spacing: 9) {
                        let ends = Date(timeIntervalSince1970: Double(invite.expires))
                        if ends > .now {
                            Label { Text("room.inviteEndsIn \(Text(ends, style: .relative))") } icon: { Image(systemName: "timer") }
                                .font(.footnote)
                        } else {
                            Text("room.inviteEnded").font(.footnote).foregroundStyle(.secondary)
                        }
                        ShareLink(item: invite.url) { Label("room.shareInvite", systemImage: "square.and.arrow.up") }
                        Button("room.copy") { UIPasteboard.general.url = invite.url }
                        DisclosureGroup("room.qr") {
                            if let code = qr(invite.url) {
                                Image(uiImage: code).interpolation(.none).resizable().scaledToFit().frame(width: 180, height: 180)
                                    .accessibilityLabel(Text("room.qr"))
                            }
                        }
                        Button("room.revoke", role: .destructive) {
                            perform {
                                try await service.revoke(invite, in: access)
                                guard isCurrentRoom(access) else { return }
                                invites.removeAll { $0.inviteId == invite.inviteId }
                                invites = try RoomKeychain.updateInvites(for: access) { $0.removeAll { $0.inviteId == invite.inviteId } }
                            }
                        }.disabled(busy)
                    }.buttonStyle(.borderless)
                }
                if !snapshot.finalized {
                    Toggle("room.lock", isOn: Binding(get: { snapshot.locked }, set: { locked in
                        perform { try await service.setLocked(locked, in: access) }
                    })).disabled(busy)
                }
            }
            if let project = model.project, !snapshot.finalized {
                presentationControls(snapshot, project: project, access: access)
            }
            let joined = snapshot.members.filter { ["host", "approved"].contains($0.status) }.count
            let full = joined >= roomLimit
            Section {
                if full {
                    Label("room.fullBanner \(roomLimit)", systemImage: "person.3.sequence.fill")
                        .foregroundStyle(.orange)
                    if snapshot.members.contains(where: { $0.status == "pending" }) {
                        Text("room.fullWaiting").font(.footnote).foregroundStyle(.secondary)
                    }
                    if roomLimit >= 8 { Text("room.groupTip").font(.footnote).foregroundStyle(.secondary) }
                }
                ForEach(snapshot.members.filter { $0.status != "removed" && $0.status != "host" }) { guest in
                    HStack {
                        Text(verbatim: guest.name)
                        if guest.status == "pending" { StatusBadge(kind: .waiting) }
                        if guest.status == "approved", let seconds = snapshot.seen?[guest.id] {
                            if seconds > 60 { StatusBadge(kind: .notSynced) }
                            Text("room.seenAgo \(Text(Date.now.addingTimeInterval(-Double(seconds)), style: .relative))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if guest.status == "pending" && !snapshot.finalized {
                            Button("room.approve") { perform { try await service.change(guest, status: "approved", in: access) } }
                                .buttonStyle(.pirikuraGlass)
                                .disabled(full || busy)
                        }
                        Button("room.remove", role: .destructive) {
                            perform { try await service.change(guest, status: "removed", in: access) }
                        }.buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("room.joinedCount \(joined) \(roomLimit)")
            }
            .task(id: full) {
                // Lock enrollment automatically when the room reaches its limit; the host can still unlock.
                if full, !snapshot.locked, !snapshot.finalized, !busy {
                    perform { try await service.setLocked(true, in: access) }
                }
            }
            Button("media.livingStrip") { showingMotion = true }
            let sounds = snapshot.stickerSounds ?? []
            let ownCues = (snapshot.stickerFilmCues ?? []).filter { $0.author == access.memberId }
            if !sounds.isEmpty || !ownCues.isEmpty {
                Section("media.soundSticker") {
                    ForEach(Array(sounds.enumerated()), id: \.element.id) { index, sound in
                        if sound.shared {
                            Button("media.playSticker \(index + 1)") { playStickerSound(sound, access: access) }.disabled(busy)
                        }
                        if sound.author == access.memberId {
                            Button(sound.shared ? "room.withdrawStickerSound" : "room.shareStickerSound") {
                                perform {
                                    try await service.consent(subject: sound.subject, purpose: "voice", audience: "room",
                                                              granted: !sound.shared, in: access)
                                }
                            }.disabled(busy)
                            if sound.shared {
                                stickerCueApproval(sound, snapshot: snapshot, access: access)
                            }
                        }
                    }
                    ForEach(ownCues) { cue in
                        let time = (Double(cue.offsetMs) / 1000).formatted()
                        if let index = sounds.firstIndex(where: { $0.subject == cue.soundSubject && $0.shared }) {
                            Text("room.stickerCueLabel \(index + 1) \(time)")
                        } else {
                            Text("room.stickerCueUnavailable \(time)")
                        }
                        if cue.downloadApproved {
                            Button("room.withdrawStickerCue") {
                                perform {
                                    try await service.consent(subject: cue.subject, purpose: "download", audience: "room",
                                                              granted: false, in: access)
                                }
                            }.disabled(busy)
                        }
                        if snapshot.finalized {
                            if (cue.layerId != nil && cue.downloadApproved) || hasStickerRetention(cue, purpose: "playback", in: snapshot) {
                                forPermission([cue.subject], purpose: "playback", audience: "recipient",
                                              label: "room.allowPlayback", undo: "room.revokePlayback", in: snapshot, access: access)
                            }
                            if (cue.layerId != nil && cue.downloadApproved) || hasStickerRetention(cue, purpose: "capsule", in: snapshot) {
                                forPermission([cue.subject], purpose: "capsule", audience: "recipient",
                                              label: "room.allowCapsule", undo: "room.revokeCapsule", in: snapshot, access: access)
                            }
                        }
                    }
                }
            }
            if !snapshot.finalized {
                Section("remote.title") {
                    Button("remote.schedule") { perform { try await service.scheduleRemote(access); showRemote = true } }
                    if let remote = snapshot.remote {
                        Button("remote.join") { showRemote = true }
                        if let version = remote.contactVersion {
                            Button("remote.contactSheet") {
                                perform {
                                    let bytes = try await service.contactSheet(access, download: false, edition: remote.contactEdition)
                                    guard self.snapshot?.remote?.contactVersion == version, isCurrentRoom(access),
                                          let image = UIImage(data: bytes) else { return }
                                    contactSheet = (version, image)
                                }
                            }.disabled(busy || offline)
                            if let contactSheet, contactSheet.version == version {
                                Image(uiImage: contactSheet.image).resizable().scaledToFit()
                                    .accessibilityLabel(Text("remote.contactSheet"))
                            }
                            if remote.downloadApproved, contactSheet?.version == version {
                                Button("output.photos") {
                                    perform {
                                        let bytes = try await service.contactSheet(access, download: true, edition: remote.contactEdition)
                                        guard isCurrentRoom(access) else { return }
                                        await model.savePhoto(bytes)
                                        notice = model.message
                                    }
                                }.disabled(busy || offline || model.savingToPhotos)
                            }
                        }
                        ForEach(remote.ownFrames ?? remote.frames.filter { $0.member == access.memberId }) { own in
                            forPermission([own.subject], purpose: "preview", audience: "room",
                                          label: "remote.restorePreview \(own.slot + 1)", undo: "remote.withdrawPreview \(own.slot + 1)",
                                          in: snapshot, access: access)
                            if own.previewShared != false || own.downloadApproved == true {
                                forPermission([own.subject], purpose: "download", audience: "room",
                                              label: "room.downloadApprove \(own.slot + 1)", undo: "remote.withdrawDownload \(own.slot + 1)",
                                              in: snapshot, access: access)
                            }
                        }
                    }
                }
            }
            if let project = model.project, !snapshot.finalized {
                Section("room.decorations") {
                    ForEach(project.design.layers) { layer in
                        Button { share(layer, snapshot: snapshot, access: access) } label: {
                            Label(layerLabel(layer), systemImage: "square.and.arrow.up")
                        }.disabled(busy)
                        if let recording = project.mediaPlan?.stickerSounds[layer.id], !recording.isMuted,
                           let shared = snapshot.layers.first(where: {
                               $0.id == layer.id.uuidString.lowercased() && $0.author == access.memberId && $0.kind != "text"
                           }) {
                            Button("room.shareRecording") {
                                shareStickerSound(recording, from: layer.id, project: project.id, layer: shared, access: access)
                            }.disabled(busy)
                        }
                    }
                    if !queued.isEmpty || outboxUnreadable {
                        if !queued.isEmpty { Text("room.pendingEdits \(queued.count)").font(.footnote) }
                        Button("room.discardPending", role: .destructive) {
                            do {
                                try outbox(access).clear()
                                queued = []
                                outboxUnreadable = false
                                notice = nil
                            } catch { notice = "error.draft" }
                        }.disabled(sendingQueue)
                    }
                }
                Section("room.preview") {
                    Text("room.previewNotice").font(.footnote)
                    ForEach(snapshot.slotsNeedingReview, id: \.self) { slot in
                        VStack(alignment: .leading, spacing: 6) {
                            Label { Text("room.needsReview \(slot + 1)").font(.headline) } icon: {
                                Image(systemName: "person.crop.rectangle.badge.xmark").foregroundStyle(.orange)
                            }
                            Text("room.needsReviewHint").font(.caption).foregroundStyle(.secondary)
                            if project.slots.indices.contains(slot), project.slots[slot].shot != nil {
                                Button("room.reviewFresh \(slot + 1)") { prepare(project.slots[slot], in: project, index: slot) }
                                    .accessibilityIdentifier("room.reviewFresh.\(slot)")
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("room.needsReview.\(slot)")
                    }
                    ForEach(Array(project.slots.enumerated()), id: \.element.id) { index, slot in
                        if slot.shot != nil, !snapshot.slotsNeedingReview.contains(index) {
                            Button("camera.slot \(index + 1)") { prepare(slot, in: project, index: index) }
                        }
                    }
                }
                Section("room.final") {
                    ForEach(snapshot.layers) { layer in
                        Text(verbatim: layer.text ?? "•")
                        if layer.author == access.memberId {
                            Button("room.layerDownload") {
                                perform {
                                    try await service.consent(subject: layer.version, purpose: "download", audience: "room",
                                                              granted: true, in: access)
                                    if let subject = layer.assetSubject {
                                        try await service.consent(subject: subject, purpose: "download", audience: "room",
                                                                  granted: true, in: access)
                                    }
                                }
                            }
                        }
                    }
                    ForEach(snapshot.admittedPreviews.filter { $0.participants.contains(access.memberId) }) { preview in
                        if !snapshot.approvals.contains(where: {
                            $0.member == access.memberId && $0.subject == preview.subject && $0.purpose == "download" && $0.granted == 1
                        }) {
                            Button("room.downloadApprove \(preview.slot + 1)") {
                                perform { try await service.consent(subject: preview.subject, purpose: "download", audience: "room", granted: true, in: access) }
                            }
                        }
                    }
                    let pending = FinalApprovals.pending(in: snapshot)
                    if !snapshot.admittedPreviews.isEmpty {
                        if pending.isEmpty {
                            Label("room.everyoneApproved", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        } else {
                            ForEach(FinalApprovals.waitingMembers(in: snapshot)) { member in
                                VStack(alignment: .leading, spacing: 2) {
                                    Label { Text(verbatim: member.name).font(.headline) } icon: {
                                        Image(systemName: "clock").foregroundStyle(.orange)
                                    }
                                    ForEach(Array(pending.filter { $0.member == member.id }.enumerated()), id: \.offset) { _, item in
                                        waitingText(item).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                            let blockedSlots = Array(Set(pending.compactMap { item in
                                item.kind == .framePreview || item.kind == .frameDownload ? item.slot : nil
                            })).sorted()
                            if !blockedSlots.isEmpty {
                                Text("room.waitingFallback").font(.footnote)
                                ForEach(blockedSlots, id: \.self) { slot in
                                    if project.slots.indices.contains(slot), project.slots[slot].shot != nil {
                                        Button("room.reshareBlurred \(slot + 1)") {
                                            prepare(project.slots[slot], in: project, index: slot)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Button("room.final") { perform { try await service.finish(snapshot, layout: project.design.layout, in: access) } }
                        .disabled(snapshot.admittedPreviews.isEmpty || !pending.isEmpty || busy)
                }
            }
            if snapshot.finalAvailable {
                Section("room.final") {
                    if let final { Image(uiImage: final).resizable().scaledToFit().frame(maxHeight: 450) }
                    Button("output.photos") { showingDownloads = true }
                    Button("output.postcard") { preparePostcard(from: access) }.disabled(busy)
                    if playback == nil {
                        if snapshot.filmAvailable == true || playbackFilm {
                            Toggle("media.roomIncludeFilm", isOn: $playbackFilm)
                        }
                        Button("room.makePlayback") { publishPlayback(from: access, film: playbackFilm) }
                            .disabled(busy || (playbackFilm && snapshot.filmAvailable != true))
                    }
                }
                externalOutput(snapshot, access: access)
                Section("media.capsule") {
                    if capsule != nil {
                        Text("media.groupCapsuleSealed")
                    } else {
                        DatePicker("media.unlock", selection: $capsuleUnlock,
                                   in: Date.now...Date.now.addingTimeInterval(364 * 86_400))
                        Text("media.capsuleRetention").font(.footnote)
                        if snapshot.filmAvailable == true { Toggle("media.roomIncludeFilm", isOn: $capsuleFilm) }
                        Toggle("media.hostTerms", isOn: $capsuleConsent)
                        Button("media.capsuleSeal") { publishCapsule(from: access, film: capsuleFilm && snapshot.filmAvailable == true) }
                            .disabled(busy || !capsuleConsent)
                    }
                }
            }
            if !snapshot.layers.isEmpty || !snapshot.admittedPreviews.isEmpty || snapshot.motion?.isEmpty == false {
                Section("room.outputPermissions") {
                    ForEach(snapshot.admittedPreviews.filter { $0.participants.contains(access.memberId) }) { preview in
                        Text("camera.slot \(preview.slot + 1)")
                        destinationControls([preview.subject], in: snapshot, access: access)
                    }
                    ForEach(snapshot.layers.filter { $0.author == access.memberId }) { layer in
                        if let text = layer.text { Text(verbatim: text) } else { Text("editor.layer") }
                        destinationControls([layer.version, layer.assetSubject].compactMap { $0 }, in: snapshot, access: access)
                    }
                    ForEach((snapshot.motion ?? []).filter { $0.muted != true && $0.participants.contains(access.memberId) }) { take in
                        Text(take.kind == "voice" ? "room.voiceFrame \(take.slot + 1)" : "room.motionFrame \(take.slot + 1)")
                        forPermission([take.subject], purpose: "playback", audience: "recipient",
                                      label: "room.allowPlayback", undo: "room.revokePlayback", in: snapshot, access: access)
                        forPermission([take.subject], purpose: "capsule", audience: "recipient",
                                      label: "room.allowCapsule", undo: "room.revokeCapsule", in: snapshot, access: access)
                    }
                    ForEach(snapshot.faceClaims.filter { $0.member == access.memberId && $0.look != "original" }, id: \.approvalSubject) { face in
                        if let subject = face.approvalSubject {
                            Text(LocalizedStringKey("look." + face.look))
                            forPermission([subject], purpose: "playback", audience: "recipient",
                                          label: "room.allowPlayback", undo: "room.revokePlayback", in: snapshot, access: access)
                            forPermission([subject], purpose: "capsule", audience: "recipient",
                                          label: "room.allowCapsule", undo: "room.revokeCapsule", in: snapshot, access: access)
                        }
                    }
                }
            }
            Button("room.close", role: .destructive) { showClose = true }
                .accessibilityIdentifier("room.close")
                .disabled(busy)
        }
    }

    private func stickerCueApproval(_ sound: SharedStickerSound, snapshot: RoomSnapshot, access: RoomAccess) -> some View {
        let lastSecond = snapshot.finalized ? max(0, (snapshot.admittedPreviews.count * 3750 - 1) / 1000) : 14
        let second = min(stickerCueSeconds[sound.subject, default: 0], lastSecond)
        let subject = sound.filmSubject(offsetMs: second * 1000)
        let approved = snapshot.stickerFilmCues?.contains { $0.subject == subject && $0.downloadApproved } == true
        return Group {
            Picker("room.stickerCueStart", selection: Binding(get: { second }, set: { stickerCueSeconds[sound.subject] = $0 })) {
                ForEach(0...lastSecond, id: \.self) { time in
                    Text("room.stickerCueAt \(time.formatted())").tag(time)
                }
            }.disabled(busy)
            Button("room.approveStickerCue") {
                perform {
                    try await service.consent(subject: subject, purpose: "download", audience: "room", granted: true, in: access)
                }
            }.disabled(busy || approved)
        }
    }

    private func hasStickerRetention(_ cue: RoomStickerFilmCue, purpose: String, in snapshot: RoomSnapshot) -> Bool {
        snapshot.approvals.contains { $0.member == cue.author && $0.subject == cue.subject && $0.purpose == purpose && $0.granted == 1 }
    }

    private func shareStickerSound(_ sound: StickerSound, from localID: UUID, project: UUID, layer: RoomLayer, access: RoomAccess) {
        perform {
            let bytes = try await Data(contentsOf: model.fileURL(sound.reference, project: project))
            guard model.project?.id == project, model.project?.mediaPlan?.stickerSounds[localID] == sound else {
                throw ProjectError.invalidManifest
            }
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            try await service.uploadStickerSound(bytes, digest: hash, layer: layer, in: access)
        }
    }

    private func playStickerSound(_ sound: SharedStickerSound, access: RoomAccess) {
        let request = UUID()
        stickerPlaybackRequest = request
        perform {
            let audio = try await service.stickerSound(sound, in: access)
            guard stickerPlaybackRequest == request, snapshot?.stickerSounds?.contains(sound) == true else { return }
            stickerPlayer?.stop()
            try AVAudioSession.sharedInstance().setCategory(.playback)
            let player = try AVAudioPlayer(data: audio)
            stickerPlayer = player
            playingSticker = sound.subject
            player.play()
        }
    }

    private func stopStickerSound() {
        stickerPlaybackRequest = nil
        stickerPlayer?.stop()
        stickerPlayer = nil
        playingSticker = nil
    }

    private func destinationControls(_ selected: [String], in snapshot: RoomSnapshot, access: RoomAccess) -> some View {
        VStack(alignment: .leading) {
            forPermission(selected, purpose: "playback", audience: "recipient", label: "room.allowPlayback",
                          undo: "room.revokePlayback", in: snapshot, access: access)
            forPermission(selected, purpose: "capsule", audience: "recipient", label: "room.allowCapsule",
                          undo: "room.revokeCapsule", in: snapshot, access: access)
            forPermission(selected, purpose: "external", audience: "public", label: "room.allowExternal",
                          undo: "room.revokeExternal", in: snapshot, access: access)
        }
    }

    private func forPermission(
        _ subjects: [String], purpose: String, audience: String, label: LocalizedStringKey, undo: LocalizedStringKey,
        in snapshot: RoomSnapshot, access: RoomAccess
    ) -> some View {
        let granted = subjects.allSatisfy { subject in
            snapshot.approvals.contains { $0.subject == subject && $0.purpose == purpose && $0.member == access.memberId && $0.granted == 1 }
        }
        return Button(granted ? undo : label) {
            perform {
                for subject in subjects {
                    try await service.consent(subject: subject, purpose: purpose, audience: audience, granted: !granted, in: access)
                }
            }
        }.disabled(busy)
    }

    private func hostedSection(_ record: HostedAccess) -> some View {
        Section("media.private") {
            Text("media.grantExpiry \(Date(timeIntervalSince1970: Double(record.expires)).formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote)
            if let playbackInvite {
                ShareLink(item: playbackInvite.url) { Label("media.shareLink", systemImage: "square.and.arrow.up") }
                Text("media.code \(playbackInvite.passcode)").textSelection(.enabled)
                Button("room.revoke", role: .destructive) {
                    perform {
                        try await hosting.revoke(playbackInvite, access: record)
                        HostedKeychain.deleteRecipients(for: record)
                        self.playbackInvite = nil
                    }
                }
            } else {
                Button("media.newRecipient") {
                    perform {
                        let grant = try await hosting.issue(record)
                        do {
                            try HostedKeychain.storeRecipients([grant], for: record)
                            playbackInvite = grant
                        } catch {
                            try? await hosting.revoke(grant, access: record)
                            throw error
                        }
                    }
                }
            }
            Button("album.delete", role: .destructive) {
                perform {
                    try await hosting.delete(record)
                    HostedKeychain.delete(projectID, kind: "groupPlayback")
                    HostedKeychain.deleteRecipients(for: record)
                    playback = nil
                    playbackInvite = nil
                }
            }
        }
    }

    private func publishPlayback(from room: RoomAccess, film: Bool) {
        perform {
            var record = try await hosting.create(kind: "playback", template: "playback", title: "Pirikura", cues: [], unlock: nil)
            do {
                let revision = try await hosting.importRoomStill(room, access: record, includeFilm: film)
                try await hosting.seal(revision, access: record)
                record.sourceRoomID = room.roomId
                try HostedKeychain.store(record, project: projectID, kind: "groupPlayback")
                playback = record
                playbackFilm = false
            } catch {
                try? await hosting.delete(record)
                throw error
            }
        }
    }

    private func preparePostcard(from room: RoomAccess) {
        perform {
            let jpeg = try await service.final(room)
            guard isCurrentRoom(room), let image = UIImage(data: jpeg) else { throw CameraFailure.invalidPhoto }
            var recipient: HostedRecipient?
            if let playback, playback.sourceRoomID == room.roomId, let playbackInvite,
               let record = try? await hosting.snapshot(playback), record.available,
               record.recipients?.contains(where: { $0.id == playbackInvite.id && $0.denied == 0 }) == true {
                recipient = playbackInvite
            }
            guard isCurrentRoom(room) else { return }
            final = image
            postcard = RoomPostcard(still: image, originalJPEG: jpeg, recipient: recipient)
        }
    }

    private func publishCapsule(from room: RoomAccess, film: Bool) {
        guard let project = model.project, project.id == projectID else { return }
        perform {
            let record = try await hosting.create(kind: "capsule", template: "groupCapsule", title: "Pirikura",
                                                  cues: project.capsulePoseCues(together: true), unlock: capsuleUnlock)
            do {
                let revision = try await hosting.importRoomStill(room, access: record, includeFilm: film)
                try await hosting.seal(revision, access: record)
                try HostedKeychain.store(record, project: projectID, kind: "capsule")
                capsule = record
            } catch {
                try? await hosting.delete(record)
                throw error
            }
        }
    }

    @ViewBuilder
    private func externalOutput(_ snapshot: RoomSnapshot, access: RoomAccess) -> some View {
        let movies = snapshot.externalFilms ?? []
        let canUseSound = snapshot.filmAvailable == true
        let canPrepare = snapshot.externalSilentFilmAvailable == true || canUseSound
        let includeSound = externalSound && canUseSound
        if snapshot.externalAvailable == true || canPrepare || !movies.isEmpty {
            Section("room.externalOutput") {
                Text("room.externalCopies").font(.footnote)
                if snapshot.externalAvailable == true {
                    Button("room.previewExternalStill") {
                        perform { final = UIImage(data: try await service.externalStill(access)) }
                    }.disabled(busy)
                    ShareLink(item: ExternalRoomStill(client: service, access: access), preview: SharePreview(Text("room.shareExternalStill"))) {
                        Label("room.shareExternalStill", systemImage: "square.and.arrow.up")
                    }.disabled(busy || offline)
                }
                if canPrepare {
                    if canUseSound { Toggle("room.externalSound", isOn: $externalSound).disabled(busy) }
                    if !movies.contains(where: { $0.includeSound == includeSound }) {
                        Button("room.prepareExternalFilm") {
                            perform {
                                try await service.prepareExternalFilm(revision: snapshot.revision, includeSound: includeSound, in: access)
                            }
                        }.disabled(busy || offline)
                    }
                }
                ForEach(movies) { movie in
                    externalFilmControls(movie, snapshot: snapshot, access: access)
                }
            }
        }
    }

    @ViewBuilder
    private func externalFilmControls(_ movie: RoomExternalFilm, snapshot: RoomSnapshot, access: RoomAccess) -> some View {
        Text(movie.includeSound ? "room.externalFilmWithSound" : "room.externalFilmSilent").font(.headline)
        let reviewed = externalPreview?.subject == movie.subject
        if let externalPreview, reviewed {
            VideoPlayer(player: externalPreview.player)
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .overlay {
                    if showShareSafeArea {
                        GeometryReader { area in
                            Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .padding(.horizontal, area.size.width * 0.08)
                                .padding(.top, area.size.height * 0.10)
                                .padding(.bottom, area.size.height * 0.18)
                        }.allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: 240)
                .accessibilityLabel(Text("media.filmPreview"))
            Toggle("room.externalFramingGuide", isOn: $showShareSafeArea)
        } else {
            Button("room.previewExternalFilm") {
                perform {
                    let bytes = try await service.externalFilm(movie.subject, review: true, in: access)
                    guard isCurrentRoom(access) else { return }
                    let file = try roomOutputFile(bytes, named: "Pirikura-Review.mp4")
                    clearExternalPreview()
                    externalPreview = (movie.subject, file, AVPlayer(url: file))
                }
            }.disabled(busy || offline)
        }
        let granted = snapshot.approvals.contains {
            $0.subject == movie.subject && $0.member == access.memberId && $0.purpose == "external" && $0.granted == 1
        }
        Button(granted ? "room.withdrawExternalFilm" : "room.approveExternalFilm") {
            perform {
                try await service.consent(subject: movie.subject, purpose: "external", audience: "public", granted: !granted, in: access)
            }
        }.disabled(busy || offline || (!reviewed && !granted))
        if movie.approved {
            ShareLink(item: ExternalRoomMovie(client: service, access: access, subject: movie.subject), preview: SharePreview(Text("room.shareExternalFilm"))) {
                Label("room.shareExternalFilm", systemImage: "square.and.arrow.up")
            }.disabled(busy || offline)
        } else if granted {
            Text("room.externalWaiting").font(.footnote)
        }
    }

    private func waitingText(_ item: PendingApproval) -> Text {
        switch item.kind {
        case .framePreview: Text("room.waits.preview \((item.slot ?? 0) + 1)")
        case .frameDownload: Text("room.waits.download \((item.slot ?? 0) + 1)")
        case .layer: Text("room.waits.layer")
        case .faceLook: Text("room.waits.look")
        }
    }

    private func clearExternalPreview() {
        guard let externalPreview else { return }
        externalPreview.player.replaceCurrentItem(with: nil)
        try? FileManager.default.removeItem(at: externalPreview.file.deletingLastPathComponent())
        self.externalPreview = nil
    }

    private func review(_ preview: PublishedPreview) -> some View {
        RoomPreviewReview(
            preview: preview, members: snapshot?.members.filter { ["host", "approved"].contains($0.status) } ?? [],
            busy: busy, notice: notice
        ) { preview, participants in
            guard let access else { return }
            perform {
                for member in participants {
                    try await service.localPreviewReview(subject: preview.hash, member: member, granted: true, in: access)
                }
                try await service.uploadPreview(preview.data, digest: preview.hash, slot: preview.index,
                                                participants: participants, regions: preview.regions, in: access)
                candidate = nil
            }
        }
    }

    private func prepare(_ slot: ShotSlot, in project: Project, index: Int) {
        guard let image = StripRenderer.frame(slot, in: project, media: model.media) else { return }
        let ratio = min(1, 1560 / max(image.size.width, image.size.height))
        let shape = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: shape, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: shape))
        }
        guard let data = resized.jpegData(compressionQuality: 0.75), data.count <= 2 * 1024 * 1024 else {
            notice = "error.export"
            return
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let faces = VNDetectFaceRectanglesRequest()
        var regions: [String: [Double]] = [:]
        if let pixels = resized.cgImage, (try? VNImageRequestHandler(cgImage: pixels).perform([faces])) != nil {
            for face in (faces.results ?? []).prefix(10) { // one region per person; rooms hold up to 10
                let bounds = face.boundingBox.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                if bounds.width > 0.001 && bounds.height > 0.001 {
                    let key = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                    regions[key] = [bounds.minX, 1 - bounds.maxY, bounds.width, bounds.height]
                }
            }
        }
        candidate = PublishedPreview(index: index, image: resized, data: data, hash: hash, regions: regions)
    }

    private func create() {
        perform {
            let presentation = model.project.map {
                RoomPresentation(theme: $0.design.theme, layout: $0.design.layout)
            }
            let room = try await service.create(name: createName, presentation: presentation)
            do { try RoomKeychain.save(room, project: projectID) }
            catch {
                try? await service.close(room)
                throw error
            }
            access = room
        }
    }

    private func presentationControls(_ snapshot: RoomSnapshot, project: Project, access: RoomAccess) -> some View {
        let current = snapshot.presentation ?? RoomPresentation(theme: project.design.theme, layout: project.design.layout)
        return Section("room.presentation") {
            Picker("editor.theme", selection: Binding(get: { current.theme }, set: { theme in
                let selection = RoomPresentation(theme: ThemeReference(theme: theme), layout: current.layout)
                perform { try await service.setPresentation(selection, revision: snapshot.revision, in: access) }
            })) {
                ForEach(Theme.allCases) { theme in
                    Text(LocalizedStringKey("theme." + theme.rawValue)).tag(theme)
                }
            }
            Picker("editor.layout", selection: Binding(get: { current.layout }, set: { layout in
                let theme = ThemeReference(theme: current.theme, version: current.version)
                let selection = RoomPresentation(theme: theme, layout: layout)
                perform { try await service.setPresentation(selection, revision: snapshot.revision, in: access) }
            })) {
                ForEach(Layout.allCases) { layout in
                    Text(LocalizedStringKey("layout." + layout.rawValue)).tag(layout)
                }
            }
        }.disabled(busy)
    }

    private func issueInvite(_ access: RoomAccess, copy: Bool) {
        perform {
            let invite = try await service.invite(access)
            do {
                guard isCurrentRoom(access) else { throw CancellationError() }
                invites = try RoomKeychain.updateInvites(for: access) { $0.append(invite) }
                if copy {
                    UIPasteboard.general.url = invite.url
                    notice = "room.inviteCopied"
                }
            } catch {
                try? await service.revoke(invite, in: access)
                throw error
            }
        }
    }

    /// Shares a fresh invite with everyone on the FaceTime call; friends with Pirikura join natively.
    private func startSharePlay(_ access: RoomAccess) {
        perform {
            let invite = try await service.invite(access)
            invites = try RoomKeychain.updateInvites(for: access) { $0.append(invite) }
            if await !SharePlayCoordinator.shared.start(invite: invite.url, roomName: String(localized: "shareplay.roomName")) {
                notice = "shareplay.unavailable"
            }
        }
    }

    private func close() {
        guard let access else { return }
        BoothLiveActivityController.end()
        perform {
            do { try await service.close(access) }
            catch let error as RoomFailure where error.status == 404 && error.code == "room_unavailable" {}
            endRoom(access)
        }
    }

    private func layerLabel(_ layer: Layer) -> LocalizedStringKey {
        switch layer.content {
        case let .text(value): "room.shareLayerText \(value)"
        case let .sticker(value): "room.shareLayerText \(value)"
        case .drawing: "room.shareDrawing"
        case .image, .spatial: "room.shareImage"
        }
    }

    private func share(_ layer: Layer, snapshot: RoomSnapshot, access: RoomAccess) {
        perform {
            let payload: RoomLayerPayload
            switch layer.content {
            case let .text(value):
                payload = RoomLayerPayload(kind: "text", layer: layer, text: String(value.prefix(200)))
            case let .drawing(points):
                payload = RoomLayerPayload(kind: "drawing", layer: layer, points: Array(points.prefix(512)).map { [$0.x, $0.y] })
            case let .sticker(value):
                if let symbol = ["★": "star", "♥": "heart", "✦": "sparkle", "✿": "flower"][value] {
                    payload = RoomLayerPayload(kind: "sticker", layer: layer, asset: symbol)
                } else {
                    payload = try await sharedImage(StripRenderer.stickerGlyph(value, color: layer.color),
                                                    layer: layer, access: access)
                }
            case let .image(reference):
                payload = try await sharedImage(reference, layer: layer, access: access)
            case let .spatial(preset):
                payload = try await sharedImage(preset.flattened, layer: layer, access: access)
            }
            let roomLayerID = layer.id.uuidString.lowercased()
            let edit = RoomEdit(layerId: roomLayerID, baseRevision: snapshot.revision, layer: payload)
            guard isCurrentRoom(access) else { return }
            do { queued = try outbox(access).enqueue(edit) }
            catch { notice = "error.draft"; return }
            await flush(access)
        }
    }

    private func sharedImage(_ reference: MediaReference, layer: Layer, access: RoomAccess) async throws -> RoomLayerPayload {
        guard let data = model.media[reference], let image = UIImage(data: data) else { throw CameraFailure.invalidPhoto }
        return try await sharedImage(image, layer: layer, access: access)
    }

    private func sharedImage(_ image: UIImage, layer: Layer, access: RoomAccess) async throws -> RoomLayerPayload {
        let ratio = min(1, 700 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let flattened = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let png = flattened.pngData(), png.count <= 2 * 1024 * 1024 else { throw CameraFailure.invalidPhoto }
        let hash = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        let stored = try await service.uploadLayerAsset(png, digest: hash, in: access)
        return RoomLayerPayload(kind: "asset", layer: layer, asset: stored.assetId)
    }

    private func flush(_ access: RoomAccess) async {
        guard isCurrentRoom(access), !sendingQueue else { return }
        sendingQueue = true
        defer { sendingQueue = false }
        let pending = outbox(access)
        restoreQueue(access)
        while isCurrentRoom(access), let edit = queued.first {
            do {
                try await service.putEdit(edit, in: access)
                guard isCurrentRoom(access) else { return }
                do { queued = try pending.acknowledge(edit.operationId) }
                catch { notice = "error.draft"; return }
            } catch let failure as RoomFailure where failure.status == 409 {
                if isCurrentRoom(access) { notice = "room.queueConflict" }
                return
            } catch { return }
        }
    }

    private func outbox(_ access: RoomAccess) -> RoomOutbox {
        let path = URL.applicationSupportDirectory.appendingPathComponent("Pirikura-Outbox", isDirectory: true)
            .appendingPathComponent(projectID.uuidString + "-" + access.roomId + ".json")
        return RoomOutbox(file: path)
    }

    private func restoreQueue(_ access: RoomAccess) {
        do {
            queued = try outbox(access).pending()
            outboxUnreadable = false
        } catch {
            queued = []
            outboxUnreadable = true
            notice = "error.draft"
        }
    }

    private func isCurrentRoom(_ room: RoomAccess) -> Bool {
        access?.roomId == room.roomId && RoomKeychain.load(projectID)?.roomId == room.roomId
    }

    private func endRoom(_ room: RoomAccess, unavailable: Bool = false) {
        guard access?.roomId == room.roomId else { return }
        if isCurrentRoom(room) { RoomKeychain.remove(projectID) }
        access = nil
        snapshot = nil
        invites = []
        RoomKeychain.removeInvites(for: room)
        candidate = nil
        postcard = nil
        final = nil
        clearExternalPreview()
        externalSound = false
        contactSheet = nil
        playbackFilm = false
        offline = false
        showRemote = false
        showingMotion = false
        showingAgent = false
        stopStickerSound()
        do {
            let pending = outbox(room)
            let lostEdits = (try? pending.pending().isEmpty) != true
            try pending.clear()
            if unavailable { notice = lostEdits ? "room.endedPending" : "room.ended" }
        } catch { notice = "error.draft" }
        queued = []
        outboxUnreadable = false
    }

    private func perform(_ job: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                try await job()
                if let access { await refresh(access) }
            } catch let error as RoomFailure where error.code == "approval_required" {
                notice = "room.approvalRequired"
            } catch let error as RoomFailure where error.code == "appearance_erased" {
                notice = "room.appearanceErased"
            } catch let error as RoomFailure where error.code == "preview_frame_conflict" {
                candidate = nil
                notice = "room.frameConflict"
                if let access { await refresh(access) }
            } catch let error as RoomFailure where error.code == "contact_sheet_changed" || error.code == "contact_sheet_unavailable" {
                contactSheet = nil
                notice = "remote.contactChanged"
                if let access { await refresh(access) }
            } catch { notice = "room.unavailable" }
        }
    }

    private func refresh(_ access: RoomAccess) async {
        let requestedInviteIDs = Set(invites.map(\.inviteId))
        do {
            let current = try await service.snapshot(access)
            lastSynced = .now
            if isCurrentRoom(access) {
                snapshot = current
                BoothLiveActivityController.update(roomName: String(localized: "shareplay.roomName"), snapshot: current)
                offline = false
                if let ids = current.activeInviteIds {
                    let expiredIDs = requestedInviteIDs.subtracting(ids)
                    if invites.contains(where: { expiredIDs.contains($0.inviteId) }) {
                        invites.removeAll { expiredIDs.contains($0.inviteId) }
                        do {
                            invites = try RoomKeychain.updateInvites(for: access) { $0.removeAll { expiredIDs.contains($0.inviteId) } }
                        } catch { notice = "room.invitesUnavailable" }
                    }
                }
            }
        } catch let error as RoomFailure where error.status == 404 && error.code == "room_unavailable" {
            endRoom(access, unavailable: true)
        } catch {
            if isCurrentRoom(access) { offline = true }
        }
    }

    private func qr(_ link: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        guard let result = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 9, y: 9)),
              let image = GPU.context.createCGImage(result, from: result.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

private func roomOutputFile(_ data: Data, named name: String) throws -> URL {
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent(name)
    do {
        try data.write(to: file, options: .atomic)
        return file
    } catch {
        try? FileManager.default.removeItem(at: directory)
        throw error
    }
}

private struct ExternalRoomStill: Transferable {
    let client: RoomClient
    let access: RoomAccess

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .jpeg) { item in
            let data = try await item.client.externalStill(item.access)
            return SentTransferredFile(try roomOutputFile(data, named: "Pirikura.jpg"))
        }
    }
}

private struct ExternalRoomMovie: Transferable {
    let client: RoomClient
    let access: RoomAccess
    let subject: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .mpeg4Movie) { item in
            let data = try await item.client.externalFilm(item.subject, in: item.access)
            return SentTransferredFile(try roomOutputFile(data, named: "Pirikura-Vertical.mp4"))
        }
    }
}

private struct PublishedPreview: Identifiable {
    let index: Int
    let image: UIImage
    let data: Data
    let hash: String
    let regions: [String: [Double]]
    var id: String { hash }

    /// Face regions in reading order (left to right, then top to bottom), numbered for the host.
    var orderedRegions: [(key: String, rect: [Double])] {
        regions.map { (key: $0.key, rect: $0.value) }
            .sorted { ($0.rect[0], $0.rect[1]) < ($1.rect[0], $1.rect[1]) }
    }

    /// A copy with the chosen people pixelated and blurred on this phone before anything is uploaded.
    /// Their regions are dropped, so the service never treats them as identifiable participants.
    func blurring(_ keys: Set<String>) -> PublishedPreview? {
        guard !keys.isEmpty else { return self }
        guard let source = image.cgImage,
              let rendered = FaceMask.blur(source, regions: keys.compactMap { regions[$0] }) else { return nil }
        let result = UIImage(cgImage: rendered)
        guard let data = result.jpegData(compressionQuality: 0.75), data.count <= 2 * 1024 * 1024 else { return nil }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return PublishedPreview(index: index, image: result, data: data, hash: hash,
                                regions: regions.filter { !keys.contains($0.key) })
    }
}

private struct RoomPreviewReview: View {
    let preview: PublishedPreview
    let members: [RoomMember]
    let busy: Bool
    let notice: LocalizedStringKey?
    let publish: (PublishedPreview, [RoomMember]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var consented: Set<String> = []
    @State private var blurred: Set<String> = []
    @State private var shown: PublishedPreview?
    @State private var complete = false
    @State private var maskFailed = false

    private var current: PublishedPreview { shown ?? preview }
    private var visibleFaces: Int { preview.regions.count - blurred.count }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Image(uiImage: current.image).resizable().scaledToFit()
                        .overlay { faceNumbers }
                        .accessibilityLabel(Text("room.preview"))
                    Text("room.reviewNotice")
                }
                if !preview.regions.isEmpty {
                    Section {
                        ForEach(Array(preview.orderedRegions.enumerated()), id: \.element.key) { index, face in
                            Toggle(isOn: Binding(get: { blurred.contains(face.key) }, set: { blur in
                                if blur { blurred.insert(face.key) } else { blurred.remove(face.key) }
                                remask()
                            })) {
                                Label { Text("room.blurPerson \(index + 1)") } icon: { Image(systemName: "eye.slash") }
                            }
                        }
                    } header: {
                        Text("room.facesInFrame \(preview.regions.count)")
                    } footer: { Text("room.blurHint") }
                }
                Section {
                    ForEach(members) { member in
                        Toggle(isOn: Binding(get: { consented.contains(member.id) }, set: { grant in
                            if grant { consented.insert(member.id) } else { consented.remove(member.id) }
                        })) { Text(verbatim: member.name) }
                    }
                    Toggle("room.allVisibleApproved", isOn: $complete)
                } header: { Text("room.whoAgreed") } footer: {
                    if consented.count < visibleFaces { Text("room.moreFacesThanApprovals \(visibleFaces)") }
                }
                Section {
                    Button("room.publish") { publish(current, members.filter { consented.contains($0.id) }) }
                        .disabled(!complete || busy || maskFailed || consented.count < visibleFaces)
                    Button("room.keepPrivate", role: .cancel) { dismiss() }
                    if maskFailed { Text("room.blurFailed").foregroundStyle(.red) }
                    if let notice { Text(notice) }
                } footer: { Text("room.keepPrivateHint") }
            }
            .navigationTitle("room.preview")
            .toolbar { Button("scan.cancel") { dismiss() } }
        }
    }

    /// Numbers drawn over each detected face so the host can match them to the list.
    private var faceNumbers: some View {
        GeometryReader { geometry in
            ForEach(Array(preview.orderedRegions.enumerated()), id: \.element.key) { index, face in
                let r = face.rect
                Text("\(index + 1)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .modifier(StudioPanel(cornerRadius: 999, tint: blurred.contains(face.key) ? Color.gray : Color.pirikuraFill))
                    .position(x: (r[0] + r[2] / 2) * geometry.size.width, y: max(10, r[1] * geometry.size.height - 10))
            }
        }
        .accessibilityHidden(true)
    }

    private func remask() {
        guard let masked = preview.blurring(blurred) else { maskFailed = true; return }
        maskFailed = false
        shown = blurred.isEmpty ? nil : masked
    }
}

@MainActor
enum RoomKeychain {
    static func load(_ project: UUID) -> RoomAccess? {
        try? read(RoomAccess.self, account: project.uuidString)
    }

    static func save(_ access: RoomAccess, project: UUID) throws {
        try write(access, account: project.uuidString)
    }

    static func remove(_ project: UUID) { SecItemDelete(identity(project.uuidString) as CFDictionary) }

    static func invites(for room: RoomAccess) throws -> [RoomInvite] {
        try read([RoomInvite].self, account: inviteAccount(room)) ?? []
    }

    static func updateInvites(for room: RoomAccess, _ change: (inout [RoomInvite]) -> Void) throws -> [RoomInvite] {
        var grants = try invites(for: room)
        change(&grants)
        try write(grants, account: inviteAccount(room))
        return grants
    }

    static func removeInvites(for room: RoomAccess) { SecItemDelete(identity(inviteAccount(room)) as CFDictionary) }

    private static func inviteAccount(_ room: RoomAccess) -> String { "invites:" + room.roomId }

    private static func read<Value: Decodable>(_ type: Value.Type, account: String) throws -> Value? {
        var query = identity(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return try JSONDecoder().decode(type, from: data)
    }

    private static func write<Value: Encodable>(_ value: Value, account: String) throws {
        let bytes = try JSONEncoder().encode(value)
        let query = identity(account)
        let values: [String: Any] = [kSecValueData as String: bytes]
        let update = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(update)) }
        var entry = query
        entry[kSecValueData as String] = bytes
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let code = SecItemAdd(entry as CFDictionary, nil)
        guard code == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(code)) }
    }

    private static func identity(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Pirikura Room Access", kSecAttrAccount as String: account]
    }
}
