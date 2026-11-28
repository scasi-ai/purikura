import AppIntents
import Foundation

/// Opens Pirikura's camera from the Lock Screen, Control Center or the Action button (iOS 18 camera capture intent).
/// Compiled into the app, the widget extension (for the control) and the capture extension.
@available(iOS 18.0, *)
struct OpenBoothCaptureIntent: CameraCaptureIntent {
    struct Context: Codable, Sendable {}
    typealias AppContext = Context

    static let title: LocalizedStringResource = "Pirikura booth"
    static let description = IntentDescription("Opens the Pirikura photo booth camera.")

    @MainActor
    func perform() async throws -> some IntentResult { .result() }
}
