import PirikuraCore
import UIKit
import UserNotifications

/// Push for rings, Take turns turns and feed posts (docs/identity-circles.md §5). Pushes carry only an event type and
/// ids, never names or codes. Needs the Push Notifications capability and the service's APNs key, which the owner adds;
/// until then registration simply fails and the app keeps polling when it's open.
final class PushDelegate: NSObject, UIApplicationDelegate {
    static var credential: (() async throws -> DeviceCredential)?

    /// Taps on ring, approval, Take turns and post notifications open the right screen.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = PushTaps.shared
        return true
    }

    /// Asked when someone first joins a circle or starts Take turns (owner decision), never at launch.
    static func ask() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { await MainActor.run { UIApplication.shared.registerForRemoteNotifications() } }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task {
            guard let make = Self.credential, let credential = try? await make() else { return }
            #if DEBUG
            let sandbox = true
            #else
            let sandbox = false
            #endif
            try? await SocialClient(credential: credential, origin: PirikuraEndpoint.origin).registerPush(token: token, sandbox: sandbox)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}
}

/// Notification taps (docs/identity-circles.md §5): the payload carries only a type and ids, which `AppLinks` turns
/// into a screen for PurikuraRoot to open. While the app is open, the notification still shows as a banner.
final class PushTaps: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = PushTaps()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let target = response.actionIdentifier == UNNotificationDismissActionIdentifier
            ? nil : AppLinks.target(fromPush: response.notification.request.content.userInfo)
        Task { @MainActor in
            if let target { AppLinks.shared.pending = target }
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
