import PirikuraCore
import SceneKit
import SwiftUI
import UIKit

/// The 3D cats and dogs (owner requests, 28 Nov: "a sticker pack for cat too, 2D and 3D" and "a dog pack in 2D and
/// 3D"). One original chubby kawaii pet rig built from SceneKit primitives, styled like Pino and the bear, with looks
/// for cat coats (cream, orange tabby, grey, tuxedo, calico) and dog breeds (shiba, corgi, golden, pug): pointed or
/// floppy ears, muzzle length, tail shape, colours and patches.
///
///     pet ─ bob ─┬ body (+ outline) · belly · patches · footL/footR (pads, beans)
///                ├ head ─ skull · muzzle (cheeks or snout) · nose · mouth · singing · tongue · whiskers
///                │        · eyeL/eyeR · blinkL/blinkR · happyL/happyR · blushL/blushR · earL/earR · headphones
///                ├ armL · armR       (pivots at the shoulders: z lifts, x brings forward)
///                ├ tail ─ seg0 ─ seg1 ─ …   (a chain, so it curls and swishes)
///                └ prop              (mic or ball)
///     notes ─ note0 · note1 · note2  (singing and dancing)
///
/// Like the bear, every moment is a pure function of the loop (`set(_:_:on:t:)`); `t == nil` is the still pose
/// used in exports and under Reduce Motion.
@MainActor
enum Pet3D {
    enum Species: String, CaseIterable { case cat, dog, bunny, panda }

    enum Pose: String, CaseIterable, Identifiable {
        case sit, lucky, loaf, stretch, bow, ball, highfive, sing, dance, hop, carrot, bamboo, roll, hug, wave, ramen, biryani
        var id: String { rawValue }
    }

    enum Coat: String, CaseIterable, Identifiable {
        case cream, tabby, grey, tuxedo, calico
        case shiba, corgi, golden, pug
        case snow, custard, smoke, cocoa, dutch
        case panda, redPanda
        var id: String { rawValue }
        var title: LocalizedStringKey { LocalizedStringKey("pk.pet.coat." + rawValue) }
        /// A swatch colour for the picker.
        @MainActor var swatch: Color { Color(uiColor: Pet3D.look(self).fur) }
    }

    static let catPoses: [Pose] = [.sit, .lucky, .loaf, .stretch, .sing, .dance]
    static let dogPoses: [Pose] = [.sit, .bow, .ball, .highfive, .sing, .dance]
    static let catCoats: [Coat] = [.cream, .tabby, .grey, .tuxedo, .calico]
    static let dogCoats: [Coat] = [.shiba, .corgi, .golden, .pug]
    static let bunnyPoses: [Pose] = [.sit, .hop, .loaf, .carrot, .sing, .dance]
    static let bunnyCoats: [Coat] = [.snow, .custard, .smoke, .cocoa, .dutch]
    static let pandaPoses: [Pose] = [.bamboo, .ramen, .biryani, .roll, .hug, .sing, .dance, .wave]
    static let pandaCoats: [Coat] = [.panda, .redPanda]

    static func title(_ species: Species, _ pose: Pose) -> LocalizedStringKey {
        LocalizedStringKey("pk." + species.rawValue + ".pose." + pose.rawValue)
    }

    // MARK: Looks

    enum Ears { case pointed(Double), floppy, upright, lop, round }
    enum Tail { case wrap, curl, stub, long, puff }

    struct Patch {
        var onHead: Bool
        var centre: SCNVector3
        var radii: (Double, Double, Double)
        var colour: UIColor
    }

    struct Look {
        var fur: UIColor
        var belly: UIColor
        var innerEar: UIColor
        var nose: UIColor
        var bean: UIColor
        var ears: Ears
        /// How far the snout comes forward (cats have cheeks instead).
        var muzzle: Double
        var mask: UIColor?
        var tail: Tail
        var patches: [Patch] = []
        var whiskers = false
        /// A pale ring behind the eyes, so dot eyes show on dark fur.
        var eyeRing = false
        var shortLegs = false
        /// Bunnies: long hind feet (no teeth showing: kawaii audit).
        var bunny = false
        /// Pandas: arms and legs, ears and eye patches in their own colours, cheeks apart from the tummy, tail rings.
        var limbs: UIColor? = nil
        var earColour: UIColor? = nil
        var eyePatch: UIColor? = nil
        var cheeks: UIColor? = nil
        var tailRing: UIColor? = nil
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

    static func look(_ coat: Coat) -> Look {
        let pink = rgb(1, 0.7, 0.75), creamy = rgb(1, 0.95, 0.86), white = rgb(1, 0.98, 0.95)
        let catNose = rgb(1, 0.55, 0.62), dogNose = rgb(0.2, 0.14, 0.13)
        switch coat {
        case .cream:
            return Look(fur: rgb(1, 0.9, 0.74), belly: white, innerEar: pink, nose: catNose, bean: pink, ears: .pointed(1.25), muzzle: 0,
                        mask: nil, tail: .wrap, whiskers: true)
        case .tabby:
            let stripe = rgb(0.85, 0.44, 0.17)
            return Look(fur: rgb(0.98, 0.63, 0.3), belly: creamy, innerEar: pink, nose: catNose, bean: pink, ears: .pointed(1.25), muzzle: 0,
                        mask: nil, tail: .wrap,
                        // Forehead stripes sit high and small, well clear of the eyes, so they never read as a frown.
                        patches: [Patch(onHead: true, centre: SCNVector3(0, 0.4, 0.06), radii: (0.032, 0.07, 0.04), colour: stripe),
                                  Patch(onHead: true, centre: SCNVector3(-0.13, 0.39, 0.02), radii: (0.026, 0.055, 0.04), colour: stripe),
                                  Patch(onHead: true, centre: SCNVector3(0.13, 0.39, 0.02), radii: (0.026, 0.055, 0.04), colour: stripe),
                                  Patch(onHead: false, centre: SCNVector3(-0.44, -0.2, 0.08), radii: (0.05, 0.03, 0.16), colour: stripe),
                                  Patch(onHead: false, centre: SCNVector3(0.44, -0.2, 0.08), radii: (0.05, 0.03, 0.16), colour: stripe),
                                  Patch(onHead: false, centre: SCNVector3(-0.43, -0.36, 0.08), radii: (0.05, 0.03, 0.16), colour: stripe),
                                  Patch(onHead: false, centre: SCNVector3(0.43, -0.36, 0.08), radii: (0.05, 0.03, 0.16), colour: stripe)],
                        whiskers: true)
        case .grey:
            return Look(fur: rgb(0.64, 0.66, 0.73), belly: rgb(0.92, 0.92, 0.95), innerEar: pink, nose: catNose, bean: pink,
                        ears: .pointed(1.25), muzzle: 0, mask: nil, tail: .wrap, whiskers: true)
        case .tuxedo:
            return Look(fur: rgb(0.22, 0.21, 0.26), belly: white, innerEar: pink, nose: catNose, bean: pink, ears: .pointed(1.25), muzzle: 0,
                        mask: nil, tail: .wrap, whiskers: true, eyeRing: true)
        case .calico:
            return Look(fur: white, belly: white, innerEar: pink, nose: catNose, bean: pink, ears: .pointed(1.25), muzzle: 0, mask: nil,
                        tail: .wrap,
                        patches: [Patch(onHead: true, centre: SCNVector3(-0.24, 0.24, 0.16), radii: (0.18, 0.16, 0.2), colour: rgb(0.97, 0.6, 0.27)),
                                  Patch(onHead: true, centre: SCNVector3(0.26, 0.26, 0.1), radii: (0.15, 0.13, 0.18), colour: rgb(0.27, 0.24, 0.24)),
                                  Patch(onHead: false, centre: SCNVector3(0.3, -0.12, -0.05), radii: (0.24, 0.2, 0.3), colour: rgb(0.97, 0.6, 0.27)),
                                  Patch(onHead: false, centre: SCNVector3(-0.28, -0.42, -0.1), radii: (0.22, 0.18, 0.28), colour: rgb(0.27, 0.24, 0.24))],
                        whiskers: true)
        case .shiba:
            return Look(fur: rgb(0.9, 0.58, 0.3), belly: creamy, innerEar: creamy, nose: dogNose, bean: rgb(0.45, 0.3, 0.26), ears: .pointed(0.95),
                        muzzle: 0.14, mask: creamy, tail: .curl,
                        patches: [Patch(onHead: true, centre: SCNVector3(-0.2, -0.13, 0.27), radii: (0.15, 0.11, 0.14), colour: creamy),
                                  Patch(onHead: true, centre: SCNVector3(0.2, -0.13, 0.27), radii: (0.15, 0.11, 0.14), colour: creamy)])
        case .corgi:
            return Look(fur: rgb(0.94, 0.6, 0.3), belly: white, innerEar: rgb(1, 0.78, 0.74), nose: dogNose, bean: rgb(0.45, 0.3, 0.26),
                        ears: .pointed(1.3), muzzle: 0.12, mask: white, tail: .stub,
                        patches: [Patch(onHead: true, centre: SCNVector3(-0.2, -0.13, 0.27), radii: (0.15, 0.11, 0.14), colour: white),
                                  Patch(onHead: true, centre: SCNVector3(0.2, -0.13, 0.27), radii: (0.15, 0.11, 0.14), colour: white),
                                  Patch(onHead: true, centre: SCNVector3(0, 0.12, 0.38), radii: (0.04, 0.16, 0.06), colour: white)],
                        shortLegs: true)
        case .golden:
            return Look(fur: rgb(0.96, 0.77, 0.43), belly: rgb(1, 0.9, 0.7), innerEar: rgb(0.86, 0.6, 0.3), nose: dogNose,
                        bean: rgb(0.45, 0.3, 0.26), ears: .floppy, muzzle: 0.13, mask: rgb(1, 0.88, 0.66), tail: .long)
        case .snow, .custard, .smoke, .cocoa, .dutch:
            let fur: UIColor, belly: UIColor, ears: Ears
            var patches: [Patch] = []
            switch coat {
            case .snow: fur = white; belly = white; ears = .upright
            case .custard: fur = rgb(1, 0.91, 0.72); belly = white; ears = .lop
            case .smoke: fur = rgb(0.7, 0.71, 0.77); belly = rgb(0.93, 0.93, 0.96); ears = .upright
            case .cocoa: fur = rgb(0.68, 0.48, 0.34); belly = creamy; ears = .lop
            default:
                // Dutch: dark cheeks, ears and back half, a white blaze and white front.
                fur = rgb(0.36, 0.3, 0.3); belly = white; ears = .upright
                patches = [Patch(onHead: true, centre: SCNVector3(0, -0.02, 0.24), radii: (0.16, 0.36, 0.22), colour: white),
                           Patch(onHead: true, centre: SCNVector3(0, -0.2, 0.22), radii: (0.26, 0.15, 0.22), colour: white),
                           Patch(onHead: false, centre: SCNVector3(0, -0.06, 0), radii: (0.468, 0.2, 0.428), colour: white)]
            }
            return Look(fur: fur, belly: belly, innerEar: pink, nose: rgb(1, 0.6, 0.68), bean: pink, ears: ears, muzzle: 0, mask: nil,
                        tail: .puff, patches: patches, whiskers: true, bunny: true)
        case .panda:
            let black = rgb(0.17, 0.16, 0.18)
            return Look(fur: white, belly: white, innerEar: black, nose: black, bean: rgb(0.45, 0.42, 0.45), ears: .round, muzzle: 0, mask: nil,
                        tail: .puff,
                        patches: [Patch(onHead: false, centre: SCNVector3(0, -0.12, 0), radii: (0.468, 0.13, 0.428), colour: black)],
                        limbs: black, earColour: black, eyePatch: black)
        case .redPanda:
            let rust = rgb(0.83, 0.38, 0.17), dark = rgb(0.27, 0.16, 0.13)
            return Look(fur: rust, belly: dark, innerEar: white, nose: dark, bean: rgb(0.5, 0.36, 0.3), ears: .pointed(1.05), muzzle: 0, mask: nil,
                        tail: .long,
                        // Round brow dots, not flat bars, so the face never looks cross.
                        patches: [Patch(onHead: true, centre: SCNVector3(-0.16, 0.21, 0.31), radii: (0.045, 0.04, 0.035), colour: white),
                                  Patch(onHead: true, centre: SCNVector3(0.16, 0.21, 0.31), radii: (0.045, 0.04, 0.035), colour: white)],
                        limbs: dark, cheeks: white, tailRing: rgb(0.62, 0.26, 0.11))
        case .pug:
            return Look(fur: rgb(0.93, 0.82, 0.62), belly: rgb(0.97, 0.89, 0.74), innerEar: rgb(0.25, 0.2, 0.2), nose: dogNose,
                        bean: rgb(0.4, 0.3, 0.27), ears: .floppy, muzzle: 0.04, mask: rgb(0.3, 0.25, 0.24), tail: .curl)
        }
    }

    // MARK: Building

    private static let headRadii = (x: 0.48, y: 0.41, z: 0.42)

    static func make(species: Species, pose: Pose, coat: Coat) -> SCNNode {
        let look = Self.look(coat)
        let root = SCNNode(); root.name = "pet"
        if look.shortLegs { let marker = SCNNode(); marker.name = "shortLegs"; root.addChildNode(marker) }
        let bob = SCNNode(); bob.name = "bob"
        root.addChildNode(bob)

        let body = Bear3D.ellipsoid(0.46, 0.46, 0.42, look.fur, at: SCNVector3(0, -0.32, 0), name: "body", outlined: true)
        body.addChildNode(Bear3D.ellipsoid(0.27, 0.27, 0.15, look.belly, at: SCNVector3(0, -0.05, 0.31), name: "belly"))
        for patch in look.patches where !patch.onHead {
            body.addChildNode(Bear3D.ellipsoid(patch.radii.0, patch.radii.1, patch.radii.2, patch.colour,
                                               at: SCNVector3(patch.centre.x, patch.centre.y + 0.32, patch.centre.z), name: nil))
        }
        bob.addChildNode(body)

        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let foot = SCNNode(); foot.name = "foot" + suffix
            let long = look.bunny ? 0.08 : 0
            foot.addChildNode(Bear3D.ellipsoid(0.15, 0.12, 0.19 + long, look.limbs ?? (coat == .tuxedo || coat == .dutch ? look.belly : look.fur), at: SCNVector3(0, 0, Float(long * 0.5)), name: nil, outlined: true))
            foot.addChildNode(Bear3D.ellipsoid(0.085, 0.065, 0.03, look.bean, at: SCNVector3(0, -0.02, Float(0.18 + long)), name: nil))
            for (k, dx) in [-0.065, 0.0, 0.065].enumerated() {
                foot.addChildNode(Bear3D.ellipsoid(0.03, 0.027, 0.02, look.bean, at: SCNVector3(Float(dx), k == 1 ? 0.075 : 0.062, Float(0.165 + long)), name: nil))
            }
            bob.addChildNode(foot)

            let arm = SCNNode(); arm.name = "arm" + suffix
            let paw = look.limbs ?? (coat == .tuxedo ? look.belly : look.fur)
            arm.addChildNode(Bear3D.ellipsoid(0.12, 0.23, 0.12, look.limbs ?? look.fur, at: SCNVector3(0, -0.17, 0.02), name: nil, outlined: true))
            arm.addChildNode(Bear3D.ellipsoid(0.11, 0.08, 0.11, paw, at: SCNVector3(0, -0.33, 0.04), name: nil))
            // Toe-bean pad on the palm, showing when the paw is up.
            arm.addChildNode(Bear3D.ellipsoid(0.05, 0.04, 0.02, look.bean, at: SCNVector3(0, -0.34, 0.14), name: nil))
            bob.addChildNode(arm)
        }

        let head = SCNNode(); head.name = "head"
        head.scale = SCNVector3(1.07, 1.07, 1.07) // kawaii: a slightly bigger head
        bob.addChildNode(head)
        head.addChildNode(Bear3D.ellipsoid(headRadii.x, headRadii.y, headRadii.z, look.fur, at: SCNVector3(0, 0, 0), name: "skull", outlined: true))
        for patch in look.patches where patch.onHead {
            head.addChildNode(Bear3D.ellipsoid(patch.radii.0, patch.radii.1, patch.radii.2, patch.colour, at: patch.centre, name: nil))
        }
        buildFace(head, species: species, look: look, coat: coat)
        buildEars(head, look: look)
        let phones = Bear3D.headphones()
        phones.isHidden = pose != .sing
        head.addChildNode(phones)

        let tail = SCNNode(); tail.name = "tail"
        buildTail(tail, look: look)
        bob.addChildNode(tail)

        let prop = SCNNode(); prop.name = "prop"
        bob.addChildNode(prop)
        if pose == .sing {
            let mic = SCNNode()
            mic.addChildNode(Toon3D.node(SCNCylinder(radius: 0.034, height: 0.24), Bear3D.phones, name: nil, gloss: 0.35))
            let ball = Toon3D.node(SCNSphere(radius: 0.068), UIColor(white: 0.3, alpha: 1), name: nil, gloss: 0.5)
            ball.position.y = 0.15
            mic.addChildNode(ball)
            mic.position = SCNVector3(0.16, 0.0, 0.54)
            mic.eulerAngles = SCNVector3(-0.4, 0, 0.5)
            prop.addChildNode(mic)
        }
        if pose == .ramen || pose == .biryani {
            // A bowl of ramen with chopsticks, or a plate of biryani with a spoon, held in the lap.
            let dish = pose == .ramen ? Food3D.ramen() : Food3D.biryani()
            dish.position = dishAt
            prop.addChildNode(dish)
            prop.addChildNode(pose == .ramen ? Food3D.chopsticks() : Food3D.spoon())
        }
        if pose == .bamboo || pose == .hug {
            // A bamboo stalk: a nibbled shoot at the mouth, or a tall one to hug.
            let tall = pose == .hug
            let stalk = bamboo(segments: tall ? 6 : 3)
            stalk.name = "bambooStalk"
            if tall {
                stalk.position = SCNVector3(0.15, -0.95, 0.5)
            } else {
                stalk.position = SCNVector3(0.2, -0.22, 0.48)
                stalk.eulerAngles = SCNVector3(-0.25, 0, 0.75)
            }
            prop.addChildNode(stalk)
        }
        if pose == .carrot {
            // A carrot held up to the mouth, leaves out the far end.
            let carrot = SCNNode(); carrot.name = "carrot"
            let stick = Toon3D.node(SCNCone(topRadius: 0.012, bottomRadius: 0.055, height: 0.28), rgb(1, 0.55, 0.18), name: nil, gloss: 0.45)
            carrot.addChildNode(stick)
            for (k, lean) in [-0.4, 0.0, 0.4].enumerated() {
                let leaf = Toon3D.node(SCNCapsule(capRadius: 0.018, height: 0.13), rgb(0.35, 0.75, 0.35), name: nil)
                leaf.position = SCNVector3(Float(lean * 0.06), Float(-0.18 - (k == 1 ? 0.02 : 0)), 0)
                leaf.eulerAngles.z = Float(lean)
                carrot.addChildNode(leaf)
            }
            carrot.position = SCNVector3(0.06, 0.08, 0.5)
            carrot.eulerAngles = SCNVector3(-0.2, 0, 0.6)
            prop.addChildNode(carrot)
        }
        if pose == .ball {
            let toy = Toon3D.node(SCNSphere(radius: 0.11), rgb(1, 0.36, 0.42), name: "toy", gloss: 0.35)
            let band = Toon3D.node(SCNTorus(ringRadius: 0.105, pipeRadius: 0.02), rgb(1, 0.85, 0.3), name: nil)
            band.eulerAngles.x = .pi / 2
            toy.addChildNode(band)
            prop.addChildNode(toy)
        }

        let notes = SCNNode(); notes.name = "notes"
        let tones = [Bear3D.phones, Bear3D.cushion, rgb(1, 0.45, 0.7)]
        for k in 0..<3 {
            let path = k == 1 ? Bear3D.beamedNotePath() : Bear3D.notePath()
            let shape = SCNShape(path: UIBezierPath(cgPath: path), extrusionDepth: 0.06)
            shape.chamferRadius = 0.015
            let note = Toon3D.node(shape, tones[k], name: "note\(k)", gloss: 0.3)
            note.scale = SCNVector3(0.7, 0.7, 0.7)
            notes.addChildNode(note)
        }
        notes.isHidden = !(pose == .sing || pose == .dance)
        root.addChildNode(notes)

        set(species, pose, on: root, t: nil)
        return root
    }

    /// Bamboo: green segments with pale joints and a couple of leaves at the top, growing up from the origin.
    private static func bamboo(segments: Int) -> SCNNode {
        let node = SCNNode()
        let green = rgb(0.45, 0.76, 0.36), joint = rgb(0.7, 0.88, 0.52), leafTone = rgb(0.36, 0.68, 0.3)
        let length = 0.24
        for k in 0..<segments {
            let seg = Toon3D.node(SCNCylinder(radius: 0.045, height: CGFloat(length)), green, name: nil, gloss: 0.4)
            seg.position.y = Float(length * (Double(k) + 0.5))
            node.addChildNode(seg)
            let ring = Toon3D.node(SCNTorus(ringRadius: 0.045, pipeRadius: 0.012), joint, name: nil)
            ring.position.y = Float(length * Double(k + 1))
            node.addChildNode(ring)
        }
        for (k, lean) in [-0.7, 0.6].enumerated() {
            let leaf = Bear3D.ellipsoid(0.035, 0.12, 0.012, leafTone, at: SCNVector3(Float(lean * 0.09), Float(length * Double(segments) - 0.02 - Double(k) * 0.08), 0), name: nil)
            leaf.eulerAngles.z = Float(-lean)
            node.addChildNode(leaf)
        }
        return node
    }

    /// Where the dish sits (in the lap) and where the mouth is, in bob space, for the eating poses.
    static let dishAt = SCNVector3(0, -0.46, 0.66)
    static let mouthAt = SCNVector3(0, 0.19, 0.47)

    private static func onHead(_ x: Double, _ y: Double, lift: Double) -> SCNVector3 {
        let k = 1 - (x / headRadii.x) * (x / headRadii.x) - (y / headRadii.y) * (y / headRadii.y)
        return SCNVector3(Float(x), Float(y), Float(headRadii.z * max(0, k).squareRoot() + lift))
    }

    private static func buildFace(_ head: SCNNode, species: Species, look: Look, coat: Coat) {
        let ink = Bear3D.ink
        let mouthY: Double, mouthZ: Double, noseAt: SCNVector3
        if species != .dog {
            for side in [-1.0, 1.0] {
                head.addChildNode(Bear3D.ellipsoid(0.085, 0.065, 0.06, look.cheeks ?? look.belly, at: SCNVector3(Float(side * 0.065), -0.13, 0.37), name: nil))
            }
            noseAt = SCNVector3(0, -0.085, 0.425)
            head.addChildNode(Bear3D.ellipsoid(0.035, 0.024, 0.02, look.nose, at: noseAt, name: "nose", gloss: 0.3))
            mouthY = -0.14; mouthZ = 0.43
        } else {
            // A snout as long as the breed's, with the nose at its tip.
            let length = look.muzzle
            let snout = Bear3D.ellipsoid(0.17, 0.12, 0.09 + length, look.mask ?? look.belly, at: SCNVector3(0, -0.12, Float(0.3 + length * 0.5)), name: "muzzle")
            head.addChildNode(snout)
            let tip = 0.3 + length * 0.5 + 0.09 + length
            noseAt = SCNVector3(0, -0.07, Float(tip - 0.02))
            head.addChildNode(Bear3D.ellipsoid(0.06, 0.042, 0.035, look.nose, at: noseAt, name: "nose", gloss: 0.2))
            mouthY = -0.15; mouthZ = tip - 0.035
            let tongue = Bear3D.ellipsoid(0.05, 0.06, 0.02, rgb(1, 0.5, 0.6), at: SCNVector3(0, Float(mouthY - 0.05), Float(mouthZ - 0.005)), name: "tongue", gloss: 0.4)
            head.addChildNode(tongue)
        }
        let mouth = Toon3D.node(SCNShape(path: UIBezierPath(cgPath: Bear3D.omegaPath()), extrusionDepth: 0.012), ink, name: "mouth")
        mouth.position = SCNVector3(0, Float(mouthY), Float(mouthZ))
        head.addChildNode(mouth)
        let singing = SCNNode(); singing.name = "singing"
        singing.position = SCNVector3(0, Float(mouthY - 0.02), Float(mouthZ - 0.01))
        singing.addChildNode(Bear3D.ellipsoid(0.055, 0.05, 0.03, rgb(0.45, 0.12, 0.16), at: SCNVector3(0, 0, 0), name: nil, gloss: 0.4))
        singing.addChildNode(Bear3D.ellipsoid(0.036, 0.022, 0.02, rgb(1, 0.5, 0.6), at: SCNVector3(0, -0.024, 0.014), name: nil, gloss: 0.4))
        head.addChildNode(singing)

        if look.whiskers {
            let whisker = coat == .tuxedo ? UIColor(white: 0.92, alpha: 1) : ink
            for side in [-1.0, 1.0] {
                for (k, angle) in [-0.18, 0.0, 0.18].enumerated() {
                    let w = Toon3D.node(SCNCapsule(capRadius: 0.006, height: 0.2), whisker, name: nil)
                    w.position = SCNVector3(Float(side * 0.24), Float(-0.11 - Double(k) * 0.03), 0.34)
                    w.eulerAngles = SCNVector3(0, Float(side * 0.35), Float(side * (Double.pi / 2) + angle * side))
                    head.addChildNode(w)
                }
            }
        }

        // On dark fur or dark eye patches, closed and happy eyes are drawn light so they still show.
        let lightLids = look.eyeRing || look.eyePatch != nil
        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let at = onHead(side * 0.18, 0.06, lift: 0)
            if let patchColour = look.eyePatch {
                // Panda eye patches: soft teardrops tilting down and outward (never up, which reads as a frown), with
                // the big shiny eyes in their upper part.
                let patch = Bear3D.ellipsoid(0.088, 0.118, 0.03, patchColour, at: onHead(side * 0.2, 0.0, lift: -0.012), name: nil)
                patch.eulerAngles.z = Float(side * 0.5)
                head.addChildNode(patch)
            }
            let eye = SCNNode(); eye.name = "eye" + suffix
            eye.position = at
            if look.eyeRing { eye.addChildNode(Bear3D.ellipsoid(0.09, 0.098, 0.02, look.belly, at: SCNVector3(0, 0, -0.008), name: nil)) }
            eye.addChildNode(Toon3D.kawaiiEye(radius: 0.072))
            head.addChildNode(eye)
            let blink = Toon3D.node(SCNCapsule(capRadius: 0.014, height: 0.11), lightLids ? UIColor.white : ink, name: "blink" + suffix)
            blink.eulerAngles.z = .pi / 2
            blink.position = onHead(side * 0.18, 0.05, lift: 0.01)
            head.addChildNode(blink)
            let happy = SCNNode(); happy.name = "happy" + suffix
            happy.position = onHead(side * 0.18, 0.06, lift: 0.008)
            for lean in [-1.0, 1.0] {
                let stroke = Toon3D.node(SCNCapsule(capRadius: 0.015, height: 0.075), lightLids ? UIColor.white : ink, name: nil)
                stroke.position = SCNVector3(Float(lean * 0.026), -0.01, 0)
                stroke.eulerAngles.z = Float(lean * 0.95)
                happy.addChildNode(stroke)
            }
            head.addChildNode(happy)
            let cheek = Bear3D.ellipsoid(0.075, 0.046, 0.024, rgb(1, 0.6, 0.68), at: onHead(side * 0.29, -0.09, lift: -0.004), name: "blush" + suffix)
            cheek.geometry?.firstMaterial?.transparency = 0.8
            head.addChildNode(cheek)
        }
    }

    private static func buildEars(_ head: SCNNode, look: Look) {
        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            let ear = SCNNode(); ear.name = "ear" + suffix
            switch look.ears {
            case let .pointed(size):
                ear.position = SCNVector3(Float(side * 0.27), 0.28, 0.02)
                let outer = Toon3D.node(SCNCone(topRadius: 0.015, bottomRadius: CGFloat(0.14 * size), height: CGFloat(0.26 * size)), look.fur, name: nil)
                outer.position.y = Float(0.1 * size)
                outer.scale = SCNVector3(1, 1, 0.55)
                ear.addChildNode(outer)
                let rim = Toon3D.outline(SCNCone(topRadius: 0.015, bottomRadius: CGFloat(0.14 * size), height: CGFloat(0.26 * size)), scale: SCNVector3(1, 1, 0.55))
                rim.position = outer.position
                ear.addChildNode(rim)
                let inner = Toon3D.node(SCNCone(topRadius: 0.01, bottomRadius: CGFloat(0.085 * size), height: CGFloat(0.17 * size)), look.innerEar, name: nil)
                inner.position = SCNVector3(0, Float(0.08 * size), 0.04)
                inner.scale = SCNVector3(1, 1, 0.3)
                ear.addChildNode(inner)
            case .floppy:
                ear.position = SCNVector3(Float(side * 0.36), 0.24, 0)
                ear.addChildNode(Bear3D.ellipsoid(0.12, 0.22, 0.07, look.innerEar, at: SCNVector3(Float(side * 0.06), -0.16, 0.02), name: nil, outlined: true))
            case .round:
                ear.position = SCNVector3(Float(side * 0.32), 0.32, 0.02)
                ear.addChildNode(Bear3D.ellipsoid(0.14, 0.14, 0.09, look.earColour ?? look.fur, at: SCNVector3(0, 0, 0), name: "round", outlined: true))
            case .upright:
                // Long bunny ears standing up, pink inside.
                ear.position = SCNVector3(Float(side * 0.15), 0.32, 0)
                ear.addChildNode(Bear3D.ellipsoid(0.09, 0.3, 0.06, look.fur, at: SCNVector3(0, 0.27, 0), name: "upright", outlined: true))
                ear.addChildNode(Bear3D.ellipsoid(0.05, 0.22, 0.02, look.innerEar, at: SCNVector3(0, 0.27, 0.05), name: nil))
            case .lop:
                // Lop ears hanging down beside the cheeks.
                ear.position = SCNVector3(Float(side * 0.3), 0.26, 0)
                ear.addChildNode(Bear3D.ellipsoid(0.1, 0.28, 0.06, look.fur, at: SCNVector3(Float(side * 0.05), -0.2, 0.03), name: "lop", outlined: true))
                ear.addChildNode(Bear3D.ellipsoid(0.055, 0.2, 0.02, look.innerEar, at: SCNVector3(Float(side * 0.05), -0.2, 0.09), name: nil))
            }
            head.addChildNode(ear)
        }
    }

    private static func buildTail(_ tail: SCNNode, look: Look) {
        let count: Int, radius: Double, length: Double
        switch look.tail {
        case .wrap: count = 7; radius = 0.065; length = 0.15
        case .curl: count = 5; radius = 0.075; length = 0.1
        case .stub: count = 1; radius = 0.09; length = 0.06
        case .long: count = 6; radius = 0.08; length = 0.12
        case .puff:
            // A cotton-ball tail.
            let seg = SCNNode(); seg.name = "seg0"
            seg.addChildNode(Bear3D.ellipsoid(0.13, 0.12, 0.12, look.belly, at: SCNVector3(0, 0, 0), name: nil, outlined: true))
            tail.addChildNode(seg)
            return
        }
        var parent = tail
        for k in 0..<count {
            let seg = SCNNode(); seg.name = "seg\(k)"
            seg.position = SCNVector3(0, k == 0 ? 0 : Float(length), 0)
            let r = radius * (1 - Double(k) * 0.06)
            let tone = look.tailRing.map { k.isMultiple(of: 2) ? look.fur : $0 } ?? look.fur
            let bushy = look.tailRing == nil ? 1.0 : 1.25
            seg.addChildNode(Bear3D.ellipsoid(r * bushy, length * 0.75, r * bushy, tone, at: SCNVector3(0, Float(length * 0.5), 0), name: nil, outlined: true))
            parent.addChildNode(seg)
            parent = seg
        }
        if look.tail == .wrap || look.tail == .long {
            parent.addChildNode(Bear3D.ellipsoid(radius * 0.8, radius * 0.9, radius * 0.8, look.belly, at: SCNVector3(0, Float(length * 0.95), 0), name: nil))
        }
    }

    // MARK: Posing and animation

    static func set(_ species: Species, _ pose: Pose, on root: SCNNode, t: Double?) {
        func part(_ name: String) -> SCNNode? { root.childNode(withName: name, recursively: true) }
        let still = t == nil
        let time = t ?? 0.3
        let beat = sin(2 * .pi * 4 * time), sway = sin(2 * .pi * 2 * time), slow = sin(2 * .pi * time)
        func within(_ a: Double, _ b: Double) -> Bool { !still && time >= a && time < b }

        // Layout: sitting, a loaf, or a stretch / play bow.
        var bodyAt = SCNVector3(0, -0.32, 0), bodyScale = SCNVector3(1, 1, 1), bodyTilt: Float = 0
        var headAt = SCNVector3(0, 0.34, 0)
        var footY: Float = -0.74, footZ: Float = 0.28, feetShown = true, armsShown = true
        var armAt = (y: Float(-0.12), z: Float(0.05), x: Float(0.4))
        var armL = (x: 0.0, z: -0.25), armR = (x: 0.0, z: 0.25)
        var tilt = 0.0
        var tailRoot = SCNVector3(-0.15, -0.7, -0.4), tailAngles = SCNVector3(0, 0, -1.4)
        switch pose {
        case .sit, .sing, .dance, .ball, .highfive, .lucky, .carrot, .bamboo, .hug, .wave, .roll, .ramen, .biryani:
            break
        case .hop:
            // Mid-hop: leaning forward, front paws reaching, long feet trailing.
            bodyTilt = 0.22; armL = (-0.9, -0.2); armR = (-0.9, 0.2)
            footY = -0.7; footZ = -0.05
        case .loaf:
            bodyAt = SCNVector3(0, -0.46, 0); bodyScale = SCNVector3(1.18, 0.72, 1.15)
            headAt = SCNVector3(0, 0.1, 0.12); feetShown = false; armsShown = false
        case .stretch, .bow:
            bodyAt = SCNVector3(0, -0.36, -0.12); bodyScale = SCNVector3(1, 0.82, 1.25); bodyTilt = 0.38
            headAt = SCNVector3(0, 0.08, 0.36)
            armAt = (y: -0.42, z: 0.34, x: 0.28); armL = (-1.3, -0.1); armR = (-1.3, 0.1)
            footY = -0.66; footZ = -0.42
            tailRoot = SCNVector3(0, -0.2, -0.6); tailAngles = SCNVector3(-0.5, 0, 0)
        }
        switch pose {
        case .lucky: armR = (-0.35, 2.55 + (still ? 0 : 0.28 * sin(2 * .pi * 3 * time)))
        case .highfive: armR = (-0.6, 2.75); tilt = 0.12
        case .sing: armL = (-0.15, -2.3 + 0.3 * sway); armR = (-1.5, -0.6); tilt = -0.08 + 0.06 * sway
        case .dance: armL = (0, -2.4 + 0.25 * sway); armR = (0, 2.4 + 0.25 * sway); tilt = 0.15 * sway
        case .carrot: armL = (-1.25, 0.45); armR = (-1.25, -0.45)
        case .bamboo: armL = (-1.2, 0.5); armR = (-1.35, -0.55)
        case .hug: armL = (-1.35, 0.85); armR = (-1.35, -0.85); tilt = 0.18
        case .wave: armR = (-0.1, 2.3 + (still ? 0 : 0.35 * sin(2 * .pi * 3 * time)))
        case .roll: armL = (-0.3, -1.1); armR = (-0.3, 1.1)
        case .ramen, .biryani:
            // One paw steadies the dish; the other brings the bite up to the mouth.
            let p = Food3D.lift(t)
            armL = (-1.1, 0.55); armR = (-1.0 - 0.6 * p, -0.35 - 0.2 * p)
        case .sit where species == .bunny:
            break
        case .sit:
            // Now and then a paw comes up for a little wave.
            if within(0.62, 0.92) { armL = (-0.5, -1.2 + 0.25 * sin(2 * .pi * 6 * time)) }
        default: break
        }
        if species == .dog, pose != .sing, pose != .dance { tilt += 0.14 * slow } // the curious head tilt
        if pose == .sing { tilt += 0.06 * max(0, beat) }

        if let body = part("body") {
            body.position = bodyAt
            body.scale = bodyScale
            body.eulerAngles.x = bodyTilt
        }
        part("head")?.position = headAt
        // A gentle upward tilt (kawaii), bopping on the beat when singing.
        part("head")?.eulerAngles = SCNVector3(Float(-0.08 - (pose == .sing ? 0.06 * max(0, beat) : 0)), 0, Float(tilt))
        let shortLegs = root.childNode(withName: "shortLegs", recursively: false) != nil
        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            if let foot = part("foot" + suffix) {
                foot.position = SCNVector3(Float(side * 0.24), footY + (shortLegs ? 0.03 : 0), footZ)
                foot.isHidden = !feetShown
            }
            if let arm = part("arm" + suffix) {
                arm.position = SCNVector3(Float(side) * armAt.x, armAt.y, armAt.z)
                let a = side < 0 ? armL : armR
                arm.eulerAngles = SCNVector3(Float(a.x), 0, Float(a.z))
                arm.isHidden = !armsShown
            }
        }
        // Stretches and play bows read best from the side.
        root.eulerAngles.y = pose == .stretch || pose == .bow ? 0.85 : 0
        var lift = pose == .dance || pose == .sing ? 0.035 * abs(beat) : 0
        if pose == .hop { lift = still ? 0.2 : 0.3 * max(0, sin(2 * .pi * 2 * time)) }
        // A sitting bunny gives a little hop now and then.
        if species == .bunny, pose == .sit, within(0.55, 0.7) { lift = 0.15 * sin(.pi * (time - 0.55) / 0.15) }
        part("bob")?.position = SCNVector3(0, Float(lift), 0)
        if species == .bunny {
            // A soft nose wiggle now and then (all the time while munching); munching is a happy little nod.
            let twitching = pose == .carrot ? !still : within(0.1, 0.3) || within(0.7, 0.85)
            part("nose")?.scale = SCNVector3(1, Float(twitching ? 1 - 0.12 * max(0, sin(2 * .pi * 5 * time)) : 1), 1)
            if pose == .carrot { part("head")?.eulerAngles.x = Float(-0.08 + (still ? 0 : 0.04 * sin(2 * .pi * 3 * time))) }
        }
        if pose == .dance { part("bob")?.eulerAngles.z = Float(0.08 * sway) } else { part("bob")?.eulerAngles.z = 0 }
        if species == .panda {
            // A slow sway; the roly-poly roll rocks right over; chewing nods the head.
            if pose == .roll {
                part("bob")?.eulerAngles.z = Float(still ? 0.55 : 0.75 * sin(2 * .pi * time))
                part("bob")?.position.y = Float(still ? 0 : 0.04 * abs(sin(2 * .pi * time)))
            } else if pose != .dance {
                part("bob")?.eulerAngles.z = Float(still ? 0 : 0.05 * slow)
            }
            if pose == .bamboo || pose == .hug { part("head")?.eulerAngles.x = Float(-0.08 + (still ? 0 : 0.04 * sin(2 * .pi * 3 * time))) }
        }

        // Eyes: open, a blink now and then, or happy ^ ^ when singing and dancing.
        let eating = pose == .ramen || pose == .biryani
        let happy = pose == .sing || pose == .dance || pose == .highfive || eating
        let blinking = within(0.42, 0.46) || within(0.88, 0.91)
        for suffix in ["L", "R"] {
            part("eye" + suffix)?.isHidden = happy || blinking
            part("blink" + suffix)?.isHidden = happy || !blinking
            part("happy" + suffix)?.isHidden = !happy
        }
        // Mouth: ω, singing, or (dogs) panting with the tongue out; the ball pose holds the ball instead.
        let singing = pose == .sing
        part("singing")?.isHidden = !singing
        part("mouth")?.isHidden = singing || pose == .ball
        if let mouth = part("singing") { mouth.scale = SCNVector3(1, Float(still ? 1 : 0.8 + 0.25 * abs(beat)), 1) }
        // (Pandas munch with a closed, smiling ω and a nod, never an open chewing mouth: kawaii audit.)
        if eating {
            // A little round "nom" while the bite is at the mouth, a smile otherwise; a happy bob throughout.
            let nom = Food3D.animate(root: root, t: t, dishAt: dishAt, mouthAt: mouthAt, slurp: pose == .ramen)
            part("singing")?.isHidden = !nom
            part("singing")?.scale = SCNVector3(0.6, 0.55, 1)
            part("mouth")?.isHidden = nom
            part("bob")?.position.y = Float(still ? 0 : 0.03 * abs(sin(2 * .pi * 2 * time)))
        }
        if let tongue = part("tongue") {
            tongue.isHidden = singing || pose == .ball
            tongue.scale = SCNVector3(1, Float(still ? 1 : 0.85 + 0.2 * abs(sin(2 * .pi * 4 * time))), 1)
        }
        if let toy = part("toy"), let nose = part("nose") {
            toy.position = SCNVector3(0, headAt.y + nose.position.y - 0.17, headAt.z + nose.position.z + 0.02)
        }

        // Ears: cats twitch one at a time, floppy ears flop with the beat or the head tilt.
        for (side, suffix) in [(-1.0, "L"), (1.0, "R")] {
            guard let ear = part("ear" + suffix) else { continue }
            if species == .bunny {
                // Upright ears wiggle in turn and flatten back mid-hop; lop ears swing.
                let upright = ear.childNode(withName: "upright", recursively: false) != nil
                var z = upright ? -side * 0.12 : side * 0.2
                var x = 0.0
                if upright {
                    if side < 0, within(0.28, 0.44) { z -= side * 0.18 * sin(.pi * (time - 0.28) / 0.16) }
                    if side > 0, within(0.76, 0.92) { z -= side * 0.18 * sin(.pi * (time - 0.76) / 0.16) }
                    if pose == .hop { x = still ? -0.5 : -0.5 * max(0, sin(2 * .pi * 2 * time)) }
                } else if !still {
                    z += side * 0.1 * sin(2 * .pi * 2 * time)
                }
                ear.eulerAngles = SCNVector3(Float(x), 0, Float(z))
                continue
            }
            let pointed = ear.childNodes.contains { $0.geometry is SCNCone }
            var z = pointed ? -side * 0.32 : side * 0.12
            if pointed {
                // A soft ear flick, one at a time (eased, never a snap).
                if side < 0, within(0.18, 0.32) { z -= side * 0.22 * sin(.pi * (time - 0.18) / 0.14) }
                if side > 0, within(0.64, 0.78) { z -= side * 0.22 * sin(.pi * (time - 0.64) / 0.14) }
            } else {
                z += side * (still ? 0 : 0.12 * (species == .dog ? sin(2 * .pi * 2 * time + side) : slow))
            }
            ear.eulerAngles = SCNVector3(0, 0, Float(z))
        }

        // Tail: curled around the cat, up over a dog's back, swishing or wagging.
        if let tail = part("tail") {
            let segments = (0..<8).compactMap { part("seg\($0)") }
            let isCat = species == .cat
            if species == .bunny || (species == .panda && part("seg1") == nil) {
                // Cotton-ball tails (bunny, panda) sit low at the back with a tiny wiggle.
                tail.position = pose == .hop ? SCNVector3(0, -0.4, -0.45) : SCNVector3(0, -0.62, -0.42)
                tail.eulerAngles = SCNVector3(0, 0, Float(still ? 0 : 0.15 * sin(2 * .pi * 4 * time)))
            } else if isCat {
                tail.position = tailRoot
                tail.eulerAngles = tailAngles
            } else {
                tail.position = pose == .stretch || pose == .bow ? SCNVector3(0, -0.15, -0.6) : SCNVector3(0, -0.5, -0.38)
                tail.eulerAngles = SCNVector3(-0.7, 0, Float(still ? 0.2 : 0.38 * sin(2 * .pi * 4 * time)))
            }
            for (k, seg) in segments.enumerated() where k > 0 && species != .bunny {
                if isCat {
                    let swish = still ? 0 : 0.1 * sin(2 * .pi * 2 * time - Double(k) * 0.55)
                    seg.eulerAngles = SCNVector3(Float(pose == .stretch ? 0.12 : 0.33 + swish), 0, 0)
                } else {
                    // Shiba and pug curl up over the back; a golden's long tail streams out behind.
                    let curl = segments.count >= 6 ? -0.12 : 0.6
                    seg.eulerAngles = SCNVector3(Float(curl), 0, 0)
                }
            }
            if isCat, pose == .sit || pose == .loaf {
                let swish = still ? 0 : 0.15 * sin(2 * .pi * 2 * time)
                tail.eulerAngles.y = Float(swish)
            }
        }

        // Notes rise and sway while singing and dancing.
        let bases: [(x: Double, phase: Double)] = [(-0.8, 0.15), (0.78, 0.5), (-0.62, 0.8)]
        for k in 0..<3 {
            guard let note = part("note\(k)") else { continue }
            let p = still ? [0.35, 0.6, 0.85][k] : (time + bases[k].phase).truncatingRemainder(dividingBy: 1)
            note.position = SCNVector3(Float(bases[k].x + 0.08 * sin(2 * .pi * (p + Double(k) * 0.3))), Float(0.1 + 0.85 * p), 0.15)
            note.eulerAngles.z = Float(0.3 * sin(2 * .pi * (p + Double(k) * 0.2)))
            note.opacity = still ? 1 : CGFloat(min(1, 4 * p) * min(1, 4 * (1 - p)))
        }
    }
}
