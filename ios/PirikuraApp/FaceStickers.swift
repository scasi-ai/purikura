import CoreImage
import PirikuraCore
import UIKit
import Vision

/// Purikura-style stickers that follow faces: Vision face landmarks place them on the eyes, cheeks or head,
/// tilted with the face. Live in the camera preview, and as ordinary sticker layers on the photos.
enum FaceStickerSet: String, CaseIterable, Identifiable, Sendable {
    case glasses, bunny, crown, blush, hearts, cat, sparkle, topHat, ribbon, bear
    var id: String { rawValue }

    /// Face-tracked 3D props (boards §7.3+): things worn on the head or face. The rest are face effects.
    var isProp: Bool { [FaceStickerSet.crown, .glasses, .topHat, .ribbon, .cat, .bear].contains(self) }

    fileprivate enum Anchor { case eyes, eachEye, cheeks, head }

    /// Glyph, where it goes, its width relative to the distance between the eyes, and a nudge along the face's up axis.
    fileprivate var parts: [(glyph: String, anchor: Anchor, width: CGFloat, lift: CGFloat)] {
        switch self {
        case .glasses: [("🕶️", .eyes, 2.3, 0)]
        case .bunny: [("🐰", .head, 2.2, 0.35)]
        case .crown: [("👑", .head, 1.9, 0.2)]
        case .blush: [("🌸", .cheeks, 0.75, 0)]
        case .hearts: [("💖", .eachEye, 0.8, 0)]
        case .cat: [("🐱", .head, 1.6, 0.4), ("🐾", .cheeks, 0.55, 0)]
        case .sparkle: [("✨", .eachEye, 0.55, 0.12), ("✨", .cheeks, 0.4, 0.2)]
        case .topHat: [("🎩", .head, 2.0, 0.45)]
        case .ribbon: [("🎀", .head, 1.3, 0.55)]
        case .bear: [("🐻", .head, 1.7, 0.42)]
        }
    }
}

enum FaceStickers {
    /// One placed glyph in normalized image coordinates (origin bottom-left, like Vision and Core Image).
    struct Placement: Equatable {
        let glyph: String
        let center: CGPoint
        let width: CGFloat
        let angle: CGFloat
    }

    static func placements(_ set: FaceStickerSet, in image: CIImage) -> [Placement] {
        let origin = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(ciImage: origin, options: [.ciContext: GPU.context]).perform([request])) != nil else { return [] }
        let size = image.extent.size
        var placed: [Placement] = []
        for face in (request.results ?? []).prefix(10) {
            guard let left = face.landmarks?.leftEye?.pointsInImage(imageSize: size),
                  let right = face.landmarks?.rightEye?.pointsInImage(imageSize: size), !left.isEmpty, !right.isEmpty else { continue }
            func mean(_ points: [CGPoint]) -> CGPoint {
                CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count), y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
            }
            // Vision's "left eye" is the subject's left; order by x so the vector runs across the picture.
            let (a, b) = [mean(left), mean(right)].sorted { $0.x < $1.x }.pair
            let across = CGVector(dx: b.x - a.x, dy: b.y - a.y)
            let distance = max(1, hypot(across.dx, across.dy))
            let angle = atan2(across.dy, across.dx)
            let up = CGVector(dx: -across.dy / distance, dy: across.dx / distance)
            let eyes = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let box = face.boundingBox
            let faceHeight = box.height * size.height
            func at(_ point: CGPoint, lift: CGFloat) -> CGPoint {
                CGPoint(x: (point.x + up.dx * lift * faceHeight) / size.width, y: (point.y + up.dy * lift * faceHeight) / size.height)
            }
            for part in set.parts {
                let width = part.width * distance / size.width
                switch part.anchor {
                case .eyes:
                    placed.append(Placement(glyph: part.glyph, center: at(eyes, lift: part.lift), width: width, angle: angle))
                case .eachEye:
                    for eye in [a, b] { placed.append(Placement(glyph: part.glyph, center: at(eye, lift: part.lift), width: width, angle: angle)) }
                case .head:
                    placed.append(Placement(glyph: part.glyph, center: at(eyes, lift: 0.55 + part.lift), width: width, angle: angle))
                case .cheeks:
                    for (eye, side) in [(a, -1.0), (b, 1.0)] {
                        let cheek = CGPoint(x: eye.x - up.dx * distance * 0.55 + across.dx / distance * side * distance * 0.12,
                                            y: eye.y - up.dy * distance * 0.55 + across.dy / distance * side * distance * 0.12)
                        placed.append(Placement(glyph: part.glyph, center: at(cheek, lift: part.lift), width: width, angle: angle))
                    }
                }
            }
        }
        return placed
    }

    // MARK: Live preview

    private static let glyphLock = NSLock()
    nonisolated(unsafe) private static var glyphCache: [String: CIImage] = [:]

    private static func glyph(_ value: String) -> CIImage? {
        glyphLock.lock()
        defer { glyphLock.unlock() }
        if let cached = glyphCache[value] { return cached }
        let rendered = StripRenderer.stickerGlyph(value, color: "#000000")
        guard let pixels = rendered.cgImage else { return nil }
        let image = CIImage(cgImage: pixels)
        glyphCache[value] = image
        return image
    }

    /// Composites the set's glyphs onto a preview frame at each detected face.
    static func overlayLive(_ set: FaceStickerSet, on frame: CIImage) -> CIImage {
        var output = frame
        for item in placements(set, in: frame) {
            guard let art = glyph(item.glyph) else { continue }
            // The glyph art is 360 px with the emoji about 240 px wide in the middle.
            let scale = item.width * frame.extent.width / (art.extent.width * 0.67)
            let center = CGPoint(x: frame.extent.minX + item.center.x * frame.extent.width,
                                 y: frame.extent.minY + item.center.y * frame.extent.height)
            let transform = CGAffineTransform(translationX: -art.extent.midX, y: -art.extent.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(rotationAngle: item.angle))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            output = art.transformed(by: transform).composited(over: output)
        }
        return output.cropped(to: frame.extent)
    }

    // MARK: Photos → layers

    /// Sticker layers for every face in one frame of the strip, positioned in strip coordinates.
    static func layers(_ set: FaceStickerSet, slotIndex: Int, in project: Project, frame: CGImage) -> [Layer] {
        let image = CIImage(cgImage: frame)
        let strip = CGSize(width: 1000, height: 1000 / project.design.layout.aspectRatio)
        let slot = project.design.layout.slots[slotIndex]
        let box = CGRect(x: slot.x * strip.width, y: slot.y * strip.height, width: slot.width * strip.width, height: slot.height * strip.height)
        let size = CGSize(width: frame.width, height: frame.height)
        let scale = max(box.width / size.width, box.height / size.height)
        let origin = CGPoint(x: box.midX - size.width * scale / 2, y: box.midY - size.height * scale / 2)
        return placements(set, in: image).compactMap { item in
            // Image coordinates are bottom-left; the strip is top-left.
            let point = CGPoint(x: origin.x + item.center.x * size.width * scale, y: origin.y + (1 - item.center.y) * size.height * scale)
            guard box.contains(point) else { return nil }
            let widthOnStrip = item.width * size.width * scale
            var layer = Layer(category: .sticker, content: .sticker(item.glyph))
            layer.transform.position = PirikuraCore.Point(x: point.x / strip.width, y: point.y / strip.height)
            // A sticker glyph is drawn at 10% of the strip width and is about 1.15 em wide.
            layer.transform.scale = min(5, max(0.1, widthOnStrip / (strip.width * 0.1 * 1.15)))
            layer.transform.rotation = -item.angle * 180 / .pi
            layer.transform.z = 2
            return layer
        }
    }
}

private extension Array where Element == CGPoint {
    var pair: (CGPoint, CGPoint) { (self[0], self[1]) }
}

/// After each shot: did someone blink, or is the frame soft? Shown on the "Your four" review so people can retake.
enum ShotQuality {
    enum Warning: String, Sendable { case eyesClosed, lowQuality }

    static func check(_ data: Data) -> Warning? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let scale = min(1, 1400 / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let origin = small.transformed(by: CGAffineTransform(translationX: -small.extent.minX, y: -small.extent.minY))
        let landmarks = VNDetectFaceLandmarksRequest()
        let quality = VNDetectFaceCaptureQualityRequest()
        guard (try? VNImageRequestHandler(ciImage: origin, options: [.ciContext: GPU.context]).perform([landmarks, quality])) != nil else { return nil }
        for face in landmarks.results ?? [] {
            for eye in [face.landmarks?.leftEye, face.landmarks?.rightEye].compactMap({ $0 }) where eye.pointCount >= 6 {
                let points = eye.normalizedPoints
                let width = (points.map(\.x).max() ?? 0) - (points.map(\.x).min() ?? 0)
                let height = (points.map(\.y).max() ?? 0) - (points.map(\.y).min() ?? 0)
                if width > 0, height / width < 0.16 { return .eyesClosed }
            }
        }
        let scores = (quality.results ?? []).compactMap(\.faceCaptureQuality)
        if let worst = scores.min(), worst < 0.2 { return .lowQuality }
        return nil
    }
}
