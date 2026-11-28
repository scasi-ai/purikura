import SceneKit
import UIKit

/// Food for the eating poses (owner request, 29 Nov: "add a panda eating ramen and briyani and add bear eating
/// dosa"), built from SceneKit primitives like the characters, plus the eating motion they share: a utensil carries
/// a bite from the dish up to the mouth, holds there for a slurp or a nom, and goes back, while steam rises.
///
///     dish (bowl or plate, steam0…2)          utensil ─ food   (chopsticks with noodles, a spoon with rice, a dosa piece)
///
/// Everything is a pure function of the loop moment `t`, like the rigs; `t == nil` is the still pose (the bite
/// most of the way up, steam hanging) used in exports and under Reduce Motion.
@MainActor
enum Food3D {
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

    // MARK: Ramen

    /// A ramen bowl: pink-rimmed bowl, golden broth, noodles, half an egg, nori, a naruto slice, and steam.
    static func ramen() -> SCNNode {
        let dish = SCNNode(); dish.name = "dish"
        let bowl = Toon3D.node(SCNCone(topRadius: 0.3, bottomRadius: 0.17, height: 0.2), rgb(1, 0.97, 0.95), name: nil, gloss: 0.3)
        dish.addChildNode(bowl)
        dish.addChildNode(Toon3D.outline(SCNCone(topRadius: 0.3, bottomRadius: 0.17, height: 0.2), scale: SCNVector3(1, 1, 1)))
        let band = Toon3D.node(SCNTorus(ringRadius: 0.255, pipeRadius: 0.018), rgb(1, 0.45, 0.6), name: nil)
        band.position.y = 0.02
        dish.addChildNode(band)
        let rim = Toon3D.node(SCNTorus(ringRadius: 0.3, pipeRadius: 0.02), rgb(1, 0.97, 0.95), name: nil, gloss: 0.3)
        rim.position.y = 0.1
        dish.addChildNode(rim)
        let broth = Toon3D.node(SCNCylinder(radius: 0.28, height: 0.02), rgb(0.97, 0.78, 0.46), name: nil, gloss: 0.2)
        broth.position.y = 0.085
        dish.addChildNode(broth)
        // Noodles curling on the surface.
        for k in 0..<7 {
            let noodle = Toon3D.node(SCNCapsule(capRadius: 0.014, height: 0.22), rgb(1, 0.88, 0.5), name: nil)
            noodle.position = SCNVector3(Float(-0.12 + Double(k) * 0.035), 0.1, Float(-0.04 + 0.03 * sin(Double(k))))
            noodle.eulerAngles = SCNVector3(Float.pi / 2, 0, Float(0.4 * sin(Double(k) * 1.7)))
            dish.addChildNode(noodle)
        }
        // Half an egg: white with a jammy yolk.
        let egg = SCNNode()
        let white = Bear3D.ellipsoid(0.07, 0.035, 0.06, .white, at: SCNVector3(0, 0, 0), name: nil, gloss: 0.25)
        egg.addChildNode(white)
        egg.addChildNode(Bear3D.ellipsoid(0.035, 0.02, 0.03, rgb(1, 0.62, 0.15), at: SCNVector3(0, 0.022, 0), name: nil, gloss: 0.2))
        egg.position = SCNVector3(0.12, 0.11, 0.08)
        egg.eulerAngles.x = -0.35
        dish.addChildNode(egg)
        // Nori standing up at the back.
        let nori = Toon3D.node(SCNBox(width: 0.13, height: 0.17, length: 0.008, chamferRadius: 0.004), rgb(0.12, 0.2, 0.15), name: nil, gloss: 0.5)
        nori.position = SCNVector3(-0.05, 0.16, -0.18)
        nori.eulerAngles.x = -0.25
        dish.addChildNode(nori)
        // A naruto slice: white with a pink swirl ring.
        let naruto = Toon3D.node(SCNCylinder(radius: 0.05, height: 0.012), .white, name: nil)
        naruto.position = SCNVector3(-0.15, 0.1, 0.1)
        dish.addChildNode(naruto)
        let swirl = Toon3D.node(SCNTorus(ringRadius: 0.026, pipeRadius: 0.008), rgb(1, 0.45, 0.62), name: nil)
        swirl.position = SCNVector3(-0.15, 0.107, 0.1)
        dish.addChildNode(swirl)
        addSteam(to: dish, at: 0.12)
        return dish
    }

    /// Chopsticks holding a bundle of noodles that hang down (the bundle shortens as it's slurped).
    static func chopsticks() -> SCNNode {
        let utensil = SCNNode(); utensil.name = "utensil"
        for side in [-1.0, 1.0] {
            let stick = Toon3D.node(SCNCylinder(radius: 0.011, height: 0.4), rgb(0.86, 0.56, 0.36), name: nil, gloss: 0.35)
            stick.position = SCNVector3(Float(side * 0.018), 0.12, 0)
            stick.eulerAngles.z = Float(side * 0.05)
            utensil.addChildNode(stick)
        }
        let food = SCNNode(); food.name = "food"
        for k in 0..<5 {
            let strand = Toon3D.node(SCNCapsule(capRadius: 0.012, height: 0.22), rgb(1, 0.88, 0.5), name: nil)
            strand.position = SCNVector3(Float(-0.03 + Double(k) * 0.015), -0.1, Float(0.005 * Double(k % 2)))
            strand.eulerAngles.z = Float(0.12 * sin(Double(k) * 2.1))
            food.addChildNode(strand)
        }
        utensil.addChildNode(food)
        return utensil
    }

    // MARK: Biryani

    /// A plate of biryani: a rice mound with saffron-yellow and white grains, a mint leaf and a lemon wedge.
    static func biryani() -> SCNNode {
        let dish = SCNNode(); dish.name = "dish"
        let plate = Toon3D.node(SCNCylinder(radius: 0.34, height: 0.03), rgb(1, 0.98, 0.95), name: nil, gloss: 0.25)
        dish.addChildNode(plate)
        let rim = Toon3D.node(SCNTorus(ringRadius: 0.33, pipeRadius: 0.022), rgb(0.35, 0.62, 0.86), name: nil, gloss: 0.3)
        rim.position.y = 0.015
        dish.addChildNode(rim)
        let mound = Bear3D.ellipsoid(0.23, 0.14, 0.22, rgb(1, 0.97, 0.9), at: SCNVector3(0, 0.03, 0), name: nil, gloss: 0.6)
        dish.addChildNode(mound)
        // Saffron patches, then single grains scattered over the mound (deterministic, so every phone draws the same).
        for (x, z, r) in [(-0.08, 0.06, 0.09), (0.09, -0.05, 0.08), (0.02, 0.12, 0.06)] {
            dish.addChildNode(Bear3D.ellipsoid(r, 0.045, r, rgb(1, 0.78, 0.22), at: SCNVector3(Float(x), 0.12, Float(z)), name: nil, gloss: 0.5))
        }
        let grainTones = [rgb(1, 0.99, 0.95), rgb(1, 0.99, 0.95), rgb(1, 0.8, 0.25), rgb(0.97, 0.6, 0.18)]
        for i in 0..<40 {
            let r = ((Double(i) + 0.5) / 40).squareRoot()
            let angle = Double(i) * 2.399963
            let x = 0.21 * r * cos(angle), z = 0.2 * r * sin(angle)
            let y = 0.03 + 0.145 * (1 - r * r).squareRoot()
            let grain = Toon3D.node(SCNCapsule(capRadius: 0.009, height: 0.04), grainTones[i % grainTones.count], name: nil, gloss: 0.5)
            grain.position = SCNVector3(Float(x), Float(y), Float(z))
            grain.eulerAngles = SCNVector3(Float(1.2 * r), Float(angle), Float(.pi / 2 + 0.6 * sin(Double(i))))
            dish.addChildNode(grain)
        }
        // A mint leaf on top and a lemon wedge at the side.
        let mint = Bear3D.ellipsoid(0.05, 0.012, 0.028, rgb(0.3, 0.72, 0.4), at: SCNVector3(-0.02, 0.18, 0.02), name: nil, gloss: 0.35)
        mint.eulerAngles.y = 0.6
        dish.addChildNode(mint)
        let vein = Toon3D.node(SCNCapsule(capRadius: 0.004, height: 0.08), rgb(0.55, 0.85, 0.55), name: nil)
        vein.position = SCNVector3(-0.02, 0.193, 0.02)
        vein.eulerAngles = SCNVector3(0, 0.6, Float.pi / 2)
        dish.addChildNode(vein)
        let lemon = SCNNode()
        lemon.addChildNode(Bear3D.ellipsoid(0.075, 0.04, 0.04, rgb(1, 0.88, 0.25), at: SCNVector3(0, 0, 0), name: nil, gloss: 0.35))
        lemon.addChildNode(Bear3D.ellipsoid(0.065, 0.032, 0.012, rgb(1, 0.97, 0.75), at: SCNVector3(0, 0.004, 0.032), name: nil))
        lemon.position = SCNVector3(0.22, 0.06, 0.16)
        lemon.eulerAngles.y = -0.7
        dish.addChildNode(lemon)
        addSteam(to: dish, at: 0.16)
        return dish
    }

    /// A shiny spoon with a little heap of saffron rice.
    static func spoon() -> SCNNode {
        let utensil = SCNNode(); utensil.name = "utensil"
        let silver = rgb(0.85, 0.87, 0.9)
        let handle = Toon3D.node(SCNCapsule(capRadius: 0.014, height: 0.3), silver, name: nil, gloss: 0.2)
        handle.geometry?.firstMaterial?.metalness.contents = 0.7
        handle.position.y = -0.17
        utensil.addChildNode(handle)
        let bowl = Bear3D.ellipsoid(0.055, 0.02, 0.07, silver, at: SCNVector3(0, 0, 0.02), name: nil, gloss: 0.2)
        bowl.geometry?.firstMaterial?.metalness.contents = 0.7
        utensil.addChildNode(bowl)
        let food = SCNNode(); food.name = "food"
        food.addChildNode(Bear3D.ellipsoid(0.05, 0.035, 0.055, rgb(1, 0.97, 0.9), at: SCNVector3(0, 0.025, 0.02), name: nil, gloss: 0.6))
        food.addChildNode(Bear3D.ellipsoid(0.03, 0.02, 0.03, rgb(1, 0.78, 0.22), at: SCNVector3(0.015, 0.045, 0.03), name: nil))
        utensil.addChildNode(food)
        return utensil
    }

    // MARK: Dosa

    /// A golden dosa cone on a banana leaf, with little bowls of coconut chutney and sambar.
    static func dosa() -> SCNNode {
        let dish = SCNNode(); dish.name = "dish"
        let leaf = Bear3D.ellipsoid(0.5, 0.015, 0.3, rgb(0.3, 0.66, 0.3), at: SCNVector3(0, 0, 0), name: nil, gloss: 0.3)
        dish.addChildNode(leaf)
        let rib = Toon3D.node(SCNCapsule(capRadius: 0.01, height: 0.95), rgb(0.55, 0.8, 0.45), name: nil)
        rib.position.y = 0.014
        rib.eulerAngles.z = .pi / 2
        dish.addChildNode(rib)
        // The dosa: a tall crisp golden cone with darker browned rings.
        let cone = SCNNode()
        cone.addChildNode(Toon3D.node(SCNCone(topRadius: 0.01, bottomRadius: 0.13, height: 0.46), rgb(0.95, 0.72, 0.35), name: nil, gloss: 0.45))
        cone.addChildNode(Toon3D.outline(SCNCone(topRadius: 0.01, bottomRadius: 0.13, height: 0.46), scale: SCNVector3(1, 1, 1)))
        for k in 0..<3 {
            let y = -0.12 + Double(k) * 0.12
            let ring = Toon3D.node(SCNTorus(ringRadius: CGFloat(0.13 * (0.5 - y / 0.46) + 0.004), pipeRadius: 0.008), rgb(0.82, 0.52, 0.22), name: nil)
            ring.position.y = Float(y)
            cone.addChildNode(ring)
        }
        cone.position = SCNVector3(-0.08, 0.24, -0.04)
        dish.addChildNode(cone)
        // Chutney (white) and sambar (orange) in little steel bowls.
        for (x, top) in [(0.27, rgb(0.97, 0.97, 0.9)), (-0.32, rgb(0.9, 0.5, 0.2))] {
            let bowl = SCNNode()
            let steel = Toon3D.node(SCNCone(topRadius: 0.09, bottomRadius: 0.065, height: 0.07), rgb(0.82, 0.84, 0.88), name: nil, gloss: 0.2)
            steel.geometry?.firstMaterial?.metalness.contents = 0.6
            bowl.addChildNode(steel)
            let fill = Toon3D.node(SCNCylinder(radius: 0.085, height: 0.012), top, name: nil, gloss: 0.4)
            fill.position.y = 0.03
            bowl.addChildNode(fill)
            bowl.position = SCNVector3(Float(x), 0.045, 0.12)
            dish.addChildNode(bowl)
        }
        addSteam(to: dish, at: 0.12, x: -0.32)
        return dish
    }

    /// A torn piece of dosa held in the paw.
    static func dosaBite() -> SCNNode {
        let utensil = SCNNode(); utensil.name = "utensil"
        let food = SCNNode(); food.name = "food"
        let piece = Bear3D.ellipsoid(0.08, 0.05, 0.02, rgb(0.95, 0.72, 0.35), at: SCNVector3(0, 0, 0), name: nil, gloss: 0.45)
        piece.eulerAngles.z = 0.4
        food.addChildNode(piece)
        food.addChildNode(Bear3D.ellipsoid(0.03, 0.02, 0.012, rgb(0.97, 0.97, 0.9), at: SCNVector3(0.02, -0.03, 0.015), name: nil))
        utensil.addChildNode(food)
        return utensil
    }

    // MARK: Steam

    private static func addSteam(to dish: SCNNode, at height: Double, x: Double = 0) {
        for k in 0..<3 {
            let puff = SCNNode(geometry: SCNSphere(radius: 0.05))
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = UIColor.white
            puff.geometry?.materials = [material]
            puff.name = "steam\(k)"
            puff.position = SCNVector3(Float(x + Double(k - 1) * 0.08), Float(height), 0)
            puff.scale = SCNVector3(1, 1.4, 1)
            dish.addChildNode(puff)
        }
    }

    // MARK: Eating motion

    /// How far up the bite is (0 at the dish, 1 at the mouth): up, a happy slurp, and back down.
    static func lift(_ t: Double?) -> Double {
        guard let t else { return 0.72 }
        func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
        if t < 0.35 { return ease(t / 0.35) }
        if t < 0.6 { return 1 }
        if t < 0.85 { return 1 - ease((t - 0.6) / 0.25) }
        return 0
    }

    /// Poses the utensil between the dish and the mouth, shortens the bite while it's slurped, and lifts and fades
    /// the steam. Returns whether the mouth is open (the bite is at the mouth).
    @discardableResult
    static func animate(root: SCNNode, t: Double?, dishAt: SCNVector3, mouthAt: SCNVector3, slurp: Bool) -> Bool {
        let p = lift(t)
        if let utensil = root.childNode(withName: "utensil", recursively: true) {
            func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * Float(p) }
            utensil.position = SCNVector3(mix(dishAt.x + 0.12, mouthAt.x + 0.08), mix(dishAt.y + 0.18, mouthAt.y - 0.02), mix(dishAt.z, mouthAt.z + 0.08))
            utensil.eulerAngles = SCNVector3(mix(-0.2, 0.25), 0, mix(-0.35, 0.3))
            if let food = utensil.childNode(withName: "food", recursively: false) {
                // The noodles (or the bite) get eaten during the hold, then a fresh bite comes up next time.
                var left = 1.0
                if let t, t >= 0.35, t < 0.6 { left = 1 - 0.7 * (t - 0.35) / 0.25 }
                if let t, t >= 0.6, t < 0.85 { left = 0.3 }
                food.scale = SCNVector3(1, Float(slurp ? left : max(0.5, left)), 1)
                food.isHidden = left < 0.31 && !slurp
            }
        }
        for k in 0..<3 {
            guard let puff = root.childNode(withName: "steam\(k)", recursively: true) else { continue }
            let q = t.map { ($0 + Double(k) / 3).truncatingRemainder(dividingBy: 1) } ?? [0.3, 0.55, 0.8][k]
            let base = puff.position
            puff.position = SCNVector3(base.x, Float(0.12 + 0.45 * q), Float(0.03 * sin(2 * .pi * (q + Double(k) * 0.3))))
            puff.opacity = CGFloat(0.55 * sin(.pi * q))
            let size = Float(0.7 + 0.8 * q)
            puff.scale = SCNVector3(size, size * 1.4, size)
        }
        return t != nil && p > 0.9
    }
}
