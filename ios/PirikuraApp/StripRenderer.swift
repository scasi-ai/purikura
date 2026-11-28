import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import PirikuraCore
import UIKit
import UniformTypeIdentifiers

enum StripRenderer {
    private static var ciContext: CIContext { GPU.context }

    static func render(
        _ project: Project, media: [MediaReference: Data], width: CGFloat = 1080,
        compare: Bool = false, drawing: [PirikuraCore.Point]? = nil
    ) -> UIImage {
        let size = CGSize(width: width, height: width / project.design.layout.aspectRatio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(project, size: size, media: media, context: context.cgContext, compare: compare, drawing: drawing)
        }
    }

    static func stickerArtwork(_ project: Project, media: [MediaReference: Data], size: CGSize) -> UIImage? {
        let sounding = project.design.layers.filter { project.mediaPlan?.stickerSounds[$0.id] != nil }
        return overlayArtwork(sounding, media: media, size: size)
    }

    static func overlayArtwork(_ layers: [Layer], media: [MediaReference: Data], size: CGSize) -> UIImage? {
        let ordered = layers.enumerated()
            .sorted { left, right in
                if left.element.transform.z == right.element.transform.z { return left.offset < right.offset }
                return left.element.transform.z < right.element.transform.z
            }
        guard !ordered.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            for item in ordered { drawLayer(item.element, size: size, media: media, context: context.cgContext) }
        }
    }

    static func postcardPDF(
        _ project: Project, media: [MediaReference: Data], playback: URL? = nil, edition: Int? = nil
    ) -> Data {
        var postcard = project
        postcard.design.layout = .postcard
        let size = PostcardLayout.pageSize
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { document in
            document.beginPage()
            draw(postcard, size: size, media: media, context: document.cgContext, compare: false, drawing: nil)
            if let edition { drawEdition(edition, size: size) }
            if let playback, let image = qr(playback) {
                let side = size.width * 0.2
                let box = CGRect(x: size.width * 0.72, y: size.height * 0.81, width: side, height: side)
                let paper = box.insetBy(dx: -4, dy: -4)
                document.cgContext.setFillColor(UIColor.white.cgColor)
                document.cgContext.fill(paper)
                document.cgContext.interpolationQuality = .none
                image.draw(in: box)
            }
        }
    }

    static func approvedPostcard(_ artwork: UIImage, playback: URL?) -> ApprovedPostcard? {
        let code = playback.flatMap(qr)
        guard playback == nil || code != nil,
              let layout = PostcardLayout(artworkSize: artwork.size, includesPlayback: code != nil) else { return nil }
        return ApprovedPostcard(artwork: artwork, code: code, layout: layout)
    }

    struct ApprovedPostcard {
        let artwork: UIImage
        let code: UIImage?
        let layout: PostcardLayout

        func pdf() -> Data {
            UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: PostcardLayout.pageSize)).pdfData { document in
                document.beginPage()
                draw(in: document.cgContext)
            }
        }

        func jpeg() -> Data? {
            let dpi: CGFloat = 300
            let output = NSMutableData()
            guard let image = preview(at: dpi).cgImage,
                  let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString,
                                                                    1, nil) else { return nil }
            let jfif = [kCGImagePropertyJFIFDensityUnit as String: 1,
                        kCGImagePropertyJFIFXDensity as String: Int(dpi), kCGImagePropertyJFIFYDensity as String: Int(dpi)]
            let settings: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: 0.95,
                                           kCGImagePropertyDPIWidth as String: dpi, kCGImagePropertyDPIHeight as String: dpi,
                                           kCGImagePropertyJFIFDictionary as String: jfif]
            CGImageDestinationAddImage(destination, image, settings as CFDictionary)
            return CGImageDestinationFinalize(destination) ? output as Data : nil
        }

        func preview(at dpi: CGFloat = 96) -> UIImage {
            let size = PostcardLayout.pixelSize(at: dpi)
            let page = PostcardLayout.pageSize
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
                renderer.cgContext.scaleBy(x: size.width / page.width, y: size.height / page.height)
                draw(in: renderer.cgContext)
            }
        }

        private func draw(in context: CGContext) {
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: PostcardLayout.pageSize))
            artwork.draw(in: layout.artworkFrame)
            if let code, let frame = layout.playbackFrame {
                context.interpolationQuality = .none
                code.draw(in: frame)
            }
        }
    }

    private static func drawEdition(_ edition: Int, size: CGSize) {
        let area = CGRect(x: size.width * 0.06, y: size.height * 0.81, width: size.width * 0.58, height: size.height * 0.15)
        let first = edition == 1
        let ink = color(first ? "#793854" : "#225265")
        color(first ? "#f6dce3" : "#dceef2").setFill()
        UIBezierPath(roundedRect: area, cornerRadius: 8).fill()
        ink.setStroke()
        let curve = UIBezierPath()
        curve.lineWidth = 2
        curve.lineCapStyle = .round
        if first {
            curve.move(to: CGPoint(x: area.minX + 16, y: area.midY + 13))
            curve.addQuadCurve(to: CGPoint(x: area.maxX - 18, y: area.midY - 9),
                               controlPoint: CGPoint(x: area.midX - 14, y: area.midY - 15))
        } else {
            curve.move(to: CGPoint(x: area.minX + 18, y: area.midY - 9))
            curve.addQuadCurve(to: CGPoint(x: area.maxX - 16, y: area.midY + 13),
                               controlPoint: CGPoint(x: area.midX + 14, y: area.midY - 15))
        }
        curve.stroke()
        let label = "\(edition.formatted(.number)) / \(2.formatted(.number))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: ink]
        let width = label.size(withAttributes: attributes).width
        label.draw(at: CGPoint(x: area.midX - width / 2, y: area.maxY - 19), withAttributes: attributes)
    }

    private static func qr(_ url: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "Q"
        guard let scaled = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let bitmap = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: bitmap)
    }

    static func frame(
        _ slot: ShotSlot, in project: Project, media: [MediaReference: Data], compare: Bool = false
    ) -> UIImage? {
        guard let shot = slot.shot, let data = media[shot.image], let source = UIImage(data: data) else { return nil }
        let ratio = min(1, 2160 / max(source.size.width, source.size.height))
        let normalizedFormat = UIGraphicsImageRendererFormat()
        normalizedFormat.scale = 1
        let size = CGSize(width: source.size.width * ratio, height: source.size.height * ratio)
        let normalized = UIGraphicsImageRenderer(size: size, format: normalizedFormat).image { canvas in
            if shot.mirrored {
                canvas.cgContext.translateBy(x: size.width, y: 0)
                canvas.cgContext.scaleBy(x: -1, y: 1)
            }
            source.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let pixels = normalized.cgImage else { return normalized }
        let recipe = project.recipe(for: slot.id)
        let crop = compare ? NormalizedRect.full : recipe.crop
        let cropRect = CGRect(
            x: Double(pixels.width) * crop.x, y: Double(pixels.height) * crop.y,
            width: Double(pixels.width) * crop.width, height: Double(pixels.height) * crop.height
        )
        guard var cropped = pixels.cropping(to: cropRect) else { return normalized }
        if !compare, let amount = project.design.retouch, amount > 0 {
            cropped = FaceRetouch.apply(cropped, amount: amount)
        }
        if compare || recipe.look.isIdentity { return UIImage(cgImage: cropped) }
        let image = CIImage(cgImage: cropped)
        let result = BoothFilters.apply(recipe.look, to: image)
        return ciContext.createCGImage(result, from: image.extent).map { UIImage(cgImage: $0) } ?? UIImage(cgImage: cropped)
    }

    private static func draw(
        _ project: Project, size: CGSize, media: [MediaReference: Data], context: CGContext,
        compare: Bool, drawing: [PirikuraCore.Point]?
    ) {
        let palette = colors(project.design.theme.theme)
        context.setFillColor(palette.paper.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        let boxes = project.design.layout.slots.map {
            CGRect(x: $0.x * size.width, y: $0.y * size.height, width: $0.width * size.width, height: $0.height * size.height)
        }
        let trim = frameTrim(project.design.theme)
        for box in boxes {
            for (offset, ink) in zip([CGFloat(6), 3], trim) {
                let pad = size.width * offset / 720
                context.setFillColor(ink.cgColor)
                context.fill(box.insetBy(dx: -pad, dy: -pad))
            }
            context.setFillColor(palette.empty.cgColor)
            context.fill(box)
        }
        let layers = compare ? [] : project.design.layers.enumerated().sorted {
            $0.element.transform.z == $1.element.transform.z ? $0.offset < $1.offset : $0.element.transform.z < $1.element.transform.z
        }.map(\.element)
        for layer in layers where layer.transform.z < 0 { drawLayer(layer, size: size, media: media, context: context) }
        for (slot, box) in zip(project.slots, boxes) {
            guard let image = frame(slot, in: project, media: media, compare: compare) else { continue }
            let scale = max(box.width / image.size.width, box.height / image.size.height)
            let width = image.size.width * scale
            let height = image.size.height * scale
            context.saveGState()
            context.clip(to: box)
            image.draw(in: CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height))
            context.restoreGState()
        }
        for layer in layers where layer.transform.z >= 0 { drawLayer(layer, size: size, media: media, context: context) }
        if let drawing, drawing.count > 1 {
            drawLayer(Layer(content: .drawing(drawing)), size: size, media: media, context: context)
        }
    }

    private static func drawLayer(_ layer: Layer, size: CGSize, media: [MediaReference: Data], context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: size.width * layer.transform.position.x, y: size.height * layer.transform.position.y)
        context.rotate(by: layer.transform.rotation * .pi / 180)
        context.scaleBy(x: layer.transform.scale, y: layer.transform.scale)
        let ink = color(layer.color)
        switch layer.content {
        case let .text(text):
            drawStyledText(text, style: layer.textStyle, size: size, ink: ink, context: context)
        case let .sticker(symbol):
            if layer.stickerEffect == .none {
                drawText(symbol, font: .systemFont(ofSize: size.width * 0.1), ink: ink)
            } else {
                let finished = StickerEffects.render(stickerGlyph(symbol, color: layer.color), effect: layer.stickerEffect)
                let side = size.width * 0.18 * finished.size.width / 360
                finished.draw(in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
            }
        case let .drawing(points):
            guard let first = points.first else { return }
            func location(_ point: PirikuraCore.Point) -> CGPoint {
                CGPoint(x: (point.x - 0.5) * size.width, y: (point.y - 0.5) * size.height)
            }
            let pen = layer.penStyle
            let width = size.width * [0.005, 0.009, 0.016][pen.size - 1]
            func trace() {
                context.move(to: location(first))
                for point in points.dropFirst() { context.addLine(to: location(point)) }
            }
            context.setLineCap(pen.kind == .highlighter ? .butt : .round)
            context.setLineJoin(.round)
            switch pen.kind {
            case .marker:
                context.setStrokeColor(ink.cgColor)
                context.setLineWidth(width)
                trace(); context.strokePath()
            case .highlighter:
                context.setStrokeColor(ink.withAlphaComponent(0.42).cgColor)
                context.setLineWidth(width * 2.4)
                trace(); context.strokePath()
            case .neon:
                context.saveGState()
                context.setShadow(offset: .zero, blur: width * 2.2, color: ink.cgColor)
                context.setStrokeColor(ink.cgColor)
                context.setLineWidth(width * 1.6)
                trace(); context.strokePath()
                context.restoreGState()
                context.setStrokeColor(UIColor.white.withAlphaComponent(0.92).cgColor)
                context.setLineWidth(width * 0.55)
                trace(); context.strokePath()
            }
        case let .image(reference):
            drawImage(reference, category: layer.category, size: size, media: media, effect: layer.stickerEffect)
        case let .spatial(preset):
            drawImage(preset.flattened, category: layer.category, size: size, media: media, effect: layer.stickerEffect)
        }
    }

    private static func drawImage(
        _ reference: MediaReference, category: Layer.Category, size: CGSize, media: [MediaReference: Data],
        effect: StickerEffect = .none
    ) {
        guard let data = media[reference], let decoded = UIImage(data: data) else { return }
        // Scale from the art itself, so a finish only adds its border around a sticker of the same size.
        let scale = if category == .background {
            max(size.width / decoded.size.width, size.height / decoded.size.height)
        } else {
            size.width * 0.18 / max(decoded.size.width, decoded.size.height)
        }
        let image = category == .background ? decoded : StickerEffects.render(decoded, effect: effect)
        let width = image.size.width * scale
        let height = image.size.height * scale
        image.draw(in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
    }

    private static func drawStyledText(_ value: String, style: TextStyle, size: CGSize, ink: UIColor, context: CGContext) {
        let base = size.width * 0.047
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        func attributed(_ font: UIFont, _ color: UIColor, stroke: (UIColor, CGFloat)? = nil) -> NSAttributedString {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            if let stroke { attributes[.strokeColor] = stroke.0; attributes[.strokeWidth] = stroke.1 }
            return NSAttributedString(string: value, attributes: attributes)
        }
        func place(_ text: NSAttributedString) -> CGRect {
            let measured = text.size()
            return CGRect(x: -measured.width / 2, y: -measured.height / 2, width: measured.width, height: measured.height)
        }
        switch style {
        case .plain:
            drawText(value, font: .systemFont(ofSize: base), ink: ink)
        case .bubble:
            let font = UIFont.systemFont(ofSize: base, weight: .bold)
            let text = attributed(font, ink)
            let box = place(text).insetBy(dx: -base * 0.7, dy: -base * 0.4)
            let bubble = UIBezierPath(roundedRect: box, cornerRadius: box.height / 2)
            UIColor.white.setFill(); bubble.fill()
            ink.setStroke(); bubble.lineWidth = base * 0.08; bubble.stroke()
            text.draw(in: place(text))
        case .outline:
            let font = UIFont.systemFont(ofSize: base * 1.15, weight: .heavy)
            let outline = attributed(font, .white, stroke: (.white, 14))
            outline.draw(in: place(outline))
            let fill = attributed(font, ink)
            fill.draw(in: place(fill))
        case .neon:
            let font = UIFont.systemFont(ofSize: base * 1.1, weight: .semibold)
            context.saveGState()
            context.setShadow(offset: .zero, blur: base * 0.6, color: ink.cgColor)
            let glow = attributed(font, .white, stroke: (ink, -4))
            glow.draw(in: place(glow))
            context.restoreGState()
        case .stamp:
            let font = UIFont.monospacedSystemFont(ofSize: base * 0.9, weight: .bold)
            let text = attributed(font, ink)
            context.saveGState()
            context.rotate(by: -6 * .pi / 180)
            let box = place(text).insetBy(dx: -base * 0.45, dy: -base * 0.3)
            let frame = UIBezierPath(roundedRect: box, cornerRadius: base * 0.18)
            ink.setStroke(); frame.lineWidth = base * 0.1; frame.stroke()
            text.draw(in: place(text))
            context.restoreGState()
        }
    }

    private static func drawText(_ value: String, font: UIFont, ink: UIColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let text = NSAttributedString(
            string: value, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph]
        )
        let size = text.size()
        text.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
    }

    static func colors(_ theme: Theme) -> (paper: UIColor, empty: UIColor) {
        switch theme {
        case .booth: (color("#f4ebe4"), color("#e6d8d6"))
        case .christmas: (color("#204638"), color("#cc9d81"))
        case .winter: (color("#dbeaf4"), color("#bfb8d6"))
        case .newYear: (color("#fbedd5"), color("#e6a995"))
        }
    }

    static func frameTrim(_ pack: ThemeReference) -> [UIColor] {
        guard pack.version == 2 else { return [] }
        switch pack.theme {
        case .booth: return []
        case .christmas: return [color("#a14849"), color("#efc77b")]
        case .winter: return [color("#7f9cc4"), color("#f7f5fa")]
        case .newYear: return [color("#af4533"), color("#d49e50")]
        }
    }

    static func stickerGlyph(_ value: String, color ink: String) -> UIImage {
        let size = CGSize(width: 360, height: 360)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let glyph = NSAttributedString(string: value, attributes: [
                .font: UIFont.systemFont(ofSize: 200),
                .foregroundColor: color(ink),
            ])
            let bounds = glyph.size()
            glyph.draw(at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2))
        }
    }

    static func color(_ hex: String) -> UIColor {
        let rgb = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x784363
        return UIColor(
            red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1
        )
    }
}

/// Finds faces on the device with Vision and applies the optional retouch only inside them.
enum FaceRetouch {
    static func apply(_ image: CGImage, amount: Double) -> CGImage {
        let request = VNDetectFaceRectanglesRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return image }
        let regions = (request.results ?? []).prefix(10).map { face -> [Double] in
            let box = face.boundingBox
            return [box.minX, 1 - box.maxY, box.width, box.height]
        }
        return FaceMask.retouch(image, regions: Array(regions), amount: amount) ?? image
    }
}
