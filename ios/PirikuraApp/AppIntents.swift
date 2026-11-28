import AppIntents
import Observation
import SwiftUI

/// Hands Siri/Shortcuts requests to the app's shell, which routes them like the Booth screen's own buttons.
@MainActor @Observable
final class IntentRouter {
    static let shared = IntentRouter()
    enum Request: Equatable { case solo, together, album, join }
    var pending: Request?
}

struct StartSoloShootIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.solo"
    static let description = IntentDescription("intent.soloDescription")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.shared.pending = .solo
        return .result()
    }
}

struct StartTogetherShootIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.together"
    static let description = IntentDescription("intent.togetherDescription")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.shared.pending = .together
        return .result()
    }
}

struct OpenAlbumIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.album"
    static let description = IntentDescription("intent.albumDescription")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.shared.pending = .album
        return .result()
    }
}

struct JoinFriendsRoomIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.join"
    static let description = IntentDescription("intent.joinDescription")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.shared.pending = .join
        return .result()
    }
}

struct PirikuraShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartSoloShootIntent(),
                    phrases: ["Start a photo booth in \(.applicationName)", "Take booth photos with \(.applicationName)",
                              "Open the \(.applicationName) camera"],
                    shortTitle: "intent.soloShort", systemImageName: "camera.aperture")
        AppShortcut(intent: StartTogetherShootIntent(),
                    phrases: ["Shoot together in \(.applicationName)", "Start a group photo booth in \(.applicationName)"],
                    shortTitle: "intent.togetherShort", systemImageName: "person.2")
        AppShortcut(intent: OpenAlbumIntent(),
                    phrases: ["Open my \(.applicationName) album", "Show my \(.applicationName) strips"],
                    shortTitle: "intent.albumShort", systemImageName: "photo.stack")
        AppShortcut(intent: JoinFriendsRoomIntent(),
                    phrases: ["Join a friend's room in \(.applicationName)"],
                    shortTitle: "intent.joinShort", systemImageName: "qrcode.viewfinder")
    }
}
