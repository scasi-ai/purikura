import XCTest

/// Measures what's actually on screen, so tests can prove a filter or sticker changed the rendered strip.
enum PixelProbe {
    /// A 48×48 RGBA sample of an element's on-screen pixels.
    static func sample(_ element: XCUIElement, side: Int = 48) -> [UInt8] {
        let screen = XCUIScreen.main.screenshot().image
        let scale = screen.scale
        let frame = element.frame
        guard let full = screen.cgImage,
              let crop = full.cropping(to: CGRect(x: frame.minX * scale, y: frame.minY * scale,
                                                  width: frame.width * scale, height: frame.height * scale)) else { return [] }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels
    }

    /// The share of pixels, at full resolution, that visibly differ between two screenshots inside `area` (fractions
    /// of the screen). Finds small edits that a mean over a coarse sample would average away.
    static func changedFraction(_ a: CGImage, _ b: CGImage, in area: CGRect, threshold: Int = 8) -> Double {
        func pixels(_ image: CGImage) -> [UInt8] {
            let rect = CGRect(x: area.minX * CGFloat(image.width), y: area.minY * CGFloat(image.height),
                              width: area.width * CGFloat(image.width), height: area.height * CGFloat(image.height)).integral
            guard let crop = image.cropping(to: rect) else { return [] }
            var bytes = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(data: buffer.baseAddress, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            }
            return bytes
        }
        let x = pixels(a), y = pixels(b)
        guard x.count == y.count, !x.isEmpty else { return .nan }
        var changed = 0
        for index in stride(from: 0, to: x.count, by: 4)
        where (0..<3).contains(where: { abs(Int(x[index + $0]) - Int(y[index + $0])) > threshold }) { changed += 1 }
        return Double(changed) / Double(x.count / 4)
    }

    /// Mean HSV saturation, 0 (gray) to 1.
    static func saturation(_ pixels: [UInt8]) -> Double {
        guard pixels.count >= 4 else { return -1 }
        var total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[index]), g = Double(pixels[index + 1]), b = Double(pixels[index + 2])
            let high = max(r, g, b), low = min(r, g, b)
            total += high == 0 ? 0 : (high - low) / high
        }
        return total / Double(pixels.count / 4)
    }

    /// Mean absolute RGB difference, 0 (identical) to 1.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var total = 0
        for index in a.indices where index % 4 != 3 { total += abs(Int(a[index]) - Int(b[index])) }
        return Double(total) / Double(a.count / 4 * 3) / 255
    }
}
