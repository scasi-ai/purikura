import Foundation

/// Where everyone stands in the composited group picture (§6): heads normalised to a similar size, everyone grounded on
/// one floor line, nearer people in front, a back row when more than three, and anyone can drag themselves (the host
/// can move anyone). Pure geometry, so the same code runs for Solo (one cut-out) and every group size.
public enum SceneLayout {
    public struct Person: Sendable, Equatable {
        public let id: UUID
        /// The cut-out's size in pixels.
        public let cutout: (width: Double, height: Double)
        /// Face height in the cut-out's pixels (from Vision); nil if no face was found.
        public let faceHeight: Double?
        /// Median distance to the camera in metres, where depth exists; smaller is nearer.
        public let depth: Double?
        /// A dragged position (0…1 across the scene), overriding the automatic slot.
        public let pinnedX: Double?
        /// A dragged "step forward" (true) or "step back" (false), overriding depth.
        public let pinnedFront: Bool?

        public init(id: UUID, cutout: (width: Double, height: Double), faceHeight: Double?, depth: Double? = nil,
                    pinnedX: Double? = nil, pinnedFront: Bool? = nil) {
            self.id = id
            self.cutout = cutout
            self.faceHeight = faceHeight
            self.depth = depth
            self.pinnedX = pinnedX
            self.pinnedFront = pinnedFront
        }

        public static func == (a: Person, b: Person) -> Bool {
            a.id == b.id && a.cutout == b.cutout && a.faceHeight == b.faceHeight && a.depth == b.depth
                && a.pinnedX == b.pinnedX && a.pinnedFront == b.pinnedFront
        }
    }

    public struct Placement: Sendable, Equatable {
        public let id: UUID
        /// Centre x of the cut-out, 0…1 across the scene.
        public let centerX: Double
        /// Where the cut-out's bottom edge sits, 0…1 down the scene (the floor line, higher for the back row).
        public let bottomY: Double
        /// Scale from cut-out pixels to scene heights: scene height = cut-out height × scale (scene is 1 tall).
        public let scale: Double
        /// Draw order: higher is in front.
        public let z: Int
        public let backRow: Bool
    }

    /// The face height every person is scaled to, as a fraction of the scene height.
    public static let faceTarget = 0.12
    public static let floorY = 0.92
    public static let backRowLift = 0.10
    public static let backRowScale = 0.85

    public static func place(_ people: [Person]) -> [Placement] {
        guard !people.isEmpty else { return [] }
        // Front-to-back order: pinned first, then by depth (nearer first), then by arrival.
        let ranked = people.enumerated().sorted { a, b in
            let fa = a.element.pinnedFront, fb = b.element.pinnedFront
            if fa != fb {
                if fa == true || fb == false { return true }
                if fb == true || fa == false { return false }
            }
            switch (a.element.depth, b.element.depth) {
            case let (da?, db?) where da != db: return da < db
            default: return a.offset < b.offset
            }
        }.map(\.element)
        let frontCount = people.count > 3 ? Int((Double(people.count) / 2).rounded(.up)) : people.count
        let front = Array(ranked.prefix(frontCount))
        let back = Array(ranked.dropFirst(frontCount))

        func scale(_ p: Person, rowScale: Double) -> Double {
            let face = p.faceHeight ?? p.cutout.height * 0.18
            return faceTarget / max(face, 1) * rowScale
        }

        func row(_ members: [Person], isBack: Bool, zBase: Int) -> [Placement] {
            // Keep everyone's arrival order left to right, except pinned people go where they were dragged.
            let ordered = members.sorted { a, b in
                (people.firstIndex { $0.id == a.id } ?? 0) < (people.firstIndex { $0.id == b.id } ?? 0)
            }
            let n = Double(ordered.count)
            return ordered.enumerated().map { k, p in
                let slotX = (Double(k) + 0.5) / n
                let s = scale(p, rowScale: isBack ? backRowScale : 1)
                let depthRank = ranked.firstIndex { $0.id == p.id } ?? 0
                return Placement(id: p.id, centerX: min(0.95, max(0.05, p.pinnedX ?? slotX)),
                                 bottomY: isBack ? floorY - backRowLift : floorY, scale: s,
                                 z: zBase + (members.count - depthRank), backRow: isBack)
            }
        }
        let backPlaced = row(back, isBack: true, zBase: 0)
        let frontPlaced = row(front, isBack: false, zBase: 100)
        let byId = Dictionary(uniqueKeysWithValues: (backPlaced + frontPlaced).map { ($0.id, $0) })
        return people.compactMap { byId[$0.id] }
    }

    /// Who drags whom: anyone can move themselves; the host can move anyone (§6).
    public static func canMove(_ target: UUID, by mover: UUID, host: UUID) -> Bool {
        target == mover || mover == host
    }

    /// Whose cut-out is under a finger at `x` (0…1 across the scene): the nearest centre, front row first when two
    /// people overlap. Used to pick who the host is dragging (boards "Move yourself in the scene").
    public static func person(at x: Double, in placements: [Placement]) -> UUID? {
        placements.min { a, b in
            let da = abs(a.centerX - x) + (a.backRow ? 0.04 : 0), db = abs(b.centerX - x) + (b.backRow ? 0.04 : 0)
            return da < db
        }?.id
    }

    /// A vertical drag steps forward (up) or back (down); a small wobble keeps where you were.
    public static let stepDrag = 0.08
    public static func front(afterDrag dy: Double, was: Bool?) -> Bool? {
        if dy < -stepDrag { return true }
        if dy > stepDrag { return false }
        return was
    }

    /// The two neighbours who each make half a heart (boards "Cross-phone pose"): side by side in the same row,
    /// the pair nearest the middle of the scene, left one first. Nil with fewer than two people.
    public static func halfHeartPair(_ placements: [Placement]) -> (left: UUID, right: UUID)? {
        let rows = [placements.filter { !$0.backRow }, placements.filter(\.backRow)]
        var best: (left: UUID, right: UUID, off: Double)?
        for row in rows {
            let sorted = row.sorted { $0.centerX < $1.centerX }
            guard sorted.count >= 2 else { continue }
            for k in 0..<(sorted.count - 1) {
                let off = abs((sorted[k].centerX + sorted[k + 1].centerX) / 2 - 0.5)
                if best == nil || off < best!.off - 1e-9 { best = (sorted[k].id, sorted[k + 1].id, off) }
            }
            if best != nil { break } // the front row is preferred
        }
        return best.map { ($0.left, $0.right) }
    }
}

/// Guidance that names one person (boards 7.3 group: "Mei, step left"), from how each cut-out sits in its own frame.
public enum FramingHint: String, Codable, Sendable, CaseIterable {
    case stepLeft, stepRight, closer, back

    /// How a cut-out fills its frame: `coverage` is the share of the frame that is person (0…1), `balance` is
    /// (right − left) / (right + left) of the person's area across the two halves (−1…1, 0 is centred).
    public struct Framing: Sendable, Equatable {
        public let coverage: Double
        public let balance: Double
        public init(coverage: Double, balance: Double) { self.coverage = coverage; self.balance = balance }
    }

    public static let tooSmall = 0.10
    public static let tooBig = 0.60
    public static let offCentre = 0.4

    /// What to say to one person, or nil when they're fine (or not in frame at all).
    public static func from(_ f: Framing) -> FramingHint? {
        guard f.coverage >= 0.01 else { return nil }
        if f.coverage < tooSmall { return .closer }
        if f.coverage > tooBig { return .back }
        if f.balance > offCentre { return .stepLeft }
        if f.balance < -offCentre { return .stepRight }
        return nil
    }

    /// The one person to name: whoever is furthest off. Ties go to the earlier arrival.
    public static func pick(_ framings: [(id: UUID, framing: Framing)]) -> (id: UUID, hint: FramingHint)? {
        func badness(_ f: Framing) -> Double {
            if f.coverage < tooSmall { return 1 + (tooSmall - f.coverage) * 10 }
            if f.coverage > tooBig { return 1 + (f.coverage - tooBig) * 10 }
            return abs(f.balance)
        }
        var best: (id: UUID, hint: FramingHint, score: Double)?
        for entry in framings {
            guard let hint = from(entry.framing) else { continue }
            let score = badness(entry.framing)
            if best == nil || score > best!.score { best = (entry.id, hint, score) }
        }
        return best.map { ($0.id, $0.hint) }
    }
}

/// Matches colour and exposure between phones so nobody looks pasted in (§6): each cut-out gets per-channel gains that
/// pull its face's average colour toward the group's, limited so nobody is changed beyond recognition.
public enum ColourMatch {
    public struct RGB: Sendable, Equatable {
        public var r: Double, g: Double, b: Double
        public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
        public var luma: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    }

    public static let maxGain = 1.35
    public static let minGain = 1 / 1.35
    /// How far toward the group average to move: 1 is all the way. Partial keeps people's own skin tones.
    public static let strength = 0.6

    public static func gains(faceAverages: [UUID: RGB]) -> [UUID: RGB] {
        guard faceAverages.count > 1 else { return faceAverages.mapValues { _ in RGB(r: 1, g: 1, b: 1) } }
        let n = Double(faceAverages.count)
        let mean = faceAverages.values.reduce(RGB(r: 0, g: 0, b: 0)) { RGB(r: $0.r + $1.r / n, g: $0.g + $1.g / n, b: $0.b + $1.b / n) }
        // Match brightness strongly but colour cast gently: scale exposure to the mean luma, then nudge white balance.
        return faceAverages.mapValues { c in
            func clamp(_ v: Double) -> Double { min(maxGain, max(minGain, v)) }
            let exposure = c.luma > 0 ? pow(mean.luma / c.luma, strength) : 1
            let cast = { (own: Double, avg: Double) -> Double in
                own > 0 ? pow((avg / mean.luma) / (own / c.luma), strength * 0.5) : 1
            }
            return RGB(r: clamp(exposure * cast(c.r, mean.r)), g: clamp(exposure * cast(c.g, mean.g)), b: clamp(exposure * cast(c.b, mean.b)))
        }
    }
}
