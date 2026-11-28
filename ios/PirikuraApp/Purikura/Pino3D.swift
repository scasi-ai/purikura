import AVFoundation
import Metal
import SceneKit
import SwiftUI
import UIKit

/// Pino in 3D (owner decision, 28 Nov: "3D Pino"): the brand budgie built from SceneKit primitives, no assets. It
/// matches the 2D art (lutinoFluff / lutinoFly / lutinoHeart): a round lemon body with a cream face, dot eyes with
/// shines, pink blush with lavender cheek spots, a peach beak under a cere, faint-barred wings, pink toes and an ink
/// outline. The node tree is rigged with named parts so poses and animations move them:
///
///     pino ─ bob ─┬ body (+ outline) · tail · feet
///                 ├ head ─ face · eyeL/eyeR (open) · blinkL/blinkR · happyL/happyR · beak · cere · blushL/blushR
///                 ├ wingL · wingR   (pivots at the shoulders; z rotation lifts them)
///                 └ prop            (the heart in the heart pose)
@MainActor
enum Pino3D {
    enum Pose: String, CaseIterable, Identifiable {
        case idle, wave, heart, peace, cheer, sing, sleep
        var id: String { rawValue }

        init(_ pose: Pino.Pose) {
            switch pose {
            case .wave: self = .wave
            case .heart: self = .heart
            case .peace: self = .peace
            case .cheer: self = .cheer
            case .sing: self = .sing
            case .sleep: self = .sleep
            case .peek: self = .idle
            }
        }

        var title: LocalizedStringKey { LocalizedStringKey("pk.pino.pose." + rawValue) }
    }

    /// Poses offered as 3D stickers (boards 7.4e: Pino first in the 3D tab).
    static let stickerPoses: [Pose] = [.wave, .heart, .peace, .cheer]

    // Colours from the budgie art.
    private static let lemon = UIColor(red: 1, green: 0.882, blue: 0.302, alpha: 1)      // #FFE14D
    private static let cream = UIColor(red: 1, green: 0.957, blue: 0.659, alpha: 1)      // #FFF4A8
    private static let wingTone = UIColor(red: 1, green: 0.925, blue: 0.541, alpha: 1)   // #FFEC8A
    private static let bar = UIColor(red: 0.91, green: 0.761, blue: 0.227, alpha: 1)     // #E8C23A
    private static let tailTone = UIColor(red: 0.961, green: 0.812, blue: 0.235, alpha: 1) // #F5CF3C
    private static let ink = UIColor(red: 0.29, green: 0.208, blue: 0.251, alpha: 1)     // #4A3540
    private static let blush = UIColor(red: 1, green: 0.616, blue: 0.733, alpha: 1)      // #FF9DBB
    private static let cheek = UIColor(red: 0.925, green: 0.902, blue: 1, alpha: 1)      // #ECE6FF
    private static let toe = UIColor(red: 0.957, green: 0.663, blue: 0.706, alpha: 1)    // #F4A9B4
    private static let beakTone = UIColor(red: 0.961, green: 0.71, blue: 0.588, alpha: 1) // #F5B596
    private static let cereTone = UIColor(red: 0.969, green: 0.776, blue: 0.659, alpha: 1)

    // Body: an egg, radii 0.62 x 0.66 x 0.56. The cream face is a smaller egg pushed forward and up, so it shows on
    // the upper front only.
    private static let bodyScale = SCNVector3(1, 1.06, 0.9)
    private static let faceCentre = SCNVector3(0, 0.12, 0.1)
    private static let faceScale = SCNVector3(1, 0.85, 0.95)

    /// A new Pino in a pose. Each call builds its own tree, so views can animate theirs freely.
    static func make(pose: Pose = .idle) -> SCNNode {
        let root = SCNNode(); root.name = "pino"
        let bob = SCNNode(); bob.name = "bob"
        root.addChildNode(bob)

        let body = node(SCNSphere(radius: 0.62), lemon, name: "body")
        body.scale = bodyScale
        bob.addChildNode(body)
        bob.addChildNode(outline(SCNSphere(radius: 0.62), scale: bodyScale, name: "bodyOutline"))

        let tail = node(SCNBox(width: 0.2, height: 0.34, length: 0.06, chamferRadius: 0.03), tailTone, name: "tail")
        tail.position = SCNVector3(0, -0.5, -0.42)
        tail.eulerAngles.x = -0.7
        bob.addChildNode(tail)

        let feet = SCNNode(); feet.name = "feet"
        for side in [-1.0, 1.0] {
            for k in -1...1 {
                let t = node(SCNSphere(radius: 0.048), toe, name: nil)
                t.scale = SCNVector3(1, 0.8, 1.2)
                t.position = SCNVector3(Float(side * 0.16 + Double(k) * 0.05), -0.66, 0.2)
                feet.addChildNode(t)
            }
        }
        bob.addChildNode(feet)

        let head = SCNNode(); head.name = "head"
        head.position = SCNVector3(0, 0.1, 0)
        bob.addChildNode(head)
        // Head children are placed in body space, so take the pivot back off.
        let face = SCNNode(); face.position = SCNVector3(0, -0.1, 0)
        head.addChildNode(face)
        let patch = node(SCNSphere(radius: 0.56), cream, name: "face")
        patch.position = faceCentre
        patch.scale = faceScale
        face.addChildNode(patch)

        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let x = side * 0.2, y = 0.2
            // Open eye: the shared kawaii eye, a big glossy dot with two highlights.
            let eye = SCNNode(); eye.name = "eye" + suffix
            eye.position = surface(x, y, lift: 0.0)
            eye.addChildNode(Toon3D.kawaiiEye(radius: 0.082, colour: ink))
            face.addChildNode(eye)
            // Blink: a closed line.
            let blink = node(SCNCapsule(capRadius: 0.017, height: 0.13), ink, name: "blink" + suffix)
            blink.eulerAngles.z = .pi / 2
            blink.position = surface(x, y - 0.01, lift: 0.01)
            blink.isHidden = true
            face.addChildNode(blink)
            // Happy eyes: ^ ^.
            let happy = SCNNode(); happy.name = "happy" + suffix
            happy.position = surface(x, y, lift: 0.01)
            for lean in [-1.0, 1.0] {
                let stroke = node(SCNCapsule(capRadius: 0.017, height: 0.085), ink, name: nil)
                stroke.position = SCNVector3(Float(lean * 0.03), -0.012, 0)
                stroke.eulerAngles.z = Float(lean * 0.95)
                happy.addChildNode(stroke)
            }
            happy.isHidden = true
            face.addChildNode(happy)
            // Blush with the budgie's lavender cheek spot.
            let cheekNode = node(SCNSphere(radius: 0.095), blush, name: "blush" + suffix)
            cheekNode.scale = SCNVector3(1, 0.62, 0.3)
            cheekNode.position = surface(side * 0.34, 0.04, lift: -0.005)
            cheekNode.geometry?.firstMaterial?.transparency = 0.8
            face.addChildNode(cheekNode)
            let spot = node(SCNSphere(radius: 0.036), cheek, name: nil)
            spot.scale = SCNVector3(1, 0.85, 0.4)
            spot.position = surface(side * 0.34, 0.035, lift: 0.012)
            face.addChildNode(spot)
        }
        let cere = node(SCNSphere(radius: 0.05), cereTone, name: "cere")
        cere.scale = SCNVector3(1.3, 0.6, 0.6)
        cere.position = surface(0, 0.17, lift: 0.005)
        face.addChildNode(cere)
        let beak = node(SCNCone(topRadius: 0, bottomRadius: 0.07, height: 0.15), beakTone, name: "beak", gloss: 0.3)
        beak.position = surface(0, 0.08, lift: 0.035)
        beak.eulerAngles.x = .pi - 0.35 // tip down, leaning out
        face.addChildNode(beak)

        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let wing = SCNNode(); wing.name = "wing" + suffix
            wing.position = SCNVector3(Float(side * 0.47), 0.12, 0.15)
            let shape = node(SCNSphere(radius: 0.3), wingTone, name: nil)
            shape.scale = SCNVector3(0.42, 1, 0.34)
            shape.position = SCNVector3(Float(side * 0.03), -0.24, 0)
            shape.eulerAngles.z = Float(side * 0.18)
            wing.addChildNode(shape)
            let rim = outline(SCNSphere(radius: 0.3), scale: SCNVector3(0.42, 1, 0.34), name: nil)
            rim.position = shape.position
            rim.eulerAngles = shape.eulerAngles
            wing.addChildNode(rim)
            for k in 0..<3 {
                let stripe = node(SCNCapsule(capRadius: 0.012, height: 0.09), bar, name: nil)
                stripe.eulerAngles.z = .pi / 2
                stripe.position = SCNVector3(Float(side * 0.035), Float(-0.13 - Double(k) * 0.1), 0.095)
                wing.addChildNode(stripe)
            }
            bob.addChildNode(wing)
        }

        let prop = SCNNode(); prop.name = "prop"
        bob.addChildNode(prop)
        set(pose, on: root)
        return root
    }

    /// Puts an existing Pino into a pose (wings, head, eyes, prop).
    static func set(_ pose: Pose, on root: SCNNode) {
        func part(_ name: String) -> SCNNode? { root.childNode(withName: name, recursively: true) }
        var wingL: Float = 0, wingR: Float = 0, tilt: Float = 0
        var eyes = "open"
        var heart = false
        switch pose {
        case .idle: break
        case .wave: wingR = 2.0; tilt = 0.1
        case .heart: wingL = 0.45; wingR = -0.45; heart = true; eyes = "happy"
        case .peace: wingL = -1.5; tilt = 0.24; eyes = "happy"
        case .cheer: wingL = -2.3; wingR = 2.3; eyes = "happy"
        case .sing: tilt = -0.14; eyes = "happy"
        case .sleep: tilt = -0.16; eyes = "closed"
        }
        part("wingL")?.eulerAngles = SCNVector3(0, 0, wingL)
        part("wingR")?.eulerAngles = SCNVector3(0, 0, wingR)
        part("head")?.eulerAngles = SCNVector3(-0.08, 0, tilt) // a gentle upward tilt
        for suffix in ["L", "R"] {
            part("eye" + suffix)?.isHidden = eyes != "open"
            part("happy" + suffix)?.isHidden = eyes != "happy"
            part("blink" + suffix)?.isHidden = eyes != "closed"
        }
        if let prop = part("prop") {
            prop.childNodes.forEach { $0.removeFromParentNode() }
            if heart {
                let path = ThreeDModels.heartPath()
                path.flatness = 0.004
                let shape = SCNShape(path: path, extrusionDepth: 0.4)
                shape.chamferRadius = 0.12
                let held = node(shape, UIColor(red: 1, green: 0.31, blue: 0.6, alpha: 1), name: nil, gloss: 0.25)
                held.scale = SCNVector3(0.26, 0.26, 0.26)
                held.position = SCNVector3(0, -0.22, 0.62)
                prop.addChildNode(held)
            }
        }
    }

    /// Pino as a moving sticker, at a moment `t` (0..<1) of the loop: a bob, a blink and a wing flutter. Pure, so
    /// the cached renders of every frame agree; `nil` puts Pino back at rest.
    static func animate(_ root: SCNNode, pose: Pose, t: Double?) {
        func part(_ name: String) -> SCNNode? { root.childNode(withName: name, recursively: true) }
        set(pose, on: root)
        guard let t else { part("bob")?.position = SCNVector3(0, 0, 0); return }
        part("bob")?.position = SCNVector3(0, Float(0.045 * sin(2 * .pi * 2 * t)), 0)
        if pose == .idle || pose == .wave, (t >= 0.4 && t < 0.44) || (t >= 0.84 && t < 0.87) {
            for suffix in ["L", "R"] { part("eye" + suffix)?.isHidden = true; part("blink" + suffix)?.isHidden = false }
        }
        if t >= 0.6 && t < 0.78 {
            let flap = Float(0.35 * sin(2 * .pi * 6 * t))
            part("wingL")?.eulerAngles.z -= flap
            part("wingR")?.eulerAngles.z += flap
        }
        if pose == .wave { part("wingR")?.eulerAngles.z += Float(0.3 * sin(2 * .pi * 3 * t)) }
    }

    // MARK: Animation (SceneKit actions only, no closures, so nothing runs on the render thread from the main actor)

    /// Gentle idle: a bob, a double blink every few seconds, and a wing flutter now and then.
    static func startIdle(_ root: SCNNode, pose: Pose) {
        func part(_ name: String) -> SCNNode? { root.childNode(withName: name, recursively: true) }
        stopIdle(root)
        let up = SCNAction.moveBy(x: 0, y: 0.045, z: 0, duration: 0.9); up.timingMode = .easeInEaseOut
        let down = SCNAction.moveBy(x: 0, y: -0.045, z: 0, duration: 0.9); down.timingMode = .easeInEaseOut
        part("bob")?.runAction(.repeatForever(.sequence([up, down])), forKey: "idle")
        if pose == .idle || pose == .wave {
            // Open and closed eyes swap with identical timings, so they stay in step without a callback.
            let open: [SCNAction] = [.wait(duration: 3.2), .hide(), .wait(duration: 0.12), .unhide(), .wait(duration: 2.9),
                                     .hide(), .wait(duration: 0.1), .unhide(), .wait(duration: 0.14), .hide(), .wait(duration: 0.1), .unhide()]
            let shut: [SCNAction] = [.wait(duration: 3.2), .unhide(), .wait(duration: 0.12), .hide(), .wait(duration: 2.9),
                                     .unhide(), .wait(duration: 0.1), .hide(), .wait(duration: 0.14), .unhide(), .wait(duration: 0.1), .hide()]
            for suffix in ["L", "R"] {
                part("eye" + suffix)?.runAction(.repeatForever(.sequence(open)), forKey: "idle")
                part("blink" + suffix)?.runAction(.repeatForever(.sequence(shut)), forKey: "idle")
            }
        }
        for (suffix, sign) in [("L", -1.0), ("R", 1.0)] {
            let out = SCNAction.rotateBy(x: 0, y: 0, z: CGFloat(sign * 0.5), duration: 0.09)
            let back = SCNAction.rotateBy(x: 0, y: 0, z: CGFloat(-sign * 0.5), duration: 0.09)
            let flutter = SCNAction.sequence([out, back, out, back, out, back])
            part("wing" + suffix)?.runAction(.repeatForever(.sequence([.wait(duration: 6.5), flutter])), forKey: "idle")
        }
    }

    static func stopIdle(_ root: SCNNode) {
        root.enumerateHierarchy { node, _ in node.removeAction(forKey: "idle") }
    }

    /// A tap: Pino hops and flaps. With Reduce Motion, just a blink-and-flap in place.
    static func hop(_ root: SCNNode, reduceMotion: Bool) {
        func part(_ name: String) -> SCNNode? { root.childNode(withName: name, recursively: true) }
        if !reduceMotion {
            let rise = SCNAction.moveBy(x: 0, y: 0.3, z: 0, duration: 0.16); rise.timingMode = .easeOut
            let fall = SCNAction.moveBy(x: 0, y: -0.3, z: 0, duration: 0.2); fall.timingMode = .easeIn
            root.runAction(.sequence([rise, fall]), forKey: "hop")
        }
        for (suffix, sign) in [("L", -1.0), ("R", 1.0)] {
            let out = SCNAction.rotateBy(x: 0, y: 0, z: CGFloat(sign * 0.8), duration: 0.07)
            let back = SCNAction.rotateBy(x: 0, y: 0, z: CGFloat(-sign * 0.8), duration: 0.07)
            part("wing" + suffix)?.runAction(.sequence([out, back, out, back]), forKey: "hop")
        }
    }

    // MARK: Building blocks

    private static func node(_ geometry: SCNGeometry, _ colour: UIColor, name: String?, gloss: CGFloat = 0.55) -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = colour
        material.roughness.contents = gloss
        material.metalness.contents = 0
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = name
        return node
    }

    /// The ink outline of the 2D art, as an inverted hull: the same shape a little bigger, showing only its back faces.
    private static func outline(_ geometry: SCNGeometry, scale: SCNVector3, name: String?) -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = ink
        material.cullMode = .front
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = name
        node.scale = SCNVector3(scale.x * 1.035, scale.y * 1.035, scale.z * 1.035)
        return node
    }

    /// A point just on the front of the body or face at (x, y), for eyes, beak and blush.
    private static func surface(_ x: Double, _ y: Double, lift: Double) -> SCNVector3 {
        func z(_ cx: Double, _ cy: Double, _ cz: Double, _ rx: Double, _ ry: Double, _ rz: Double) -> Double {
            let k = 1 - ((x - cx) / rx) * ((x - cx) / rx) - ((y - cy) / ry) * ((y - cy) / ry)
            return k > 0 ? cz + rz * k.squareRoot() : -1
        }
        let body = z(0, 0, 0, 0.62, 0.62 * 1.06, 0.62 * 0.9)
        let face = z(0, 0.12, 0.1, 0.56, 0.56 * 0.85, 0.56 * 0.95)
        return SCNVector3(Float(x), Float(y), Float(max(body, face) + lift))
    }
}

/// Pino's chirp: two quick rising whistles made on the phone (no audio files). Follows Settings → Sounds.
@MainActor
enum PinoChirp {
    private static var player: AVAudioPlayer?
    private static let wav: Data = makeWav()

    static func play() {
        guard BoothAudio.soundOn else { return }
        BoothAudio.prepareSession()
        if player == nil { player = try? AVAudioPlayer(data: wav) }
        player?.currentTime = 0
        player?.play()
    }

    private static func makeWav() -> Data {
        let rate = 22_050
        var samples: [Int16] = []
        for (start, length) in [(0.0, 0.075), (0.105, 0.09)] {
            while Double(samples.count) / Double(rate) < start { samples.append(0) }
            let n = Int(length * Double(rate))
            var phase = 0.0
            for i in 0..<n {
                let t = Double(i) / Double(n)
                let freq = 2600 + 1800 * t * t // a quick upward sweep
                phase += 2 * .pi * freq / Double(rate)
                let envelope = sin(.pi * t) * (1 - 0.3 * t)
                samples.append(Int16(max(-1, min(1, sin(phase) * envelope * 0.45)) * 32_000))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVE".utf8)); data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1)); append(UInt32(rate)); append(UInt32(rate * 2))
        append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(bytes))
        for s in samples { append(s) }
        return data
    }
}

/// Pino in 3D for the welcome and home screens: a transparent SceneKit view with a gentle idle (bob, blink, wing
/// flutter) and a hop and chirp on tap. Still with Reduce Motion (a tap just flaps). Falls back to the 2D `Pino`
/// where Metal or SceneKit can't run, such as SwiftUI previews. Without a size it fills the space it's given.
struct Pino3DView: View {
    var pose: Pino.Pose = .wave
    var size: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hops = 0

    /// Metal is there and this isn't a SwiftUI preview.
    static var isAvailable: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" && GPU.device != nil
    }

    var body: some View {
        GeometryReader { box in
            let side = size ?? min(box.size.width, box.size.height)
            Group {
                if Self.isAvailable {
                    PinoSceneView(pose: Pino3D.Pose(pose), reduceMotion: reduceMotion, hops: hops)
                } else {
                    Pino(pose: pose, size: side)
                }
            }
            .frame(width: side, height: side)
            .frame(width: box.size.width, height: box.size.height)
        }
        .frame(width: size, height: size)
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture {
            hops += 1
            BoothAudio.tap()
            PinoChirp.play()
        }
        .accessibilityElement()
        .accessibilityLabel(Text("pk.pino"))
        .accessibilityHint(Text("pk.pino.tapHint"))
        .accessibilityAddTraits(.isButton)
    }
}

private struct PinoSceneView: UIViewRepresentable {
    let pose: Pino3D.Pose
    let reduceMotion: Bool
    let hops: Int

    final class Coordinator {
        var root: SCNNode?
        var pose: Pino3D.Pose?
        var reduceMotion: Bool?
        var hops = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: nil)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 30
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.isUserInteractionEnabled = false // taps are handled in SwiftUI

        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        camera.position = SCNVector3(0, 0.05, 3.6)
        scene.rootNode.addChildNode(camera)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        // Soft, front-ish light so nothing shadows the eyes (kawaii audit).
        key.light?.intensity = 1000
        key.eulerAngles = SCNVector3(-0.42, -0.38, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 720
        scene.rootNode.addChildNode(fill)

        let root = Pino3D.make(pose: pose)
        root.eulerAngles.y = -0.22 // a three-quarter turn reads as 3D
        scene.rootNode.addChildNode(root)
        view.scene = scene
        view.pointOfView = camera
        context.coordinator.root = root
        context.coordinator.hops = hops
        apply(context.coordinator, view: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        apply(context.coordinator, view: view)
        if hops != context.coordinator.hops, let root = context.coordinator.root {
            context.coordinator.hops = hops
            Pino3D.hop(root, reduceMotion: reduceMotion)
        }
    }

    private func apply(_ c: Coordinator, view: SCNView) {
        guard let root = c.root, c.pose != pose || c.reduceMotion != reduceMotion else { return }
        c.pose = pose
        c.reduceMotion = reduceMotion
        Pino3D.set(pose, on: root)
        if reduceMotion { Pino3D.stopIdle(root) } else { Pino3D.startIdle(root, pose: pose) }
        view.isPlaying = true
    }
}
