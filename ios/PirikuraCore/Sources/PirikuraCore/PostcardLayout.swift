import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct PostcardLayout: Sendable {
    private static let pointsPerMillimeter = 72.0 / 25.4
    public static let pageSize = CGSize(width: 100 * pointsPerMillimeter, height: 148 * pointsPerMillimeter)

    public let artworkFrame: CGRect
    public let playbackFrame: CGRect?

    public init?(artworkSize: CGSize, includesPlayback: Bool) {
        guard artworkSize.width.isFinite, artworkSize.height.isFinite,
              artworkSize.width > 0, artworkSize.height > 0 else { return nil }
        let margin = 4 * Self.pointsPerMillimeter
        let safeArea = CGRect(origin: .zero, size: Self.pageSize).insetBy(dx: margin, dy: margin)
        var available = safeArea
        if includesPlayback {
            let side = 24 * Self.pointsPerMillimeter
            playbackFrame = CGRect(x: safeArea.midX - side / 2, y: safeArea.maxY - side, width: side, height: side)
            available.size.height -= side + margin
        } else {
            playbackFrame = nil
        }
        let ratio = min(available.width / artworkSize.width, available.height / artworkSize.height)
        let width = artworkSize.width * ratio
        let height = artworkSize.height * ratio
        artworkFrame = CGRect(x: available.midX - width / 2, y: available.midY - height / 2, width: width, height: height)
    }

    public static func pixelSize(at dpi: CGFloat) -> CGSize {
        CGSize(width: (pageSize.width * dpi / 72).rounded(), height: (pageSize.height * dpi / 72).rounded())
    }
}
