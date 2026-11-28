import SwiftUI
import UIKit

/// Illustrated scenes for Draw a World Around Us. Drawn on the phone, kept to the edges so faces stay clear,
/// and placed under the group's own doodles.
enum WorldScene: String, CaseIterable, Identifiable {
    case doodles, nightSky, underSea, paperCity
    var id: String { rawValue }

    func render(size: CGSize) -> UIImage? {
        guard self != .doodles else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            var random = SeededRandom(seed: rawValue.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 })
            let w = size.width, h = size.height
            switch self {
            case .nightSky:
                let band = CGRect(x: 0, y: 0, width: w, height: h * 0.2)
                cg.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [UIColor(red: 0.1, green: 0.1, blue: 0.3, alpha: 0.85).cgColor,
                                                                             UIColor(red: 0.2, green: 0.15, blue: 0.4, alpha: 0).cgColor] as CFArray,
                                                 locations: [0, 1])!, start: band.origin, end: CGPoint(x: 0, y: band.maxY), options: [])
                UIColor(red: 1, green: 0.95, blue: 0.75, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: w * 0.78, y: h * 0.03, width: w * 0.12, height: w * 0.12)).fill()
                for _ in 0..<60 {
                    let edge = random.next() < 0.5
                    let x = edge ? random.next() * w * 0.16 + (random.next() < 0.5 ? 0 : w * 0.84) : random.next() * w
                    let y = edge ? random.next() * h : random.next() * h * 0.18
                    let r = 2 + random.next() * 5
                    UIColor.white.withAlphaComponent(0.6 + random.next() * 0.4).setFill()
                    star(at: CGPoint(x: x, y: y), radius: r).fill()
                }
            case .underSea:
                let band = CGRect(x: 0, y: h * 0.82, width: w, height: h * 0.18)
                cg.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [UIColor(red: 0.2, green: 0.6, blue: 0.85, alpha: 0).cgColor,
                                                                             UIColor(red: 0.05, green: 0.35, blue: 0.6, alpha: 0.85).cgColor] as CFArray,
                                                 locations: [0, 1])!, start: CGPoint(x: 0, y: band.minY), end: CGPoint(x: 0, y: band.maxY), options: [])
                for _ in 0..<45 {
                    let x = random.next() < 0.5 ? random.next() * w * 0.15 : w - random.next() * w * 0.15
                    let y = random.next() * h
                    let r = 6 + random.next() * 22
                    UIColor.white.withAlphaComponent(0.7).setStroke()
                    let bubble = UIBezierPath(ovalIn: CGRect(x: x, y: y, width: r, height: r))
                    bubble.lineWidth = 2.5
                    bubble.stroke()
                }
                UIColor(red: 0.3, green: 0.75, blue: 0.5, alpha: 0.9).setStroke()
                for base in stride(from: w * 0.04, to: w, by: w * 0.14) {
                    let weed = UIBezierPath()
                    weed.move(to: CGPoint(x: base, y: h))
                    weed.addCurve(to: CGPoint(x: base + w * 0.02, y: h * 0.86),
                                  controlPoint1: CGPoint(x: base + w * 0.05, y: h * 0.95), controlPoint2: CGPoint(x: base - w * 0.04, y: h * 0.9))
                    weed.lineWidth = 7
                    weed.lineCapStyle = .round
                    weed.stroke()
                }
            case .paperCity:
                let colors = [UIColor(red: 0.98, green: 0.84, blue: 0.86, alpha: 0.95), UIColor(red: 0.86, green: 0.9, blue: 0.98, alpha: 0.95),
                              UIColor(red: 0.99, green: 0.93, blue: 0.78, alpha: 0.95)]
                var x: CGFloat = 0
                while x < w {
                    let width = w * (0.08 + random.next() * 0.1)
                    let height = h * (0.08 + random.next() * 0.1)
                    let block = UIBezierPath(roundedRect: CGRect(x: x, y: h - height, width: width, height: height), cornerRadius: 6)
                    colors[Int(random.next() * 3) % 3].setFill()
                    block.fill()
                    UIColor(white: 0.2, alpha: 0.5).setStroke()
                    block.lineWidth = 3
                    block.setLineDash([10, 6], count: 2, phase: 0)
                    block.stroke()
                    UIColor(white: 1, alpha: 0.9).setFill()
                    for row in 0..<3 {
                        UIBezierPath(rect: CGRect(x: x + width * 0.25, y: h - height + height * (0.2 + CGFloat(row) * 0.25),
                                                  width: width * 0.18, height: height * 0.12)).fill()
                    }
                    x += width + w * 0.01
                }
                UIColor(white: 1, alpha: 0.85).setFill()
                for cloud in [CGPoint(x: w * 0.1, y: h * 0.06), CGPoint(x: w * 0.72, y: h * 0.1)] {
                    for (dx, r) in [(0.0, 0.05), (0.05, 0.065), (0.11, 0.045)] {
                        UIBezierPath(ovalIn: CGRect(x: cloud.x + w * dx, y: cloud.y - w * r / 2, width: w * r * 1.6, height: w * r)).fill()
                    }
                }
            case .doodles:
                break
            }
        }
    }

    private func star(at center: CGPoint, radius: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4 - .pi / 2
            let length = index.isMultiple(of: 2) ? radius : radius * 0.38
            let point = CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        return path
    }

    /// Puts the scene under the doodle overlay.
    static func compose(_ scene: UIImage?, under overlay: UIImage?, size: CGSize) -> UIImage? {
        guard let scene else { return overlay }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            scene.draw(in: CGRect(origin: .zero, size: size))
            overlay?.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// Deterministic randomness so a scene looks the same every time it renders.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) % 10_000) / 10_000
    }
}
