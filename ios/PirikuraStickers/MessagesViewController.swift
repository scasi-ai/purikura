import Messages
import UIKit

/// Pirikura stickers in Messages: scanned objects, Genmoji-style creations and decorations saved by the app
/// into the shared App Group folder. Peel and drop them onto any message bubble.
final class MessagesViewController: MSMessagesAppViewController, MSStickerBrowserViewDataSource {
    private var stickers: [MSSticker] = []
    private lazy var browser = MSStickerBrowserViewController(stickerSize: .regular)
    private let empty = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        browser.stickerBrowserView.dataSource = self
        addChild(browser)
        browser.view.frame = view.bounds
        browser.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(browser.view)
        browser.didMove(toParent: self)
        empty.text = NSLocalizedString("No Pirikura stickers yet. Scan an object or make a sticker in Pirikura.", comment: "")
        empty.numberOfLines = 0
        empty.textAlignment = .center
        empty.textColor = .secondaryLabel
        empty.frame = view.bounds.insetBy(dx: 24, dy: 24)
        empty.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(empty)
    }

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        reload()
    }

    private func reload() {
        let folder = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: "group.com.mediaglyphics.pirikura")?
            .appendingPathComponent("Stickers", isDirectory: true)
        let files = (folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey]) } ?? [])
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return left > right
            }
        stickers = files.compactMap { try? MSSticker(contentsOfFileURL: $0, localizedDescription: "Pirikura sticker") }
        empty.isHidden = !stickers.isEmpty
        browser.stickerBrowserView.reloadData()
    }

    func numberOfStickers(in stickerBrowserView: MSStickerBrowserView) -> Int { stickers.count }

    func stickerBrowserView(_ stickerBrowserView: MSStickerBrowserView, stickerAt index: Int) -> MSSticker { stickers[index] }
}
