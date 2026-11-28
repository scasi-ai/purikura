import PirikuraCore
import SceneKit
import SwiftUI
import UIKit

/// The music bears in 3D (owner request, 28 Nov: "a sticker pack for bear … singing and dancing with music notes …
/// make both 2D and 3D"). An original chubby sitting bear built from SceneKit primitives, styled like Pino: caramel
/// body and head, round ears with cream insides, dot eyes with shines, pink blush, a dark nose and a tiny ω mouth,
/// cream foot pads with three toe beans, and periwinkle over-ear headphones. Rigged with named parts:
///
///     bear ─ bob ─┬ body · tummy · footL/footR (pads, beans)
///                 ├ head ─ muzzle · nose · mouth · singing (open mouth, tongue) · eyeL/eyeR · happyL/happyR (^ ^)
///                 │        · blushL/blushR · earL/earR · headphones (band, cupL, cupR)
///                 ├ armL · armR   (pivots at the shoulders: z lifts, x brings forward)
///                 ├ prop          (mic, guitar or DJ deck)
///                 └ notes ─ note0 · note1 · note2   (extruded ♪ shapes)
///
/// Animation is a pure function of the moment in the loop (`set(_:on:t:)`), so the canvas, the animated sheet video
/// and the cached renders all agree; `t == nil` is the still pose used in exported sheets and under Reduce Motion.
@MainActor
enum Bear3D {
    enum Pose: String, CaseIterable, Identifiable {
        /// The headline pose first: standing and singing into a mic, waving (owner reference, 28 Nov).
        case sing, bop, dance, spin, guitar, dj, dosa
        var id: String { rawValue }
        var title: LocalizedStringKey { LocalizedStringKey("pk.bear.pose." + rawValue) }
    }


    private static let fur = UIColor(red: 0.78, green: 0.53, blue: 0.32, alpha: 1)        // warm caramel
    private static let cream = UIColor(red: 1, green: 0.92, blue: 0.8, alpha: 1)
    static let ink = UIColor(red: 0.24, green: 0.16, blue: 0.14, alpha: 1)
    private static let blush = UIColor(red: 1, green: 0.6, blue: 0.68, alpha: 1)
    private static let bean = UIColor(red: 0.98, green: 0.72, blue: 0.72, alpha: 1)
    static let phones = UIColor(red: 0.66, green: 0.72, blue: 1, alpha: 1)        // periwinkle
    static let cushion = UIColor(red: 0.49, green: 0.55, blue: 0.84, alpha: 1)
    private static let noteTones = [UIColor(red: 1, green: 0.31, blue: 0.6, alpha: 1),
                                    UIColor(red: 0.54, green: 0.42, blue: 1, alpha: 1),
                                    UIColor(red: 0.24, green: 0.78, blue: 0.7, alpha: 1)]

    // Body and head as ellipsoids (centre, radii), shared with the surface helper.
    private static let headCentre = SCNVector3(0, 0.36, 0)
    private static let headRadii = (x: 0.5, y: 0.44, z: 0.44)

    static func make(pose: Pose) -> SCNNode {
        let root = SCNNode(); root.name = "bear"
        let bob = SCNNode(); bob.name = "bob"
        root.addChildNode(bob)

        bob.addChildNode(ellipsoid(0.5, 0.48, 0.44, fur, at: SCNVector3(0, -0.32, 0), name: "body", outlined: true))
        bob.addChildNode(ellipsoid(0.28, 0.26, 0.16, cream, at: SCNVector3(0, -0.36, 0.3), name: "tummy"))

        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let foot = SCNNode(); foot.name = "foot" + suffix
            foot.position = SCNVector3(Float(side * 0.25), -0.74, 0.28)
            foot.addChildNode(ellipsoid(0.17, 0.13, 0.2, fur, at: SCNVector3(0, 0, 0), name: nil, outlined: true))
            foot.addChildNode(ellipsoid(0.1, 0.075, 0.03, cream, at: SCNVector3(0, -0.02, 0.19), name: nil))
            for (k, dx) in [-0.075, 0.0, 0.075].enumerated() {
                let beanNode = ellipsoid(0.034, 0.03, 0.02, bean, at: SCNVector3(Float(dx), k == 1 ? 0.085 : 0.07, 0.175), name: nil)
                foot.addChildNode(beanNode)
            }
            bob.addChildNode(foot)

            let arm = SCNNode(); arm.name = "arm" + suffix
            arm.position = SCNVector3(Float(side * 0.42), -0.12, 0.05)
            arm.addChildNode(ellipsoid(0.13, 0.24, 0.13, fur, at: SCNVector3(0, -0.18, 0.02), name: nil, outlined: true))
            arm.addChildNode(ellipsoid(0.07, 0.06, 0.03, cream, at: SCNVector3(0, -0.33, 0.1), name: nil))
            bob.addChildNode(arm)
        }

        let head = SCNNode(); head.name = "head"
        head.position = headCentre
        head.scale = SCNVector3(1.07, 1.07, 1.07) // kawaii: a slightly bigger head
        bob.addChildNode(head)
        head.addChildNode(ellipsoid(headRadii.x, headRadii.y, headRadii.z, fur, at: SCNVector3(0, 0, 0), name: "skull", outlined: true))
        head.addChildNode(ellipsoid(0.19, 0.13, 0.12, cream, at: SCNVector3(0, -0.12, 0.34), name: "muzzle"))
        head.addChildNode(ellipsoid(0.055, 0.038, 0.03, ink, at: SCNVector3(0, -0.07, 0.455), name: "nose", gloss: 0.2))
        let mouth = Toon3D.node(SCNShape(path: UIBezierPath(cgPath: omegaPath()), extrusionDepth: 0.012), ink, name: "mouth")
        mouth.position = SCNVector3(0, -0.15, 0.452)
        head.addChildNode(mouth)
        // The singing mouth: wide open, dark, with a pink tongue.
        let singing = SCNNode(); singing.name = "singing"
        singing.position = SCNVector3(0, -0.175, 0.44)
        singing.addChildNode(ellipsoid(0.065, 0.06, 0.03, UIColor(red: 0.45, green: 0.12, blue: 0.16, alpha: 1), at: SCNVector3(0, 0, 0), name: nil, gloss: 0.4))
        singing.addChildNode(ellipsoid(0.042, 0.026, 0.02, UIColor(red: 1, green: 0.5, blue: 0.6, alpha: 1), at: SCNVector3(0, -0.028, 0.016), name: nil, gloss: 0.4))
        singing.isHidden = true
        head.addChildNode(singing)
        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let eye = SCNNode(); eye.name = "eye" + suffix
            eye.position = onHead(side * 0.19, 0.06, lift: 0)
            eye.addChildNode(Toon3D.kawaiiEye(radius: 0.075))
            head.addChildNode(eye)
            // Happy closed eyes: ^ ^.
            let happy = SCNNode(); happy.name = "happy" + suffix
            happy.position = onHead(side * 0.19, 0.06, lift: 0.008)
            for lean in [-1.0, 1.0] {
                let stroke = Toon3D.node(SCNCapsule(capRadius: 0.016, height: 0.08), ink, name: nil)
                stroke.position = SCNVector3(Float(lean * 0.028), -0.01, 0)
                stroke.eulerAngles.z = Float(lean * 0.95)
                happy.addChildNode(stroke)
            }
            happy.isHidden = true
            head.addChildNode(happy)
            let cheek = ellipsoid(0.08, 0.05, 0.025, blush, at: onHead(side * 0.3, -0.08, lift: -0.004), name: "blush" + suffix)
            cheek.geometry?.firstMaterial?.transparency = 0.8
            head.addChildNode(cheek)
            let ear = SCNNode(); ear.name = "ear" + suffix
            ear.position = SCNVector3(Float(side * 0.32), 0.34, 0.04)
            ear.addChildNode(ellipsoid(0.15, 0.15, 0.09, fur, at: SCNVector3(0, 0, 0), name: nil, outlined: true))
            ear.addChildNode(ellipsoid(0.09, 0.09, 0.03, cream, at: SCNVector3(0, -0.005, 0.07), name: nil))
            head.addChildNode(ear)
        }
        head.addChildNode(headphones())

        let prop = SCNNode(); prop.name = "prop"
        bob.addChildNode(prop)
        let notes = SCNNode(); notes.name = "notes"
        // The singer's notes are periwinkle like its mic (owner reference); the others are candy colours.
        let tones = pose == .sing ? [phones, cushion, phones] : noteTones
        for k in 0..<3 {
            let path = k == 1 ? beamedNotePath() : notePath()
            let note = Toon3D.node(SCNShape(path: UIBezierPath(cgPath: path), extrusionDepth: 0.06), tones[k], name: "note\(k)", gloss: 0.3)
            (note.geometry as? SCNShape)?.chamferRadius = 0.015
            note.scale = SCNVector3(0.75, 0.75, 0.75)
            notes.addChildNode(note)
        }
        root.addChildNode(notes)

        build(pose, prop: prop)
        set(pose, on: root, t: nil)
        return root
    }

    /// Poses the bear at a moment `t` (0..<1) of its loop, or still when nil.
    static func set(_ pose: Pose, on root: SCNNode, t: Double?) {
        func part(_ name: String) -> SCNNode? { root.childNode(withName: name, recursively: true) }
        let still = t == nil
        let time = t ?? 0.12
        let beat = sin(2 * .pi * 4 * time)              // four bops a loop
        let sway = sin(2 * .pi * 2 * time)
        // Arms: (pitch forward, roll up) per side.
        var armL = (x: 0.0, z: -0.25), armR = (x: 0.0, z: 0.25)
        var tilt = 0.12, yaw = 0.0
        switch pose {
        case .bop: armL = (-0.2, -2.75); armR = (-0.2, 2.75)
        case .sing: armL = (-0.15, -2.3 + 0.3 * sway); armR = (-1.5, -0.6); tilt = -0.08 + 0.06 * sway
        case .dance: armL = (0, -2.4 + 0.25 * sway); armR = (0, 2.4 + 0.25 * sway); tilt = 0.16 * sway
        case .spin: armL = (0, -1.4); armR = (0, 1.4); yaw = still ? 0.55 : 2 * .pi * time
        case .guitar: armL = (-1.0, 0.5); armR = (-0.9, -0.35 + 0.2 * beat)
        case .dj: armL = (-1.15, 0.3); armR = (-1.15 + 0.15 * beat, -0.3)
        case .dosa:
            // One paw by the leaf, the other bringing a piece of dosa up to the mouth.
            let p = Food3D.lift(t)
            armL = (-0.95, 0.35); armR = (-0.95 - 0.6 * p, -0.3 - 0.25 * p)
        }
        if pose != .dance { tilt += 0.1 * sway }
        part("armL")?.eulerAngles = SCNVector3(Float(armL.x), 0, Float(armL.z))
        part("armR")?.eulerAngles = SCNVector3(Float(armR.x), 0, Float(armR.z))
        // A gentle upward tilt (kawaii), bopping on the beat.
        part("head")?.eulerAngles = SCNVector3(Float(-0.08 - 0.07 * max(0, beat)), 0, Float(tilt))
        part("bob")?.position = SCNVector3(0, Float(0.035 * abs(beat)), 0)
        part("earL")?.eulerAngles.z = Float(0.06 * beat)
        part("earR")?.eulerAngles.z = Float(-0.06 * beat)
        root.eulerAngles.y = Float(yaw)
        // The singer stands (feet under the body, pads showing), sings with ^ ^ eyes and an open mouth, no headphones.
        let singer = pose == .sing
        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            part("foot" + suffix)?.position = singer ? SCNVector3(Float(side * 0.2), -0.88, 0.1) : SCNVector3(Float(side * 0.25), -0.74, 0.28)
            part("foot" + suffix)?.eulerAngles.x = singer ? 0.45 : 0
            part("eye" + suffix)?.isHidden = singer || pose == .dosa
            part("happy" + suffix)?.isHidden = !(singer || pose == .dosa)
        }
        part("mouth")?.isHidden = singer
        part("singing")?.isHidden = !singer
        part("headphones")?.isHidden = singer
        if singer, let mouth = part("singing") {
            let open = still ? 1.0 : 0.8 + 0.25 * abs(beat)
            mouth.scale = SCNVector3(1, Float(open), 1)
        }
        if pose == .dosa {
            // Happy ^ ^ eyes, a little round "nom" while the bite is at the mouth, and a happy bob.
            let nom = Food3D.animate(root: root, t: t, dishAt: dosaDishAt, mouthAt: SCNVector3(0, 0.18, 0.47), slurp: false)
            part("singing")?.isHidden = !nom
            part("singing")?.scale = SCNVector3(0.65, 0.6, 1)
            part("mouth")?.isHidden = nom
            part("bob")?.position.y = Float(still ? 0 : 0.03 * abs(sin(2 * .pi * 2 * time)))
        }
        // Notes rise and fade; still, they hang around the bear.
        let bases: [(x: Double, phase: Double)] = [(-0.8, 0.15), (0.78, 0.5), (-0.62, 0.8)]
        for k in 0..<3 {
            guard let note = part("note\(k)") else { continue }
            let p = still ? [0.35, 0.6, 0.85][k] : (time + bases[k].phase).truncatingRemainder(dividingBy: 1)
            note.position = SCNVector3(Float(bases[k].x + 0.08 * sin(2 * .pi * (p + Double(k) * 0.3))), Float(0.1 + 0.85 * p), 0.15)
            note.eulerAngles.z = Float(0.3 * sin(2 * .pi * (p + Double(k) * 0.2)))
            note.opacity = still ? 1 : CGFloat(min(1, 4 * p) * min(1, 4 * (1 - p)))
        }
    }

    // MARK: Props

    /// The banana-leaf plate sits in front of the bear's feet.
    static let dosaDishAt = SCNVector3(0, -0.62, 0.66)

    private static func build(_ pose: Pose, prop: SCNNode) {
        switch pose {
        case .sing:
            // A dark grey mesh ball on a periwinkle handle, held up to the mouth.
            let mic = SCNNode(); mic.name = "mic"
            mic.addChildNode(Toon3D.node(SCNCylinder(radius: 0.036, height: 0.26), phones, name: nil, gloss: 0.35))
            let ball = Toon3D.node(SCNSphere(radius: 0.072), UIColor(white: 0.3, alpha: 1), name: nil, gloss: 0.5)
            ball.geometry?.firstMaterial?.metalness.contents = 0.5
            ball.position.y = 0.16
            mic.addChildNode(ball)
            let ring = Toon3D.node(SCNCylinder(radius: 0.05, height: 0.025), cushion, name: nil)
            ring.position.y = 0.1
            mic.addChildNode(ring)
            mic.position = SCNVector3(0.17, 0.0, 0.56)
            mic.eulerAngles = SCNVector3(-0.4, 0, 0.5)
            prop.addChildNode(mic)
        case .guitar:
            let guitar = SCNNode()
            let red = UIColor(red: 0.88, green: 0.38, blue: 0.29, alpha: 1)
            guitar.addChildNode(ellipsoid(0.2, 0.17, 0.06, red, at: SCNVector3(0, -0.06, 0), name: nil, outlined: true))
            guitar.addChildNode(ellipsoid(0.15, 0.13, 0.06, red, at: SCNVector3(0, 0.15, 0), name: nil, outlined: true))
            guitar.addChildNode(ellipsoid(0.05, 0.05, 0.01, ink, at: SCNVector3(0, 0.05, 0.06), name: nil))
            let neck = Toon3D.node(SCNBox(width: 0.06, height: 0.5, length: 0.03, chamferRadius: 0.01), cream, name: nil)
            neck.position = SCNVector3(0, 0.48, 0.02)
            guitar.addChildNode(neck)
            guitar.position = SCNVector3(0, -0.36, 0.48)
            guitar.eulerAngles.z = -0.95
            prop.addChildNode(guitar)
        case .dj:
            let deck = Toon3D.node(SCNBox(width: 0.95, height: 0.14, length: 0.42, chamferRadius: 0.04),
                                   UIColor(red: 0.23, green: 0.21, blue: 0.31, alpha: 1), name: nil, gloss: 0.4)
            deck.position = SCNVector3(0, -0.5, 0.62)
            prop.addChildNode(deck)
            for side in [-1.0, 1.0] {
                let record = Toon3D.node(SCNCylinder(radius: 0.16, height: 0.02), ink, name: nil, gloss: 0.25)
                record.position = SCNVector3(Float(side * 0.23), -0.42, 0.64)
                prop.addChildNode(record)
                let label = Toon3D.node(SCNCylinder(radius: 0.05, height: 0.024), noteTones[side < 0 ? 0 : 1], name: nil)
                label.position = record.position
                prop.addChildNode(label)
            }
        case .dosa:
            let dish = Food3D.dosa()
            dish.position = dosaDishAt
            prop.addChildNode(dish)
            prop.addChildNode(Food3D.dosaBite())
        case .bop, .dance, .spin:
            break
        }
    }

    // MARK: Parts

    static func headphones() -> SCNNode {
        let set = SCNNode(); set.name = "headphones"
        let band = UIBezierPath()
        band.move(to: CGPoint(x: -0.5, y: 0.02))
        band.addQuadCurve(to: CGPoint(x: 0.5, y: 0.02), controlPoint: CGPoint(x: 0, y: 1.0))
        let stroked = band.cgPath.copy(strokingWithWidth: 0.075, lineCap: .round, lineJoin: .round, miterLimit: 2)
        let shape = SCNShape(path: UIBezierPath(cgPath: stroked), extrusionDepth: 0.09)
        shape.chamferRadius = 0.02
        let bandNode = Toon3D.node(shape, phones, name: "band", gloss: 0.35)
        bandNode.position.z = -0.08
        set.addChildNode(bandNode)
        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let cup = SCNNode(); cup.name = "cup" + suffix
            cup.position = SCNVector3(Float(side * 0.5), 0, 0)
            let shell = Toon3D.node(SCNCylinder(radius: 0.15, height: 0.1), phones, name: nil, gloss: 0.35)
            shell.eulerAngles.z = .pi / 2
            cup.addChildNode(shell)
            let pad = Toon3D.node(SCNCylinder(radius: 0.125, height: 0.04), cushion, name: nil)
            pad.eulerAngles.z = .pi / 2
            pad.position.x = Float(-side * 0.06)
            cup.addChildNode(pad)
            set.addChildNode(cup)
        }
        return set
    }

    static func ellipsoid(_ rx: Double, _ ry: Double, _ rz: Double, _ colour: UIColor, at position: SCNVector3,
                                  name: String?, gloss: CGFloat = 0.6, outlined: Bool = false) -> SCNNode {
        let node = Toon3D.node(SCNSphere(radius: 1), colour, name: name, gloss: gloss)
        node.scale = SCNVector3(Float(rx), Float(ry), Float(rz))
        node.position = position
        guard outlined else { return node }
        let holder = SCNNode()
        holder.name = name
        node.name = nil
        holder.position = position
        node.position = SCNVector3(0, 0, 0)
        holder.addChildNode(node)
        holder.addChildNode(Toon3D.outline(SCNSphere(radius: 1), scale: node.scale))
        return holder
    }

    /// A point on the front of the head at (x, y), head space.
    private static func onHead(_ x: Double, _ y: Double, lift: Double) -> SCNVector3 {
        let k = 1 - (x / headRadii.x) * (x / headRadii.x) - (y / headRadii.y) * (y / headRadii.y)
        return SCNVector3(Float(x), Float(y), Float(headRadii.z * max(0, k).squareRoot() + lift))
    }

    /// ω: two little bumps, as a filled outline.
    static func omegaPath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -0.07, y: 0.015))
        p.addQuadCurve(to: CGPoint(x: 0, y: 0.01), control: CGPoint(x: -0.04, y: -0.05))
        p.addQuadCurve(to: CGPoint(x: 0.07, y: 0.015), control: CGPoint(x: 0.04, y: -0.05))
        return p.copy(strokingWithWidth: 0.016, lineCap: .round, lineJoin: .round, miterLimit: 2)
    }

    /// ♫: two heads with stems, joined by a beam.
    static func beamedNotePath() -> CGPath {
        var tilt = CGAffineTransform(rotationAngle: 0.35)
        let left = CGPath(ellipseIn: CGRect(x: -0.25, y: -0.08, width: 0.22, height: 0.17), transform: &tilt)
        let right = CGPath(ellipseIn: CGRect(x: 0.06, y: -0.02, width: 0.22, height: 0.17), transform: &tilt)
        let stems = CGMutablePath()
        stems.addRect(CGRect(x: -0.08, y: -0.02, width: 0.04, height: 0.44))
        stems.addRect(CGRect(x: 0.2, y: 0.05, width: 0.04, height: 0.44))
        let beam = CGMutablePath()
        beam.move(to: CGPoint(x: -0.08, y: 0.36)); beam.addLine(to: CGPoint(x: 0.24, y: 0.43))
        beam.addLine(to: CGPoint(x: 0.24, y: 0.5)); beam.addLine(to: CGPoint(x: -0.08, y: 0.43)); beam.closeSubpath()
        return left.union(right).union(stems).union(beam)
    }

    /// ♪: an oval head, a stem and a flag, joined into one outline.
    static func notePath() -> CGPath {
        var tilt = CGAffineTransform(rotationAngle: 0.35)
        let head = CGPath(ellipseIn: CGRect(x: -0.13, y: -0.1, width: 0.26, height: 0.2), transform: &tilt)
        let stem = CGPath(rect: CGRect(x: 0.085, y: 0, width: 0.045, height: 0.48), transform: nil)
        let flag = CGMutablePath()
        flag.move(to: CGPoint(x: 0.11, y: 0.46))
        flag.addQuadCurve(to: CGPoint(x: 0.3, y: 0.2), control: CGPoint(x: 0.3, y: 0.4))
        let flagStroke = flag.copy(strokingWithWidth: 0.05, lineCap: .round, lineJoin: .round, miterLimit: 2)
        return head.union(stem).union(flagStroke)
    }
}

/// Shared toon building blocks for the code-built characters.
@MainActor
enum Toon3D {
    /// The kawaii eye every character shares (owner audit, 29 Nov): a big round glossy dot with two highlights,
    /// a large one up and to the left and a small one down and to the right.
    static func kawaiiEye(radius r: Double, colour: UIColor = Bear3D.ink) -> SCNNode {
        let eye = SCNNode()
        let dot = node(SCNSphere(radius: 1), colour, name: nil, gloss: 0.1)
        dot.scale = SCNVector3(Float(r), Float(r * 1.12), Float(r * 0.55))
        eye.addChildNode(dot)
        for (size, x, y) in [(0.38, -0.3, 0.38), (0.18, 0.33, -0.3)] {
            let shine = node(SCNSphere(radius: 1), .white, name: nil)
            shine.geometry?.firstMaterial?.emission.contents = UIColor.white
            shine.scale = SCNVector3(Float(r * size), Float(r * size), Float(r * size * 0.6))
            shine.position = SCNVector3(Float(r * x), Float(r * y), Float(r * 0.5))
            eye.addChildNode(shine)
        }
        return eye
    }

    static func node(_ geometry: SCNGeometry, _ colour: UIColor, name: String?, gloss: CGFloat = 0.55) -> SCNNode {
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

    /// An ink outline as an inverted hull (the same shape a little bigger, back faces only).
    static func outline(_ geometry: SCNGeometry, scale: SCNVector3) -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: 0.24, green: 0.16, blue: 0.14, alpha: 1)
        material.cullMode = .front
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.scale = SCNVector3(scale.x * 1.04, scale.y * 1.04, scale.z * 1.04)
        return node
    }
}

extension RakugakiDocument.Item {
    /// Every 3D sticker moves on the live canvas and in the animated sheet (owner: "make all of the stickers
    /// (mainly the 3D ones) animated"): characters play their idle loops, puffy stickers and props their own motion.
    var isAnimated3D: Bool {
        if case .model3D = content { true } else { false }
    }
}
