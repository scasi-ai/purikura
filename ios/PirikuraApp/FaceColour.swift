import CoreGraphics
import CoreImage
import Vision

/// Hair colours for the live hair-colour effect.
enum HairShade: String, CaseIterable, Identifiable, Sendable {
    case pink, lavender, blue, mint, blonde, cherry
    var id: String { rawValue }

    var rgb: (Double, Double, Double) {
        switch self {
        case .pink: (1, 0.45, 0.72)
        case .lavender: (0.72, 0.55, 1)
        case .blue: (0.35, 0.62, 1)
        case .mint: (0.4, 0.95, 0.78)
        case .blonde: (1, 0.86, 0.5)
        case .cherry: (0.92, 0.18, 0.3)
        }
    }
}

/// Face paint and hair colour (boards "AI face effects (live)": Paint, Hair). Painted on this phone, following
/// each face; friends only receive the finished cut-out.
struct FaceColours: Equatable, Sendable {
    var paint = false
    var hair: HairShade?
    var isOn: Bool { paint || hair != nil }
}

enum FaceColourFX {
    /// One face in pixel coordinates of the image (origin at the image's own origin, y up like Core Image).
    struct Face {
        let eyes: CGPoint
        let left: CGPoint
        let right: CGPoint
        let distance: CGFloat
        let up: CGVector
        let angle: CGFloat
    }

    static func faces(in image: CIImage) -> [Face] {
        let origin = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(ciImage: origin, options: [.ciContext: GPU.context]).perform([request])) != nil else { return [] }
        let size = image.extent.size
        return (request.results ?? []).prefix(10).compactMap { face in
            guard let l = face.landmarks?.leftEye?.pointsInImage(imageSize: size),
                  let r = face.landmarks?.rightEye?.pointsInImage(imageSize: size), !l.isEmpty, !r.isEmpty else { return nil }
            func mean(_ points: [CGPoint]) -> CGPoint {
                CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count), y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
            }
            let sorted = [mean(l), mean(r)].sorted { $0.x < $1.x }
            let a = CGPoint(x: sorted[0].x + image.extent.minX, y: sorted[0].y + image.extent.minY)
            let b = CGPoint(x: sorted[1].x + image.extent.minX, y: sorted[1].y + image.extent.minY)
            let across = CGVector(dx: b.x - a.x, dy: b.y - a.y)
            let distance = max(1, hypot(across.dx, across.dy))
            return Face(eyes: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), left: a, right: b, distance: distance,
                        up: CGVector(dx: -across.dy / distance, dy: across.dx / distance), angle: atan2(across.dy, across.dx))
        }
    }

    /// Paint and hair colour on a frame or a still. `person` is the person matte (needed for hair).
    static func apply(_ image: CIImage, _ colours: FaceColours, person: CIImage?) -> CIImage {
        guard colours.isOn else { return image }
        let found = faces(in: image)
        guard !found.isEmpty else { return image }
        var out = image
        if let shade = colours.hair, let person {
            out = tint(out, shade, mask: hairMask(person, faces: found, extent: image.extent))
        }
        if colours.paint { out = paint(out, faces: found) }
        return out.cropped(to: image.extent)
    }

    // MARK: Hair

    /// The person matte, kept above the chin and near the head, with the face itself cut out.
    static func hairMask(_ person: CIImage, faces: [Face], extent: CGRect) -> CIImage {
        var combined: CIImage?
        for face in faces {
            let d = face.distance
            let chinLow = CGPoint(x: face.eyes.x - face.up.dx * d * 1.25, y: face.eyes.y - face.up.dy * d * 1.25)
            let chinHigh = CGPoint(x: face.eyes.x - face.up.dx * d * 0.85, y: face.eyes.y - face.up.dy * d * 0.85)
            let above = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(cgPoint: chinLow), "inputPoint1": CIVector(cgPoint: chinHigh),
                "inputColor0": CIColor.black, "inputColor1": CIColor.white,
            ])?.outputImage
            let head = CGPoint(x: face.eyes.x + face.up.dx * d * 0.4, y: face.eyes.y + face.up.dy * d * 0.4)
            let near = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(cgPoint: head), "inputRadius0": d * 2.2, "inputRadius1": d * 3,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])?.outputImage
            // The face: an upright oval from the brows to the chin, softly edged.
            let centre = CGPoint(x: face.eyes.x - face.up.dx * d * 0.35, y: face.eyes.y - face.up.dy * d * 0.35)
            let oval = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: 0, y: 0), "inputRadius0": d * 0.8, "inputRadius1": d * 1.05,
                "inputColor0": CIColor.black, "inputColor1": CIColor.white,
            ])?.outputImage?.transformed(by: CGAffineTransform(scaleX: 0.9, y: 1.3)
                .concatenating(CGAffineTransform(rotationAngle: face.angle))
                .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y)))
            guard let above, let near, let oval else { continue }
            let mask = person
                .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: above.cropped(to: extent)])
                .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: near.cropped(to: extent)])
                .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: oval.cropped(to: extent)])
            combined = combined.map { mask.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? mask
        }
        return (combined ?? CIImage(color: .black)).cropped(to: extent)
    }

    static func tint(_ image: CIImage, _ shade: HairShade, mask: CIImage) -> CIImage {
        let (r, g, b) = shade.rgb
        let dyed = image
            .applyingFilter("CIColorMonochrome", parameters: [kCIInputColorKey: CIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b)), kCIInputIntensityKey: 1])
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.05, kCIInputSaturationKey: 1.25])
        // About three quarters strength, so the hair's own light and shine still show.
        let strength = mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.75, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.75, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.75, w: 0),
        ])
        return dyed.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: strength])
            .cropped(to: image.extent)
    }

    // MARK: Paint

    /// Three bright stripes, like face paint at a festival, drawn once.
    static let paintStamp: CIImage? = {
        let side = 240
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colours: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.37, 0.64), (1, 0.82, 0.25), (0.24, 0.78, 0.94)]
        context.translateBy(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
        context.rotate(by: -0.35)
        for (index, colour) in colours.enumerated() {
            let y = CGFloat(index - 1) * 46
            let stripe = CGPath(roundedRect: CGRect(x: -100, y: y - 17, width: 200, height: 34), cornerWidth: 17, cornerHeight: 17, transform: nil)
            context.addPath(stripe)
            context.setFillColor(red: colour.0, green: colour.1, blue: colour.2, alpha: 0.82)
            context.fillPath()
        }
        return context.makeImage().map { CIImage(cgImage: $0) }
    }()

    static func paint(_ image: CIImage, faces: [Face]) -> CIImage {
        guard let stamp = paintStamp else { return image }
        var out = image
        for face in faces {
            let d = face.distance
            let across = CGVector(dx: (face.right.x - face.left.x) / d, dy: (face.right.y - face.left.y) / d)
            for (eye, side) in [(face.left, -1.0), (face.right, 1.0)] {
                let cheek = CGPoint(x: eye.x - face.up.dx * d * 0.6 + across.dx * side * d * 0.15,
                                    y: eye.y - face.up.dy * d * 0.6 + across.dy * side * d * 0.15)
                let scale = d * 0.6 / stamp.extent.width
                let mirror: CGFloat = side < 0 ? -1 : 1
                let placed = stamp.transformed(by: CGAffineTransform(translationX: -stamp.extent.midX, y: -stamp.extent.midY)
                    .concatenating(CGAffineTransform(scaleX: scale * mirror, y: scale))
                    .concatenating(CGAffineTransform(rotationAngle: face.angle))
                    .concatenating(CGAffineTransform(translationX: cheek.x, y: cheek.y)))
                out = placed.composited(over: out)
            }
        }
        return out
    }
}
