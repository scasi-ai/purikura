import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Saves stickers made in Pirikura (scans, Apple Intelligence and Genmoji creations) to the shared App Group
/// folder that the Messages sticker extension reads. Messages accepts stickers up to 500 KB.
enum StickerShelf {
    static func save(_ png: Data, name: String = UUID().uuidString) {
        guard let folder = PirikuraAppGroup.stickers else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let fitted = fit(png) else { return }
        try? fitted.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
        trim(folder, keep: 120)
    }

    /// Scales the sticker down until the PNG is under 500 KB (Messages' limit), keeping transparency.
    private static func fit(_ png: Data) -> Data? {
        guard var image = UIImage(data: png) else { return nil }
        var data = png
        var side = max(image.size.width, image.size.height)
        while data.count > 490_000, side > 120 {
            side *= 0.8
            let scale = side / max(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            image = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let next = image.pngData() else { return nil }
            data = next
        }
        return data.count <= 500_000 ? data : nil
    }

    private static func trim(_ folder: URL, keep: Int) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(keep) { try? FileManager.default.removeItem(at: file) }
    }
}
