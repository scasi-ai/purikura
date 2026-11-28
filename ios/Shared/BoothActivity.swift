import ActivityKit
import Foundation

/// The Live Activity for a group shoot: the co-shoot countdown and who still needs to approve, on the
/// Lock Screen and in the Dynamic Island. Shared by the app (which starts it) and the widget extension (which draws it).
struct BoothActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable { case countdown, shooting, waiting, ready, decorating, yourTurn }
        var phase: Phase
        /// When the next timed shot fires (co-shoot countdown).
        var nextShotAt: Date?
        var shotsTaken: Int
        /// People who still need to approve frames before the strip can be finished.
        var waitingFor: Int
        /// How many shots the session takes (6–8; older builds assumed 4).
        var total: Int?
    }

    var roomName: String
}

/// App Group shared by the app and its extensions (Messages stickers).
enum PirikuraAppGroup {
    static let identifier = "group.com.mediaglyphics.pirikura"
    static var container: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) }
    static var stickers: URL? { container?.appendingPathComponent("Stickers", isDirectory: true) }
}
