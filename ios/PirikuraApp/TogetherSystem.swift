import ActivityKit
import Foundation
import GroupActivities
import Observation
import PirikuraCore
#if canImport(LockedCameraCapture)
import LockedCameraCapture
#endif

// MARK: SharePlay

/// Shoot together over FaceTime: the host shares the room's invite as a SharePlay activity, and friends with
/// Pirikura join it natively (the same scan-free native guest join, prefilled).
struct BoothTogetherActivity: GroupActivity {
    static let activityIdentifier = "com.mediaglyphics.pirikura.together"
    let invite: URL
    let roomName: String

    var metadata: GroupActivityMetadata {
        var metadata = GroupActivityMetadata()
        metadata.title = roomName
        metadata.subtitle = String(localized: "shareplay.subtitle")
        metadata.type = .generic
        metadata.fallbackURL = invite // FaceTime participants without Pirikura open the browser join
        return metadata
    }
}

@MainActor @Observable
final class SharePlayCoordinator {
    static let shared = SharePlayCoordinator()
    /// An invite received over SharePlay, waiting for the person to join.
    var incoming: URL?
    private var listening = false
    let observer = GroupStateObserver()

    var canStart: Bool { observer.isEligibleForGroupSession }

    func listen() {
        guard !listening else { return }
        listening = true
        Task {
            for await session in BoothTogetherActivity.sessions() {
                session.join()
                incoming = session.activity.invite
            }
        }
    }

    /// Starts SharePlay for a room invite. Returns false when there's no FaceTime call or the person declines.
    func start(invite: URL, roomName: String) async -> Bool {
        let activity = BoothTogetherActivity(invite: invite, roomName: roomName)
        switch await activity.prepareForActivation() {
        case .activationPreferred:
            return (try? await activity.activate()) ?? false
        default:
            return false
        }
    }
}

// MARK: Live Activity

/// The group shoot on the Lock Screen and in the Dynamic Island while the host's phone is down.
@MainActor
enum BoothLiveActivityController {
    private static var current: Activity<BoothActivityAttributes>?

    static func update(roomName: String, snapshot: RoomSnapshot) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if snapshot.finalized { end(); return }
        let waiting = FinalApprovals.waitingMembers(in: snapshot).count
        let shots = Set(snapshot.admittedPreviews.map(\.slot)).count
        var next: Date?
        if let remote = snapshot.remote {
            let ahead = Double(remote.firstShotAt - remote.serverTime) / 1000
            if ahead > 0 { next = Date.now.addingTimeInterval(ahead) }
        }
        let phase: BoothActivityAttributes.ContentState.Phase =
            next != nil ? .countdown : (snapshot.remote != nil && shots < 4 ? .shooting : (waiting > 0 ? .waiting : .ready))
        let state = BoothActivityAttributes.ContentState(phase: phase, nextShotAt: next, shotsTaken: shots, waitingFor: waiting)
        let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(30 * 60))
        if let current {
            Task { await current.update(content) }
        } else if snapshot.remote != nil || shots > 0 {
            current = try? Activity.request(attributes: BoothActivityAttributes(roomName: roomName), content: content)
        }
    }

    static func end() {
        guard let finished = current else { return }
        current = nil
        Task { await finished.end(nil, dismissalPolicy: .immediate) }
    }
}

// MARK: Lock Screen captures

/// Photos taken with the Pirikura control on the Lock Screen (iOS 18), waiting in their capture sessions.
enum LockedCaptures {
    /// The JPEGs from every finished locked session, removing the sessions afterwards.
    static func collect() async -> [Data] {
        #if canImport(LockedCameraCapture)
        if #available(iOS 18.0, *) {
            var photos: [Data] = []
            for folder in LockedCameraCaptureManager.shared.sessionContentURLs {
                let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension.lowercased() == "jpg" {
                    if let data = try? Data(contentsOf: file) { photos.append(data) }
                }
                try? await LockedCameraCaptureManager.shared.invalidateSessionContent(at: folder)
            }
            return photos
        }
        #endif
        return []
    }
}
