import CryptoKit
import PhotosUI
import PirikuraCore
import SwiftUI

struct RemoteShootView: View {
    let access: RoomAccess
    let initial: RemoteRound
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var camera = CameraController()
    @State private var frames: [Int: Take] = [:]
    @State private var countdown: Int?
    @State private var optIn = false
    @State private var slot = 0
    @State private var picker: PhotosPickerItem?
    @State private var work: Task<Void, Never>?
    @State private var notice: LocalizedStringKey?
    @State private var editing: Int?
    @State private var isSending = false
    private let service = RoomClient(origin: PirikuraEndpoint.origin)

    private struct Take {
        let data: Data
        let time: Int64?
        var uncertainty: Int64? = nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("remote.optInDetails")
                    if let ready = initial.ready {
                        Label {
                            ready.isEmpty ? Text("remote.readyNone") : Text("remote.ready \(ready.joined(separator: ", "))")
                        } icon: { Image(systemName: "person.2.badge.gearshape") }
                            .font(.subheadline)
                    }
                    if !optIn { Button("remote.join") { join() }.buttonStyle(.pirikuraGlassProminent) }
                    if optIn {
                        if let frame = camera.preview {
                            Image(decorative: frame, scale: 1).resizable().scaledToFit().frame(maxHeight: 330)
                                .accessibilityLabel(Text("media.framePreview"))
                        }
                        if let countdown { Text("camera.countdown \(countdown)").font(.title).fontWeight(.semibold) }
                        Button("remote.enableCamera") { timedShoot() }.disabled(work != nil)
                        Picker("camera.frame", selection: $slot) {
                            ForEach(0..<4) { index in Text("camera.slot \(index + 1)").tag(index) }
                        }
                        PhotosPicker("remote.stillFallback", selection: $picker, matching: .images)
                        ForEach(frames.keys.sorted(), id: \.self) { index in
                            if let take = frames[index], let image = UIImage(data: take.data) {
                                VStack(alignment: .leading) {
                                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 170)
                                        .accessibilityLabel(Text("camera.slot \(index + 1)"))
                                    HStack {
                                        Button { editing = index } label: { Label("frameStudio.edit", systemImage: "wand.and.stars") }
                                            .buttonStyle(.pirikuraGlass)
                                            .accessibilityIdentifier("remote.edit.\(index)")
                                        Button("remote.approveFrame \(index + 1)") { send(take, index) }.disabled(isSending)
                                    }
                                }
                            }
                        }
                    }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                }.padding()
            }
            .navigationTitle("remote.title")
            .toolbar { Button("common.done") { dismiss() } }
            .onAppear { optIn = initial.optedIn }
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let index = editing, let take = frames[index] {
                    FrameStudioView(photo: take.data) { baked in
                        frames[index] = Take(data: baked, time: take.time, uncertainty: take.uncertainty)
                    }
                }
            }
            .onDisappear { work?.cancel(); camera.stop() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { work?.cancel(); camera.stop() }
            }
            .onChange(of: picker) { _, item in
                guard let item else { return }
                let index = slot
                Task {
                    if let bytes = try? await item.loadTransferable(type: Data.self), let jpeg = derivative(bytes) {
                        frames[index] = Take(data: jpeg, time: nil)
                    } else { notice = "error.import" }
                    picker = nil
                }
            }
        }
    }

    private func join() {
        Task {
            do {
                try await service.setRemoteParticipation(true, round: initial, access: access)
                optIn = true
            } catch { notice = "room.unavailable" }
        }
    }

    private func timedShoot() {
        work = Task {
            defer { self.work = nil; countdown = nil; camera.stop() }
            do {
                camera.matchInterface()
                await camera.start()
                guard camera.isReady else { notice = "remote.stillFallback"; return }
                let before = CameraController.clockMilliseconds
                let view = try await service.snapshot(access)
                let after = CameraController.clockMilliseconds
                guard let round = view.remote, round.roundId == initial.roundId else { throw CameraFailure.unavailable }
                let offset = Double(round.serverTime) - (before + after) / 2
                let uncertainty = Int64(ceil((after - before) / 2 + 1))
                for index in 0..<4 {
                    let target = Double(round.firstShotAt + round.interval * Int64(index))
                    let current = CameraController.clockMilliseconds + offset
                    if current >= target { continue }
                    while true {
                        let wait = target - (CameraController.clockMilliseconds + offset)
                        if wait <= 0 { break }
                        countdown = min(15, Int(ceil(wait / 1000)))
                        try await Task.sleep(for: .milliseconds(min(160, max(1, Int(wait)))))
                    }
                    countdown = nil
                    let photo = try await camera.captureTimed()
                    try Task.checkCancellation()
                    if let jpeg = derivative(photo.data) {
                        let time = photo.hostMilliseconds.map { Int64(($0 + offset).rounded()) }
                        frames[index] = Take(data: jpeg, time: time, uncertainty: time == nil ? nil : uncertainty)
                    }
                }
                if frames.isEmpty { notice = "remote.stillFallback" }
            } catch is CancellationError {
            } catch { notice = "remote.stillFallback" }
        }
    }

    private func send(_ take: Take, _ index: Int) {
        isSending = true
        Task {
            defer { isSending = false }
            do {
                let hash = SHA256.hash(data: take.data).map { String(format: "%02x", $0) }.joined()
                try await service.sendRemoteFrame(take.data, digest: hash, slot: index, captured: take.time,
                                                  uncertainty: take.uncertainty, round: initial, access: access)
                frames.removeValue(forKey: index)
            } catch { notice = "room.unavailable" }
        }
    }

    private func derivative(_ bytes: Data) -> Data? {
        guard let image = UIImage(data: bytes) else { return nil }
        let scale = min(1, 1500 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.82) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
