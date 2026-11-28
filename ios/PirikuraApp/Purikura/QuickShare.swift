import MessageUI
import SwiftUI
import UIKit

/// The reveal's quick-share row (owner decision): Instagram Story, LINE and Messages, each one tap, with the system
/// share sheet behind "More".
@MainActor
enum QuickShare {
    /// Instagram Stories' documented hand-off: the image goes on the pasteboard, then the Stories camera opens.
    /// It needs the Meta app ID (owner item); without it, or without Instagram, the caller falls back to the share sheet.
    static func instagramStory(_ image: UIImage) -> Bool {
        guard let appID = Bundle.main.object(forInfoDictionaryKey: "PirikuraMetaAppID") as? String, !appID.isEmpty,
              let url = URL(string: "instagram-stories://share?source_application=\(appID)"),
              UIApplication.shared.canOpenURL(url), let png = image.pngData() else { return false }
        UIPasteboard.general.setItems([["com.instagram.sharedSticker.backgroundImage": png]],
                                      options: [.expirationDate: Date.now.addingTimeInterval(300)])
        UIApplication.shared.open(url)
        return true
    }

    /// LINE has no public image hand-off: the sheet goes on the pasteboard and LINE opens to its chats, ready to paste.
    static func line(_ image: UIImage) -> Bool {
        guard let url = URL(string: "line://nv/chat"), UIApplication.shared.canOpenURL(url) else { return false }
        UIPasteboard.general.image = image
        UIApplication.shared.open(url)
        return true
    }

    /// LINE's documented text share link (used for booth invites).
    static func lineText(_ text: String) {
        var parts = URLComponents(string: "https://line.me/R/share")
        parts?.queryItems = [URLQueryItem(name: "text", value: text)]
        if let url = parts?.url { UIApplication.shared.open(url) }
    }

    static var canText: Bool { MFMessageComposeViewController.canSendText() && MFMessageComposeViewController.canSendAttachments() }
}

/// Messages with the sheet already attached.
struct MessageComposer: UIViewControllerRepresentable {
    var image: UIImage? = nil
    var body: String? = nil
    let done: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let composer = MFMessageComposeViewController()
        composer.messageComposeDelegate = context.coordinator
        composer.body = body
        if let data = image?.jpegData(compressionQuality: 0.9) {
            composer.addAttachmentData(data, typeIdentifier: "public.jpeg", filename: "pirikura.jpg")
        }
        return composer
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) { done() }
    }
}

/// The system share sheet, for fallbacks.
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Confetti for the big reveal (off under Reduce Motion).
struct Confetti: View {
    @Environment(\.themePack) private var theme
    private let pieces: [(x: Double, speed: Double, spin: Double, size: Double, hue: Int)] = (0..<90).map { _ in
        (Double.random(in: 0...1), Double.random(in: 0.25...0.6), Double.random(in: -4...4), Double.random(in: 6...12), Int.random(in: 0...3))
    }
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation) { context in
            Canvas { g, size in
                let t = context.date.timeIntervalSince(start)
                let colours = [theme.pop, theme.pop2, Color(hex: 0xFFD23F), .white]
                for p in pieces {
                    let y = -20 + t * p.speed * size.height
                    guard y < size.height + 20 else { continue }
                    let x = p.x * size.width + sin(t * 3 + p.x * 10) * 18
                    g.drawLayer { layer in
                        layer.translateBy(x: x, y: y)
                        layer.rotate(by: .radians(t * p.spin))
                        layer.fill(Path(CGRect(x: -p.size / 2, y: -p.size / 4, width: p.size, height: p.size / 2)), with: .color(colours[p.hue]))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea()
    }
}
