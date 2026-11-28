import Foundation
import Observation
import PirikuraCore

/// Where an invite link or a notification tap wants to go. PurikuraRoot picks it up and opens the right flow; links
/// and taps can arrive before the root is on screen (a cold launch), so they wait here.
@Observable @MainActor
final class AppLinks {
    static let shared = AppLinks()

    enum Target: Equatable, Sendable {
        case invite(InviteLink)
        /// A circle rang a live booth; join it.
        case ring(id: String?, circle: String?)
        /// Someone asked me to approve a sheet, or my request settled.
        case approval
        /// Take turns: started with my circle, my turn, everyone's in, decorate, or ended.
        case turn(id: String?)
        /// A new post in one of my circles.
        case post(circle: String?)
    }

    var pending: Target?

    /// Reads a push payload (docs/identity-circles.md §5): `{"pirikura": {"type": "ring", "circle": "…", "ring": "…"}}`.
    /// It carries ids only. Unknown types open nothing.
    nonisolated static func target(fromPush userInfo: [AnyHashable: Any]) -> Target? {
        guard let body = userInfo["pirikura"] as? [String: Any], let type = body["type"] as? String else { return nil }
        let circle = body["circle"] as? String
        switch type {
        case "ring": return .ring(id: body["ring"] as? String, circle: circle)
        case "approval": return .approval
        case "turn_started", "your_turn", "everyone_in", "decorate", "turn_ended": return .turn(id: body["turn"] as? String)
        case "post": return .post(circle: circle)
        default: return nil
        }
    }
}
