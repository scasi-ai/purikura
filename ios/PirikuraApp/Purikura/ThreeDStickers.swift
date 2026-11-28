import CoreImage
import PirikuraCore
import SceneKit
import SwiftUI
import UIKit
import Vision

// 3D stickers (boards 7.4e): a theme pack built from SceneKit geometry on the phone, plus your own Object Capture
// scans. A 3D sticker is `.model3D(ref)` in the document; it is drawn by rendering the model offscreen with its
// orientation (and, when asked, the photo's light), so the canvas, the exported shots and the sheet all match.
//
// Refs: "pack:<shape>:<theme>" for the theme pack (the theme is baked in so every phone draws the same colours) and
// "scan:<file name>" for a scan saved as "<file name>.usdz" in the shared stickers folder.

/// The theme 3D pack. Every model is original procedural geometry (no third-party assets, section 10).
enum ThreeDPack: String, CaseIterable, Identifiable {
    case heart, star, bow, crown, cake, sakura, donut, gem
    var id: String { rawValue }

    var title: LocalizedStringKey { LocalizedStringKey("pk.threeD.shape." + rawValue) }

    func ref(_ theme: ThemePack) -> String { "pack:\(rawValue):\(theme.rawValue)" }
}

/// What a `.model3D` ref points at. Puffed-up stickers: "art:<pack>:<key>:<theme>" (a drawn sticker, the same on
/// every phone), "glyph:<emoji>" (an emoji drawn by the system font) and "puff:<image ref>" (any stored sticker
/// picture: Genmoji, cut-outs, finished stickers).
enum ThreeDRef {
    case pack(ThreeDPack, ThemePack)
    case scan(String)
    case art(StickerArt.Pack, String, ThemePack)
    case glyph(String)
    case puff(String)
    case pino(Pino3D.Pose)
    case bear(Bear3D.Pose)
    case pet(Pet3D.Species, Pet3D.Pose, Pet3D.Coat)

    init?(_ ref: String) {
        guard let colon = ref.firstIndex(of: ":") else { return nil }
        let kind = ref[..<colon], rest = String(ref[ref.index(after: colon)...])
        let parts = rest.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch kind {
        case "pack":
            guard parts.count == 2, let shape = ThreeDPack(rawValue: parts[0]) else { return nil }
            self = .pack(shape, ThemePack(rawValue: parts[1]) ?? .kawaii)
        case "scan":
            guard !rest.isEmpty, !rest.contains("/"), !rest.contains("..") else { return nil }
            self = .scan(rest)
        case "art":
            guard parts.count == 3, let pack = StickerArt.Pack(rawValue: parts[0]), pack.ops(parts[1]) != nil else { return nil }
            self = .art(pack, parts[1], ThemePack(rawValue: parts[2]) ?? .kawaii)
        case "glyph":
            guard !rest.isEmpty else { return nil }
            self = .glyph(rest)
        case "cat", "dog", "bunny", "panda":
            guard let species = Pet3D.Species(rawValue: String(kind)), parts.count == 2,
                  let pose = Pet3D.Pose(rawValue: parts[0]), let coat = Pet3D.Coat(rawValue: parts[1]) else { return nil }
            self = .pet(species, pose, coat)
        case "bear":
            guard let pose = Bear3D.Pose(rawValue: rest) else { return nil }
            self = .bear(pose)
        case "pino":
            guard let pose = Pino3D.Pose(rawValue: rest) else { return nil }
            self = .pino(pose)
        case "puff":
            guard !rest.isEmpty else { return nil }
            self = .puff(rest)
        default:
            return nil
        }
    }

    static func scanRef(_ name: String) -> String { "scan:" + name }
    static func artRef(_ pack: StickerArt.Pack, _ key: String, theme: ThemePack) -> String { "art:\(pack.rawValue):\(key):\(theme.rawValue)" }
    static func glyphRef(_ glyph: String) -> String { "glyph:" + glyph }
    static func puffRef(_ imageRef: String) -> String { "puff:" + imageRef }
    static func pinoRef(_ pose: Pino3D.Pose) -> String { "pino:" + pose.rawValue }
    static func bearRef(_ pose: Bear3D.Pose) -> String { "bear:" + pose.rawValue }
    static func petRef(_ species: Pet3D.Species, _ pose: Pet3D.Pose, _ coat: Pet3D.Coat) -> String {
        "\(species.rawValue):\(pose.rawValue):\(coat.rawValue)"
    }

    /// The key in SessionController.images holding the sticker's own picture (the texture for "puff:", the flat
    /// stand-in for the rest).
    static func imageKey(_ ref: String) -> String { ref.hasPrefix("puff:") ? String(ref.dropFirst(5)) : ref }
}

// MARK: Saved scans

/// 3D scans made in My stickers: the model ("3d-<id>.usdz") next to its flat picture ("3d-<id>.png").
enum ThreeDScans {
    static func save(png: Data, model: Data?) {
        let name = "3d-" + UUID().uuidString
        StickerShelf.save(png, name: name)
        guard let model, let folder = PirikuraAppGroup.stickers else { return }
        try? model.write(to: folder.appendingPathComponent(name + ".usdz"), options: .atomic)
    }

    /// Keeps a scanned model and draws its picture for the sticker grids and Messages.
    @MainActor
    static func save(model: Data) {
        guard let folder = PirikuraAppGroup.stickers else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "3d-" + UUID().uuidString
        guard (try? model.write(to: folder.appendingPathComponent(name + ".usdz"), options: .atomic)) != nil else { return }
        if let picture = ThreeDRenderer.image(ThreeDRef.scanRef(name), orientation: nil, light: nil, side: 512), let png = picture.pngData() {
            StickerShelf.save(png, name: name)
        }
    }

    static func modelURL(_ name: String) -> URL? {
        guard let folder = PirikuraAppGroup.stickers else { return nil }
        let url = folder.appendingPathComponent(name + ".usdz")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Deletes a scan's picture and its model together.
    static func delete(_ png: URL) {
        try? FileManager.default.removeItem(at: png)
        try? FileManager.default.removeItem(at: png.deletingPathExtension().appendingPathExtension("usdz"))
    }
}

// MARK: Models

@MainActor
enum ThreeDModels {
    private static var built: [String: SCNNode] = [:]

    /// A model centred on the origin and fitted inside a sphere of radius 0.85.
    /// - Parameter source: the picture for a "puff:" ref (it lives in the session, not on disk).
    static func node(_ ref: String, source: UIImage? = nil) -> SCNNode? {
        if let node = built[ref] { return node }
        guard let parsed = ThreeDRef(ref) else { return nil }
        let raw: SCNNode?
        switch parsed {
        case let .pack(shape, theme): raw = build(shape, theme: theme)
        case let .scan(name): raw = ThreeDScans.modelURL(name).flatMap(loadScan)
        case let .art(pack, key, theme):
            raw = StickerArt.png(pack, key, theme: theme, side: PuffySticker.textureSide).flatMap(UIImage.init(data:)).flatMap(PuffySticker.node)
        case let .pino(pose):
            raw = Pino3D.make(pose: pose)
        case let .bear(pose):
            raw = Bear3D.make(pose: pose)
        case let .pet(species, pose, coat):
            raw = Pet3D.make(species: species, pose: pose, coat: coat)
        case let .glyph(glyph):
            raw = StickerLift.png(emoji: glyph, side: PuffySticker.textureSide).flatMap(UIImage.init(data:)).flatMap(PuffySticker.node)
        case .puff:
            raw = source.flatMap(PuffySticker.node)
        }
        guard let raw, let fitted = fit(raw) else { return nil }
        // Every drawn sticker can be in the 3D tab at once, so keep a fair number (each is ~0.5 MB with its texture).
        if built.count > 96 { built.removeAll() }
        built[ref] = fitted
        return fitted
    }

    private static func fit(_ node: SCNNode) -> SCNNode? {
        let (centre, radius) = node.boundingSphere
        guard radius.isFinite, radius > 0 else { return nil }
        let holder = SCNNode()
        let factor = 0.85 / radius
        node.position = SCNVector3(-centre.x * factor, -centre.y * factor, -centre.z * factor)
        node.scale = SCNVector3(factor, factor, factor)
        holder.addChildNode(node)
        return holder
    }

    private static func loadScan(_ url: URL) -> SCNNode? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= 40 * 1024 * 1024,
              let scene = try? SCNScene(url: url, options: nil) else { return nil }
        var nodes = 0
        var geometries = 0
        scene.rootNode.enumerateChildNodes { node, stop in
            nodes += 1
            if node.geometry != nil { geometries += 1 }
            if nodes > 160 { stop.pointee = true }
        }
        guard (1...160).contains(nodes), geometries > 0 else { return nil }
        let group = SCNNode()
        for child in scene.rootNode.childNodes { group.addChildNode(child.clone()) }
        return group
    }

    // MARK: The pack

    private static func build(_ shape: ThreeDPack, theme: ThemePack) -> SCNNode {
        let pop = UIColor(theme.pop), pop2 = UIColor(theme.pop2)
        let gold = UIColor(red: 1, green: 0.82, blue: 0.25, alpha: 1)
        let cream = UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        let root = SCNNode()
        switch shape {
        case .heart:
            root.addChildNode(extruded(heartPath(), depth: 0.42, chamfer: 0.12, colour: pop))
        case .star:
            root.addChildNode(extruded(starPath(points: 5, outer: 0.85, inner: 0.4), depth: 0.34, chamfer: 0.1, colour: gold))
        case .bow:
            for side in [-1.0, 1.0] {
                let wing = part(SCNSphere(radius: 0.5), colour: pop, gloss: 0.3)
                wing.scale = SCNVector3(1, 0.68, 0.42)
                wing.position = SCNVector3(Float(side) * 0.46, 0.04, 0)
                wing.eulerAngles.z = Float(side) * 0.22
                root.addChildNode(wing)
                let tail = part(SCNBox(width: 0.2, height: 0.62, length: 0.08, chamferRadius: 0.04), colour: pop)
                tail.position = SCNVector3(Float(side) * 0.18, -0.42, 0.02)
                tail.eulerAngles.z = Float(side) * 0.42
                root.addChildNode(tail)
            }
            let knot = part(SCNSphere(radius: 0.2), colour: pop2, gloss: 0.25)
            knot.position.z = 0.1
            root.addChildNode(knot)
        case .crown:
            root.addChildNode(part(SCNTube(innerRadius: 0.5, outerRadius: 0.58, height: 0.42), colour: gold, metal: 0.85))
            for k in 0..<7 {
                let angle = Float(k) / 7 * 2 * .pi
                let spike = part(SCNCone(topRadius: 0, bottomRadius: 0.13, height: 0.38), colour: gold, metal: 0.85)
                spike.position = SCNVector3(sin(angle) * 0.54, 0.38, cos(angle) * 0.54)
                root.addChildNode(spike)
                let pearl = part(SCNSphere(radius: 0.06), colour: cream, gloss: 0.15)
                pearl.position = SCNVector3(sin(angle) * 0.54, 0.6, cos(angle) * 0.54)
                root.addChildNode(pearl)
            }
            let jewel = part(SCNSphere(radius: 0.11), colour: pop, gloss: 0.1)
            jewel.position = SCNVector3(0, 0, 0.6)
            root.addChildNode(jewel)
        case .cake:
            let bottom = part(SCNCylinder(radius: 0.62, height: 0.42), colour: cream)
            bottom.position.y = -0.3
            root.addChildNode(bottom)
            let icing = part(SCNCylinder(radius: 0.64, height: 0.08), colour: pop)
            icing.position.y = -0.06
            root.addChildNode(icing)
            let top = part(SCNCylinder(radius: 0.42, height: 0.32), colour: cream)
            top.position.y = 0.14
            root.addChildNode(top)
            let topIcing = part(SCNCylinder(radius: 0.44, height: 0.07), colour: pop)
            topIcing.position.y = 0.32
            root.addChildNode(topIcing)
            let berry = part(SCNSphere(radius: 0.11), colour: UIColor(red: 0.9, green: 0.12, blue: 0.25, alpha: 1), gloss: 0.15)
            berry.position = SCNVector3(0.2, 0.44, 0.12)
            root.addChildNode(berry)
            let candle = part(SCNCylinder(radius: 0.035, height: 0.3), colour: pop2)
            candle.position = SCNVector3(-0.08, 0.5, 0)
            root.addChildNode(candle)
            let flame = part(SCNSphere(radius: 0.055), colour: gold)
            flame.scale = SCNVector3(1, 1.6, 1)
            flame.position = SCNVector3(-0.08, 0.72, 0)
            flame.geometry?.firstMaterial?.emission.contents = gold
            root.addChildNode(flame)
        case .sakura:
            let petal = UIColor(red: 1, green: 0.75, blue: 0.84, alpha: 1)
            for k in 0..<5 {
                let angle = Float(k) / 5 * 2 * .pi
                let leaf = part(SCNSphere(radius: 0.34), colour: k.isMultiple(of: 2) ? petal : petal.withAlphaComponent(0.97), gloss: 0.4)
                leaf.scale = SCNVector3(0.78, 1.15, 0.28)
                leaf.position = SCNVector3(sin(angle) * 0.42, cos(angle) * 0.42, 0)
                leaf.eulerAngles.z = -angle
                root.addChildNode(leaf)
            }
            let middle = part(SCNSphere(radius: 0.14), colour: gold)
            middle.position.z = 0.08
            root.addChildNode(middle)
        case .donut:
            root.addChildNode(part(SCNTorus(ringRadius: 0.5, pipeRadius: 0.25), colour: UIColor(red: 0.86, green: 0.62, blue: 0.38, alpha: 1)))
            let glaze = part(SCNTorus(ringRadius: 0.5, pipeRadius: 0.24), colour: pop, gloss: 0.2)
            glaze.scale = SCNVector3(1.02, 0.7, 1.02)
            glaze.position.y = 0.07
            root.addChildNode(glaze)
            let colours = [pop2, gold, cream, UIColor.white]
            for k in 0..<14 {
                let angle = Float(k) / 14 * 2 * .pi
                let ring: Float = k.isMultiple(of: 2) ? 0.38 : 0.62
                let sprinkle = part(SCNCapsule(capRadius: 0.025, height: 0.12), colour: colours[k % colours.count])
                sprinkle.position = SCNVector3(sin(angle) * ring, 0.24, cos(angle) * ring)
                sprinkle.eulerAngles = SCNVector3(Float.pi / 2, angle * 1.7, 0)
                root.addChildNode(sprinkle)
            }
            root.eulerAngles.x = 1.1
        case .gem:
            let crownPart = part(SCNCone(topRadius: 0.42, bottomRadius: 0.62, height: 0.3), colour: pop2, gloss: 0.05, metal: 0.3)
            crownPart.position.y = 0.2
            root.addChildNode(crownPart)
            let pavilion = part(SCNCone(topRadius: 0.62, bottomRadius: 0, height: 0.7), colour: pop2, gloss: 0.05, metal: 0.3)
            pavilion.position.y = -0.3
            root.addChildNode(pavilion)
        }
        return root
    }

    private static func part(_ geometry: SCNGeometry, colour: UIColor, gloss: CGFloat = 0.35, metal: CGFloat = 0) -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = colour
        material.roughness.contents = gloss
        material.metalness.contents = metal
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    private static func extruded(_ path: UIBezierPath, depth: CGFloat, chamfer: CGFloat, colour: UIColor) -> SCNNode {
        path.flatness = 0.004
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = chamfer
        return part(shape, colour: colour, gloss: 0.28)
    }

    /// A rounded heart about 1.7 wide, centred on the origin (SceneKit's y points up).
    static func heartPath() -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 0, y: -0.8))
        p.addCurve(to: CGPoint(x: -0.85, y: 0.25), controlPoint1: CGPoint(x: -0.35, y: -0.45), controlPoint2: CGPoint(x: -0.85, y: -0.15))
        p.addCurve(to: CGPoint(x: 0, y: 0.45), controlPoint1: CGPoint(x: -0.85, y: 0.8), controlPoint2: CGPoint(x: -0.15, y: 0.85))
        p.addCurve(to: CGPoint(x: 0.85, y: 0.25), controlPoint1: CGPoint(x: 0.15, y: 0.85), controlPoint2: CGPoint(x: 0.85, y: 0.8))
        p.addCurve(to: CGPoint(x: 0, y: -0.8), controlPoint1: CGPoint(x: 0.85, y: -0.15), controlPoint2: CGPoint(x: 0.35, y: -0.45))
        p.close()
        return p
    }

    private static func starPath(points: Int, outer: CGFloat, inner: CGFloat) -> UIBezierPath {
        let p = UIBezierPath()
        for k in 0..<(points * 2) {
            let angle = CGFloat(k) * .pi / CGFloat(points) + .pi / 2
            let r = k.isMultiple(of: 2) ? outer : inner
            let point = CGPoint(x: cos(angle) * r, y: sin(angle) * r)
            if k == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        p.close()
        return p
    }
}

// MARK: Light

/// The photo's light, measured once per photo: its average colour and which side is brighter.
struct ShotLight: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    /// -1 when the left half is brighter, 1 when the right is.
    var side: Double

    var luma: Double { 0.299 * red + 0.587 * green + 0.114 * blue }

    private final class Box { let light: ShotLight?; init(_ light: ShotLight?) { self.light = light } }
    @MainActor private static let measured = NSCache<UIImage, Box>()

    @MainActor static func of(_ photo: UIImage) -> ShotLight? {
        if let box = measured.object(forKey: photo) { return box.light }
        let light = measure(photo)
        measured.setObject(Box(light), forKey: photo)
        return light
    }

    private static func measure(_ photo: UIImage) -> ShotLight? {
        guard let cg = photo.cgImage else { return nil }
        let image = CIImage(cgImage: cg)
        let e = image.extent
        func average(_ rect: CGRect) -> (Double, Double, Double)? {
            guard let avg = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: rect)])?.outputImage
            else { return nil }
            var px = [UInt8](repeating: 0, count: 4)
            GPU.context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
        }
        guard let all = average(e),
              let left = average(CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height)),
              let right = average(CGRect(x: e.midX, y: e.minY, width: e.width / 2, height: e.height)) else { return nil }
        func luma(_ c: (Double, Double, Double)) -> Double { 0.299 * c.0 + 0.587 * c.1 + 0.114 * c.2 }
        // CIImage x runs the same way as the picture for .up photos; mirrored or rotated photos only flip the side.
        let difference = luma(right) - luma(left)
        return ShotLight(red: all.0, green: all.1, blue: all.2, side: max(-1, min(1, difference * 8)))
    }
}

// MARK: Rendering

/// Offscreen SceneKit renders of 3D stickers, cached by model, angle, light and size. Synchronous, so ImageRenderer
/// exports (SessionController.renderSheet / renderShot) get the real model too.
@MainActor
enum ThreeDRenderer {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // A full moving loop is ~36 small frames per sticker; this keeps several stickers' loops warm.
        cache.totalCostLimit = 112 * 1024 * 1024
        return cache
    }()
    private static var renderer: SCNRenderer?
    private static let scene = SCNScene()
    private static let holder = SCNNode()
    private static let key = SCNNode()
    private static let fill = SCNNode()
    private static let camera = SCNNode()

    /// - Parameters:
    ///   - frame: which frame of the loop (`ThreeDMotion.frames` per `StickerMotion.loop`); nil draws it at rest.
    ///   - motion: the item's own motion (bounce, wiggle, spin, pulse, float…), played in 3D.
    static func image(_ ref: String, orientation: RakugakiDocument.Orientation3D?, light: ShotLight?, side: CGFloat,
                      source: UIImage? = nil, frame: Int? = nil, motion: String? = nil) -> UIImage? {
        let o = orientation ?? .standard
        // Moving frames are smaller (and lighter on antialiasing) so a whole loop of several stickers stays cached.
        let px = min(frame == nil ? 1024 : 320, max(96, (side / 64).rounded(.up) * 64))
        let lightKey = light.map { String(format: "%.2f,%.2f,%.2f,%.1f", $0.red, $0.green, $0.blue, $0.side) } ?? "-"
        let cacheKey = "\(ref)|\(Int(o.pitch.rounded())),\(Int(o.yaw.rounded())),\(Int(o.roll.rounded()))|\(lightKey)|\(Int(px))|\(frame ?? -1)|\(frame == nil ? "" : motion ?? "")" as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit }
        guard let model = ThreeDModels.node(ref, source: source), let renderer = prepared() else { return nil }
        // Cached models are shared, so characters are posed for this frame (or put back at rest) every time.
        let parsed = ThreeDRef(ref)
        let t = frame.map { Double($0) / Double(ThreeDMotion.frames) }
        let kind: ThreeDMotion.Kind
        switch parsed {
        case let .bear(pose)?:
            kind = .character
            if let bear = model.childNode(withName: "bear", recursively: true) { Bear3D.set(pose, on: bear, t: t) }
        case let .pet(species, pose, _)?:
            kind = .character
            if let pet = model.childNode(withName: "pet", recursively: true) { Pet3D.set(species, pose, on: pet, t: t) }
        case let .pino(pose)?:
            kind = .character
            if let pino = model.childNode(withName: "pino", recursively: true) { Pino3D.animate(pino, pose: pose, t: t) }
        case .pack?:
            kind = .prop
        default:
            kind = .puffy
        }
        let move = ThreeDMotion.offset(kind: kind, motion: motion, t: t)
        holder.childNodes.forEach { $0.removeFromParentNode() }
        holder.addChildNode(model)
        let rad = Double.pi / 180
        holder.eulerAngles = SCNVector3(Float((o.pitch + move.pitch) * rad), Float((o.yaw + move.yaw) * rad), Float((-o.roll + move.roll) * rad))
        holder.position = SCNVector3(0, Float(move.dy), 0)
        holder.scale = SCNVector3(Float(move.sx), Float(move.sy), Float(move.sx))
        light3D(light)
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: px, height: px),
                                      antialiasingMode: frame == nil ? .multisampling4X : .multisampling2X)
        holder.childNodes.forEach { $0.removeFromParentNode() }
        cache.setObject(image, forKey: cacheKey, cost: Int(px * px * 4))
        return image
    }

    private static func prepared() -> SCNRenderer? {
        if let renderer { return renderer }
        guard let device = GPU.device else { return nil }
        scene.background.contents = UIColor.clear
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        camera.position = SCNVector3(0, 0, 3.4)
        scene.rootNode.addChildNode(camera)
        scene.rootNode.addChildNode(holder)
        key.light = SCNLight()
        key.light?.type = .directional
        scene.rootNode.addChildNode(key)
        fill.light = SCNLight()
        fill.light?.type = .ambient
        scene.rootNode.addChildNode(fill)
        let made = SCNRenderer(device: device, options: nil)
        made.scene = scene
        made.pointOfView = camera
        made.autoenablesDefaultLighting = false
        renderer = made
        return made
    }

    /// Neutral studio light, or the photo's: its colour on the key and fill, its brightness, and its brighter side.
    private static func light3D(_ light: ShotLight?) {
        guard let light else {
            key.light?.color = UIColor.white
            // Soft, front-ish light so nothing shadows the eyes (kawaii audit).
            key.light?.intensity = 1000
            key.eulerAngles = SCNVector3(-0.42, -0.4, 0)
            fill.light?.color = UIColor.white
            fill.light?.intensity = 720
            return
        }
        // The photo's hue at full brightness, half mixed with white for the key and mostly its own for the fill.
        let top = max(0.05, light.red, light.green, light.blue)
        func hue(_ c: Double, _ amount: Double) -> CGFloat { CGFloat((c / top) * amount + (1 - amount)) }
        key.light?.color = UIColor(red: hue(light.red, 0.5), green: hue(light.green, 0.5), blue: hue(light.blue, 0.5), alpha: 1)
        key.light?.intensity = CGFloat(500 + 1100 * light.luma)
        key.eulerAngles = SCNVector3(-0.42, Float(light.side * 0.7), 0)
        fill.light?.color = UIColor(red: hue(light.red, 0.8), green: hue(light.green, 0.8), blue: hue(light.blue, 0.8), alpha: 1)
        fill.light?.intensity = CGFloat(340 + 480 * light.luma)
    }
}

/// A 3D sticker as a SwiftUI view: the rendered model, a shadow cast away from the light, and the flat picture or a
/// cube while the model isn't on this phone (a friend's scan).
struct ThreeDStickerView: View {
    let ref: String
    let orientation: RakugakiDocument.Orientation3D?
    let light: ShotLight?
    let side: CGFloat
    /// How much bigger than `side` it ends up on screen (the item's scale), for render resolution only.
    var detail: Double = 1
    var fallback: UIImage?
    /// Loop frame for moving models; nil draws them still (exports, Reduce Motion).
    var frame: Int? = nil
    /// The item's own motion, played in 3D while moving.
    var motion: String? = nil
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let image = ThreeDRenderer.image(ref, orientation: orientation, light: light, side: side * CGFloat(max(0.3, detail)) * max(1, displayScale),
                                                source: fallback, frame: frame, motion: motion) {
                Image(uiImage: image).resizable().scaledToFit()
            } else if let fallback {
                Image(uiImage: fallback).resizable().scaledToFit()
            } else {
                Image(systemName: "cube").resizable().scaledToFit().padding(side * 0.2).foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side)
        .shadow(color: .black.opacity(0.28), radius: side * 0.03, x: -(light?.side ?? 0.6) * side * 0.04, y: side * 0.05)
        .accessibilityLabel(Text("pk.threeD"))
    }
}

// MARK: Snap to a face

/// A face found on the shot, in canvas coordinates (0...1, top-left origin, the 3:4 canvas the shot fills).
struct FaceSpot: Sendable, Equatable {
    var rect: CGRect
    /// Degrees, as the face leans in the picture (clockwise positive, like SwiftUI rotation).
    var roll: Double
    /// Degrees, as the face turns left or right.
    var yaw: Double
}

enum FaceSnap {
    /// Faces on the photo, left to right, mapped onto the 3:4 canvas the photo fills.
    nonisolated static func faces(_ data: Data) -> [FaceSpot] {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: CGImagePropertyOrientation(image.imageOrientation))
        guard (try? handler.perform([request])) != nil, let results = request.results else { return [] }
        // Bounding boxes are normalised to the upright picture (UIImage.size), bottom-left origin.
        let w = image.size.width, h = image.size.height
        let canvas = CGSize(width: 3, height: 4)
        let fill = max(canvas.width / w, canvas.height / h)
        let offset = CGPoint(x: (w * fill - canvas.width) / 2, y: (h * fill - canvas.height) / 2)
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x * w * fill - offset.x) / canvas.width, y: ((1 - p.y) * h * fill - offset.y) / canvas.height)
        }
        return results.map { face in
            let box = face.boundingBox
            let topLeft = map(CGPoint(x: box.minX, y: box.maxY))
            let bottomRight = map(CGPoint(x: box.maxX, y: box.minY))
            let rect = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
            // Vision's roll is counter-clockwise in its bottom-left space; SwiftUI rotates clockwise.
            let roll = -(face.roll?.doubleValue ?? 0) * 180 / .pi
            let yaw = (face.yaw?.doubleValue ?? 0) * 180 / .pi
            return FaceSpot(rect: rect, roll: roll, yaw: yaw)
        }
        .filter { $0.rect.width > 0.02 }
        .sorted { $0.rect.midX < $1.rect.midX }
    }

    /// Where a sticker sits when snapped: on top of the head, as wide as the face, leaning and turning with it.
    static func placement(for face: FaceSpot, current: RakugakiDocument.Orientation3D?) -> (center: Point, scale: Double, rotation: Double, orientation: RakugakiDocument.Orientation3D) {
        let r = face.rect
        let center = Point(x: min(0.95, max(0.05, r.midX)), y: min(0.95, max(0.05, r.minY - r.height * 0.18)))
        // A 3D item is drawn 30% of the canvas wide at scale 1.
        let scale = Double(r.width * 0.95 / 0.3)
        let base = current ?? .standard
        let orientation = RakugakiDocument.Orientation3D(pitch: base.pitch, yaw: face.yaw + RakugakiDocument.Orientation3D.standard.yaw / 2, roll: 0)
        return (center, scale, face.roll, orientation)
    }
}

// MARK: Motion

/// How 3D stickers move (owner: every 3D sticker is animated). One loop is `StickerMotion.loop` seconds in `frames`
/// frames (15 a second), so the live canvas, the animated sheet video and the frame cache all line up. Characters
/// move their own rigs; on top of that every sticker can carry its item's motion, played in 3D.
enum ThreeDMotion {
    static let frames = 36

    enum Kind { case prop, puffy, character }

    /// The loop frame for a moment.
    static func frame(at time: Double) -> Int {
        let p = (time / StickerMotion.loop).truncatingRemainder(dividingBy: 1)
        return Int(((p < 0 ? p + 1 : p) * Double(frames)).rounded(.down)) % frames
    }

    /// Movement on top of the sticker's own orientation: a lift, a squash and stretch, and turns in degrees.
    struct Offset: Equatable {
        var dy = 0.0
        var sx = 1.0
        var sy = 1.0
        var pitch = 0.0
        var yaw = 0.0
        var roll = 0.0
    }

    static func offset(kind: Kind, motion: String?, t: Double?) -> Offset {
        guard let t else { return Offset() }
        let tau = 2 * Double.pi
        var o = Offset()
        switch kind {
        case .prop:
            // Theme props spin and twinkle (a quick sparkle of size twice a turn).
            o.yaw = 360 * t
            let sparkle = pow(max(0, sin(tau * 2 * t)), 6)
            o.sx = 1 + 0.06 * sparkle; o.sy = o.sx
        case .puffy:
            // A gentle idle: a slow rock, a bob and a squash-and-stretch breath.
            o.yaw = 14 * sin(tau * t)
            o.dy = 0.03 * sin(tau * 2 * t)
            o.sy = 1 + 0.035 * sin(tau * 2 * t); o.sx = 1 - 0.018 * sin(tau * 2 * t)
        case .character:
            break
        }
        // The item's own motion, in 3D (pack-specific motions fold into the nearest generic one).
        switch motion.flatMap(StickerMotion.init(rawValue:)) {
        case .bounce?:
            let hop = abs(sin(tau * 2 * t))
            o.dy += 0.09 * hop
            let squash = max(0, 0.25 - hop) * 0.4
            o.sy *= 1 - squash; o.sx *= 1 + squash * 0.6
        case .wiggle?, .wobble?, .hose?:
            o.roll += 12 * sin(tau * 3 * t)
        case .spin?:
            o.yaw += 360 * t
        case .pulse?, .squish?, .breathe?, .twinkle?, .shimmer?:
            let s = 1 + 0.06 * sin(tau * 2 * t)
            o.sx *= s; o.sy *= s
        case .float?, .bob?, .flutter?:
            o.dy += 0.05 * sin(tau * t)
            o.roll += 4 * sin(tau * t)
        case nil:
            break
        }
        return o
    }
}

// MARK: Puffy stickers

/// Any flat sticker as a puffy 3D object: PuffyMesh inflates its outline, the art goes on the front, a darker copy on
/// the back, and see-through pixels are cut away so the silhouette is the sticker's own.
@MainActor
enum PuffySticker {
    /// Picture size used for the texture (and to draw drawn stickers and emoji for it).
    static let textureSide: CGFloat = 384
    /// Grid the outline is sampled on; 64 keeps thin limbs while staying ~8k vertices.
    static let grid = 64

    static func node(_ image: UIImage) -> SCNNode? {
        guard let cg = image.cgImage, let alpha = alpha(cg), let mesh = PuffyMesh.inflate(alpha: alpha, width: grid, height: grid)
        else { return nil }
        var vertices: [SCNVector3] = [], normals: [SCNVector3] = [], uvs: [CGPoint] = []
        vertices.reserveCapacity(mesh.vertexCount); normals.reserveCapacity(mesh.vertexCount); uvs.reserveCapacity(mesh.vertexCount)
        for i in 0..<mesh.vertexCount {
            vertices.append(SCNVector3(mesh.positions[i * 3], mesh.positions[i * 3 + 1], mesh.positions[i * 3 + 2]))
            normals.append(SCNVector3(mesh.normals[i * 3], mesh.normals[i * 3 + 1], mesh.normals[i * 3 + 2]))
            uvs.append(CGPoint(x: CGFloat(mesh.uvs[i * 2]), y: CGFloat(mesh.uvs[i * 2 + 1])))
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals),
                                             SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: mesh.front, primitiveType: .triangles),
                                              SCNGeometryElement(indices: mesh.back, primitiveType: .triangles)])
        let texture = UIImage(cgImage: cg)
        geometry.materials = [material(texture, back: false), material(texture, back: true)]
        return SCNNode(geometry: geometry)
    }

    /// The sticker's alpha on the grid, row by row from the top.
    private static func alpha(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: grid * grid * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: grid, height: grid, bitsPerComponent: 8, bytesPerRow: grid * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: grid, height: grid))
            return true
        }
        guard drawn else { return nil }
        // CGContext memory starts at the top row, matching PuffyMesh's rows.
        return stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    }

    private static func material(_ texture: UIImage, back: Bool) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = texture
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        material.roughness.contents = 0.42
        material.metalness.contents = 0
        if back { material.multiply.contents = UIColor(white: 0.72, alpha: 1) }
        // Cut away the see-through parts of the art, so the outline is crisp and nothing needs sorting.
        material.shaderModifiers = [.fragment: "if (_output.color.a < 0.5) { discard_fragment(); }"]
        material.blendMode = .replace
        return material
    }
}

/// A 3D sticker slowly turning (the 3D tab's cells). Twelve 30° steps, rendered small and cached after the first
/// turn, so a full grid costs a few dozen snapshots once; still with Reduce Motion.
struct ThreeDTurntable: View {
    let ref: String
    var side: CGFloat = 64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            ThreeDStickerView(ref: ref, orientation: nil, light: nil, side: side, detail: 0.5)
        } else {
            TimelineView(.periodic(from: .now, by: 0.4)) { context in
                let step = Int(context.date.timeIntervalSinceReferenceDate / 0.4) % 12
                ThreeDStickerView(ref: ref, orientation: .init(pitch: 10, yaw: RakugakiDocument.Orientation3D.standard.yaw + Double(step) * 30, roll: 0),
                                  light: nil, side: side, detail: 0.5)
            }
        }
    }
}
