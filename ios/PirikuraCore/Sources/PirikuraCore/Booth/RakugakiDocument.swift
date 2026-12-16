import Foundation

/// Every decoration on every shot, as a list of operations. The same operations are applied locally and, in Shoot
/// Together, sent to everyone (§4: strokes and moves appear live). Anyone can move, scale, rotate, re-layer or delete
/// any object; undo and redo are per person (§7.4).
public struct RakugakiDocument: Sendable, Equatable {
    /// `heartRoll` is a roll stamp: a repeating pattern laid along the stroke.
    public enum Pen: String, Codable, Sendable { case neon, glitter, outline, highlighter, heartRoll, eraser }

    public enum Content: Equatable, Sendable, Codable {
        case stroke(pen: Pen, colour: UInt32, width: Double, points: [Point])
        case sticker(String)                 // an emoji, Genmoji id or pack sticker id
        case image(String)                   // a stored image (scan, own sticker, AI result) by reference
        case text(String, style: String)
        case nameTag(UUID)
        case model3D(String)
    }

    /// How a 3D sticker is turned, in degrees, one value per rotation ring (boards 7.4e "Turn, size and snap").
    public struct Orientation3D: Equatable, Sendable, Codable {
        public var pitch: Double
        public var yaw: Double
        public var roll: Double

        public init(pitch: Double, yaw: Double, roll: Double) {
            self.pitch = pitch
            self.yaw = yaw
            self.roll = roll
        }

        /// A three-quarter view, so a newly placed sticker reads as 3D straight away.
        public static let standard = Orientation3D(pitch: 10, yaw: -24, roll: 0)

        /// Wraps each angle into -180...180.
        public var normalised: Orientation3D {
            func wrap(_ a: Double) -> Double {
                let r = (a + 180).truncatingRemainder(dividingBy: 360)
                return (r < 0 ? r + 360 : r) - 180
            }
            return Orientation3D(pitch: wrap(pitch), yaw: wrap(yaw), roll: wrap(roll))
        }
    }

    public struct Item: Equatable, Sendable, Identifiable, Codable {
        public let id: UUID
        public let author: UUID
        public var content: Content
        public var center: Point
        public var scale: Double
        public var rotation: Double
        public var z: Int
        public var faceAnchor: Int?
        /// 3D stickers only; nil means `Orientation3D.standard`. Optional so documents saved before it still decode.
        public var orientation: Orientation3D?
        /// 3D stickers only: lit to match the photo's light. nil means off.
        public var matchesLight: Bool?
        /// How the sticker moves on the canvas and in the animated sheet (an app motion id such as "bounce"); nil means
        /// still. Optional so documents and live peers from before animated stickers still decode.
        public var motion: String?
        /// For Pirikura's drawn pack stickers: which art it is ("pack/key/finish"), so its parts (blink, wings, notes)
        /// can move. nil for everything else.
        public var art: String?

        public init(id: UUID, author: UUID, content: Content, center: Point, scale: Double, rotation: Double, z: Int, faceAnchor: Int?,
                    orientation: Orientation3D? = nil, matchesLight: Bool? = nil, motion: String? = nil, art: String? = nil) {
            self.id = id
            self.author = author
            self.content = content
            self.center = center
            self.scale = scale
            self.rotation = rotation
            self.z = z
            self.faceAnchor = faceAnchor
            self.orientation = orientation
            self.matchesLight = matchesLight
            self.motion = motion
            self.art = art
        }
    }

    public enum Op: Equatable, Sendable, Codable {
        case add(shot: Int, item: Item)
        case transform(shot: Int, id: UUID, center: Point, scale: Double, rotation: Double)
        case reorder(shot: Int, id: UUID, z: Int)
        case delete(shot: Int, id: UUID)
        case restore(shot: Int, item: Item)
        case background(shot: Int, id: String?)
        /// An AI art style over the whole shot (owner decision: per shot, undoable).
        case style(shot: Int, id: String?)
        /// A 3D sticker's turn on its three axes.
        case orient(shot: Int, id: UUID, orientation: Orientation3D?)
        /// Which face (left to right in the shot) a sticker is snapped to; nil when it isn't.
        case anchor(shot: Int, id: UUID, face: Int?)
        /// Whether a 3D sticker is lit like the photo.
        case light(shot: Int, id: UUID, matches: Bool?)
    }

    public private(set) var shots: [Int: [Item]] = [:]
    public private(set) var backgrounds: [Int: String] = [:]
    public private(set) var styles: [Int: String] = [:]
    /// Who holds which object right now (two people, one sticker: whoever holds it has it).
    public private(set) var held: [UUID: UUID] = [:]
    private var undoStacks: [UUID: [[Op]]] = [:]
    private var redoStacks: [UUID: [[Op]]] = [:]

    public init() {}

    public func items(on shot: Int) -> [Item] { (shots[shot] ?? []).sorted { $0.z < $1.z } }

    /// How decorated each shot is, for the default hero choice.
    public var decorationCounts: [Int: Int] { shots.mapValues(\.count) }

    // MARK: Editing (local actions, recorded for the author's undo)

    @discardableResult
    public mutating func add(_ content: Content, to shot: Int, at center: Point = .center, by author: UUID,
                             scale: Double = 1, id: UUID = UUID(), motion: String? = nil, art: String? = nil) -> Item {
        let top = (shots[shot]?.map(\.z).max() ?? 0) + 1
        let item = Item(id: id, author: author, content: content, center: center, scale: scale, rotation: 0, z: top, faceAnchor: nil,
                        motion: motion, art: art)
        perform([.add(shot: shot, item: item)], by: author)
        return item
    }

    /// "All shots": copy an object onto every shot (owner decision), as one undo step.
    public mutating func copyToAllShots(_ id: UUID, from shot: Int, shotCount: Int, by author: UUID) {
        guard let source = shots[shot]?.first(where: { $0.id == id }) else { return }
        var ops: [Op] = []
        for other in 0..<shotCount where other != shot {
            let top = (shots[other]?.map(\.z).max() ?? 0) + 1
            ops.append(.add(shot: other, item: Item(id: UUID(), author: author, content: source.content, center: source.center,
                                                    scale: source.scale, rotation: source.rotation, z: top, faceAnchor: nil,
                                                    orientation: source.orientation, matchesLight: source.matchesLight,
                                                    motion: source.motion, art: source.art)))
        }
        perform(ops, by: author)
    }

    @discardableResult
    public mutating func transform(_ id: UUID, on shot: Int, center: Point, scale: Double, rotation: Double, by author: UUID) -> Bool {
        guard let holder = held[id], holder != author else {
            var ops: [Op] = [.transform(shot: shot, id: id, center: center, scale: min(8, max(0.1, scale)), rotation: rotation)]
            // Moving a snapped sticker by hand unsnaps it (in the same undo step).
            if shots[shot]?.first(where: { $0.id == id })?.faceAnchor != nil { ops.append(.anchor(shot: shot, id: id, face: nil)) }
            perform(ops, by: author)
            return true
        }
        return false
    }

    /// Turns a 3D sticker on its three axes (one undo step per ring drag).
    @discardableResult
    public mutating func orient(_ id: UUID, on shot: Int, to orientation: Orientation3D, by author: UUID) -> Bool {
        if let holder = held[id], holder != author { return false }
        perform([.orient(shot: shot, id: id, orientation: orientation.normalised)], by: author)
        return true
    }

    /// Snaps a sticker to a face: it takes the face's place, size and angle, as one undo step.
    @discardableResult
    public mutating func snap(_ id: UUID, on shot: Int, toFace face: Int, center: Point, scale: Double, rotation: Double,
                              orientation: Orientation3D?, by author: UUID) -> Bool {
        if let holder = held[id], holder != author { return false }
        var ops: [Op] = [.transform(shot: shot, id: id, center: center, scale: min(8, max(0.1, scale)), rotation: rotation)]
        if let orientation { ops.append(.orient(shot: shot, id: id, orientation: orientation.normalised)) }
        ops.append(.anchor(shot: shot, id: id, face: face))
        perform(ops, by: author)
        return true
    }

    public mutating func setMatchesLight(_ matches: Bool, for id: UUID, on shot: Int, by author: UUID) {
        if let holder = held[id], holder != author { return }
        perform([.light(shot: shot, id: id, matches: matches ? true : nil)], by: author)
    }

    public mutating func bringToFront(_ id: UUID, on shot: Int, by author: UUID) {
        let top = (shots[shot]?.map(\.z).max() ?? 0) + 1
        perform([.reorder(shot: shot, id: id, z: top)], by: author)
    }

    public mutating func sendToBack(_ id: UUID, on shot: Int, by author: UUID) {
        let bottom = (shots[shot]?.map(\.z).min() ?? 0) - 1
        perform([.reorder(shot: shot, id: id, z: bottom)], by: author)
    }

    public mutating func delete(_ id: UUID, on shot: Int, by author: UUID) {
        guard held[id] == nil || held[id] == author else { return }
        perform([.delete(shot: shot, id: id)], by: author)
    }

    public mutating func setBackground(_ background: String?, on shot: Int, by author: UUID) {
        perform([.background(shot: shot, id: background)], by: author)
    }

    public mutating func setStyle(_ style: String?, on shot: Int, by author: UUID) {
        perform([.style(shot: shot, id: style)], by: author)
    }

    /// A style on several shots, as one undo step (an Image Playground style on the shots it could draw).
    public mutating func setStyle(_ style: String?, onShots shots: [Int], by author: UUID) {
        perform(shots.map { .style(shot: $0, id: style) }, by: author)
    }

    /// "All shots" for a style, as one undo step.
    public mutating func setStyleOnAllShots(_ style: String?, shotCount: Int, by author: UUID) {
        perform((0..<shotCount).map { .style(shot: $0, id: style) }, by: author)
    }

    // MARK: Holding (live sessions)

    /// Grab an object; fails while someone else holds it.
    @discardableResult
    public mutating func grab(_ id: UUID, by person: UUID) -> Bool {
        if let holder = held[id], holder != person { return false }
        held[id] = person
        return true
    }

    public mutating func release(_ id: UUID, by person: UUID) {
        if held[id] == person { held[id] = nil }
    }

    /// A grab or let-go from another phone. Two grabs that cross on the way are settled the same way on every phone
    /// (the lower person id keeps it), so everyone agrees who has it. Returns whether `person` now holds it.
    @discardableResult
    public mutating func remoteHold(_ id: UUID, by person: UUID, holding: Bool) -> Bool {
        guard holding else { release(id, by: person); return false }
        if let holder = held[id], holder != person, holder.uuidString < person.uuidString { return false }
        held[id] = person
        return true
    }

    /// The host's holds when catching up: friends' holds are replaced by the host's (releases missed while away are
    /// gone), and this person's own holds stay.
    public mutating func adoptHolds(_ holds: [UUID: UUID], keeping person: UUID) {
        held = held.filter { $0.value == person }.merging(holds.filter { $0.value != person }) { mine, _ in mine }
    }

    /// Lets go of everything someone holds (they left, or went quiet).
    public mutating func releaseAll(by person: UUID) {
        held = held.filter { $0.value != person }
    }

    // MARK: Undo per person

    public func canUndo(_ person: UUID) -> Bool { !(undoStacks[person]?.isEmpty ?? true) }
    public func canRedo(_ person: UUID) -> Bool { !(redoStacks[person]?.isEmpty ?? true) }

    public mutating func undo(_ person: UUID) {
        guard var stack = undoStacks[person], let step = stack.popLast() else { return }
        undoStacks[person] = stack
        let inverse = step.reversed().compactMap(inverseOf)
        lastOps = inverse
        for op in inverse { apply(op) }
        redoStacks[person, default: []].append(step)
    }

    public mutating func redo(_ person: UUID) {
        guard var stack = redoStacks[person], let step = stack.popLast() else { return }
        redoStacks[person] = stack
        var replay: [Op] = []
        for op in step {
            replay.append(op)
            apply(op)
        }
        lastOps = replay
        undoStacks[person, default: []].append(replay)
    }

    // MARK: Applying

    /// Everything on every shot as operations, for someone who joins late: each object as it is now, then
    /// backgrounds and styles.
    public func snapshot() -> [Op] {
        var ops: [Op] = []
        for shot in shots.keys.sorted() {
            ops += items(on: shot).map { .add(shot: shot, item: $0) }
        }
        ops += backgrounds.keys.sorted().map { .background(shot: $0, id: backgrounds[$0]) }
        ops += styles.keys.sorted().map { .style(shot: $0, id: styles[$0]) }
        return ops
    }

    /// Replaces every shot's decoration with a snapshot from the host (catching up after joining late or coming back).
    /// Holds and this person's undo history stay.
    public mutating func adopt(_ snapshot: [Op]) {
        shots = [:]
        backgrounds = [:]
        styles = [:]
        for op in snapshot { apply(op) }
    }

    /// Applies operations that came from someone else (no undo entry for this phone).
    public mutating func applyRemote(_ ops: [Op]) { for op in ops { apply(op) } }

    /// The operations of the last local edit, to send to friends in a live session.
    public private(set) var lastOps: [Op] = []

    /// Hands over the last edit's operations once, so an edit that changed nothing never re-sends an older one.
    public mutating func takeLastOps() -> [Op] {
        defer { lastOps = [] }
        return lastOps
    }

    private mutating func perform(_ ops: [Op], by author: UUID) {
        lastOps = ops
        // Record what each op replaces so it can be undone exactly.
        var recorded: [Op] = []
        for op in ops {
            recorded.append(snapshotted(op))
            apply(op)
        }
        undoStacks[author, default: []].append(recorded)
        redoStacks[author] = []
    }

    /// Inverse information: for transforms, reorders, deletes and backgrounds we keep the previous state alongside.
    private var previous: [String: Op] = [:]

    private mutating func snapshotted(_ op: Op) -> Op {
        switch op {
        case .transform(let shot, let id, _, _, _):
            if let item = shots[shot]?.first(where: { $0.id == id }) {
                previous[key(op)] = .transform(shot: shot, id: id, center: item.center, scale: item.scale, rotation: item.rotation)
            }
        case .reorder(let shot, let id, _):
            if let item = shots[shot]?.first(where: { $0.id == id }) { previous[key(op)] = .reorder(shot: shot, id: id, z: item.z) }
        case .delete(let shot, let id):
            if let item = shots[shot]?.first(where: { $0.id == id }) { previous[key(op)] = .restore(shot: shot, item: item) }
        case .background(let shot, _):
            previous[key(op)] = .background(shot: shot, id: backgrounds[shot])
        case .style(let shot, _):
            previous[key(op)] = .style(shot: shot, id: styles[shot])
        case .orient(let shot, let id, _):
            if let item = shots[shot]?.first(where: { $0.id == id }) { previous[key(op)] = .orient(shot: shot, id: id, orientation: item.orientation) }
        case .anchor(let shot, let id, _):
            if let item = shots[shot]?.first(where: { $0.id == id }) { previous[key(op)] = .anchor(shot: shot, id: id, face: item.faceAnchor) }
        case .light(let shot, let id, _):
            if let item = shots[shot]?.first(where: { $0.id == id }) { previous[key(op)] = .light(shot: shot, id: id, matches: item.matchesLight) }
        default: break
        }
        return op
    }

    private func key(_ op: Op) -> String { "\(op)" }

    private func inverseOf(_ op: Op) -> Op? {
        switch op {
        case .add(let shot, let item): .delete(shot: shot, id: item.id)
        case .restore(let shot, let item): .delete(shot: shot, id: item.id)
        default: previous[key(op)]
        }
    }

    private mutating func apply(_ op: Op) {
        switch op {
        case .add(let shot, let item), .restore(let shot, let item):
            if !(shots[shot]?.contains { $0.id == item.id } ?? false) { shots[shot, default: []].append(item) }
        case .transform(let shot, let id, let center, let scale, let rotation):
            guard let i = shots[shot]?.firstIndex(where: { $0.id == id }) else { return }
            shots[shot]![i].center = center
            shots[shot]![i].scale = scale
            shots[shot]![i].rotation = rotation
        case .reorder(let shot, let id, let z):
            guard let i = shots[shot]?.firstIndex(where: { $0.id == id }) else { return }
            shots[shot]![i].z = z
        case .delete(let shot, let id):
            shots[shot]?.removeAll { $0.id == id }
            held[id] = nil
        case .background(let shot, let id):
            backgrounds[shot] = id
        case .style(let shot, let id):
            styles[shot] = id
        case .orient(let shot, let id, let orientation):
            guard let i = shots[shot]?.firstIndex(where: { $0.id == id }) else { return }
            shots[shot]![i].orientation = orientation
        case .anchor(let shot, let id, let face):
            guard let i = shots[shot]?.firstIndex(where: { $0.id == id }) else { return }
            shots[shot]![i].faceAnchor = face
        case .light(let shot, let id, let matches):
            guard let i = shots[shot]?.firstIndex(where: { $0.id == id }) else { return }
            shots[shot]![i].matchesLight = matches
        }
    }
}

extension RakugakiDocument.Op: CustomStringConvertible {
    public var description: String {
        switch self {
        case .add(let s, let i): "add-\(s)-\(i.id)"
        case .transform(let s, let id, let c, let sc, let r): "tf-\(s)-\(id)-\(c.x),\(c.y)-\(sc)-\(r)"
        case .reorder(let s, let id, let z): "z-\(s)-\(id)-\(z)"
        case .delete(let s, let id): "del-\(s)-\(id)"
        case .restore(let s, let i): "res-\(s)-\(i.id)"
        case .background(let s, let id): "bg-\(s)-\(id ?? "none")"
        case .style(let s, let id): "st-\(s)-\(id ?? "none")"
        case .orient(let s, let id, let o): "or-\(s)-\(id)-" + (o.map { "\($0.pitch),\($0.yaw),\($0.roll)" } ?? "none")
        case .anchor(let s, let id, let f): "an-\(s)-\(id)-" + (f.map(String.init) ?? "none")
        case .light(let s, let id, let m): "li-\(s)-\(id)-" + (m.map { String($0) } ?? "none")
        }
    }
}
