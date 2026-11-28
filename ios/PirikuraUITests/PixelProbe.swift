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
