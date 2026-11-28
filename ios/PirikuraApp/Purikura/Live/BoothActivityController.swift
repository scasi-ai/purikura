import ActivityKit
import Foundation

/// Live Activities for a live booth's shoot and for Take turns (boards: Live Activity): the next shot's countdown
/// and how many are taken, or "Your turn", on the Lock Screen and in the Dynamic Island.
@MainActor
enum PurikuraActivity {
    private static var current: Activity<BoothActivityAttributes>?

    static func update(name: String, phase: BoothActivityAttributes.ContentState.Phase, taken: Int, total: Int, nextShotAt: Date? = nil) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = BoothActivityAttributes.ContentState(phase: phase, nextShotAt: nextShotAt, shotsTaken: taken, waitingFor: 0, total: total)
        let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(15 * 60))
        if let current {
            Task { await current.update(content) }
        } else {
            current = try? Activity.request(attributes: BoothActivityAttributes(roomName: name), content: content)
        }
    }

    static func end() {
        guard let current else { return }
        Task { await current.end(nil, dismissalPolicy: .immediate) }
        self.current = nil
    }
}
