import Foundation

/// Who is decorating where in Shoot Together (boards 7.4 "Rakugaki (group)"): each friend's shot and finger, and the
/// strokes they are drawing right now. Times are seconds on this phone's own clock; nothing here is authoritative,
/// it only draws markers, so a lost message just means a marker catches up on the next one.
public struct RakugakiPresence: Sendable, Equatable {
    public struct Cursor: Sendable, Equatable {
        public var shot: Int
        /// Where the finger is, or was last, on this shot (0…1); nil until they touch it.
        public var point: Point?
        /// Whether the finger is down right now.
        public var touching: Bool
        public var seen: Double
    }

    /// A stroke while it is being drawn on someone else's phone (boards 7.4a "Strokes stream to friends").
    public struct LiveStroke: Sendable, Equatable, Identifiable {
        public let id: UUID
        public let author: UUID
        public let shot: Int
        public let pen: RakugakiDocument.Pen
        public let colour: UInt32
        public let width: Double
        public var points: [Point]
        public var seen: Double
    }

    /// A friend's marker disappears after this long without a word (they left, or their phone dropped).
    public static let cursorTimeout: Double = 6
    /// An unfinished stroke disappears after this long without new points.
    public static let strokeTimeout: Double = 10

    public private(set) var cursors: [UUID: Cursor] = [:]
    public private(set) var strokes: [UUID: LiveStroke] = [:]
    /// Friends by how recently they moved or changed shot, most recent first.
    public private(set) var recent: [UUID] = []

    public init() {}

    /// A friend's presence: `point` is their finger while it's down, nil when lifted (the marker stays where it was).
    public mutating func update(_ person: UUID, shot: Int, point: Point?, at now: Double) {
        let old = cursors[person]
        let moved = old?.shot != shot || point != nil
        let kept = old?.shot == shot ? old?.point : nil
        cursors[person] = Cursor(shot: shot, point: point ?? kept, touching: point != nil, seen: now)
        if moved || !recent.contains(person) {
            recent.removeAll { $0 == person }
            recent.insert(person, at: 0)
        }
    }

    /// The friends on a shot, for the dots on its thumbnail.
    public func people(on shot: Int) -> [UUID] { recent.filter { cursors[$0]?.shot == shot } }

    /// The friend who moved last and the shot they're on, for the "Hana on shot 4" pill.
    public var latest: (person: UUID, shot: Int)? {
        guard let person = recent.first, let cursor = cursors[person] else { return nil }
        return (person, cursor.shot)
    }

    /// Points for a stroke in progress, from index `from` on. A repeat replaces what was there; a gap (a lost
    /// message) appends anyway, and the finished stroke puts it right.
    public mutating func stroke(_ id: UUID, author: UUID, shot: Int, pen: RakugakiDocument.Pen, colour: UInt32, width: Double,
                                from: Int, points: [Point], at now: Double) {
        var live = strokes[id] ?? LiveStroke(id: id, author: author, shot: shot, pen: pen, colour: colour, width: width, points: [], seen: now)
        if from <= live.points.count {
            live.points = Array(live.points.prefix(max(0, from))) + points
        } else {
            live.points += points
        }
        live.seen = now
        strokes[id] = live
    }

    /// The strokes being drawn on a shot right now.
    public func strokes(on shot: Int) -> [LiveStroke] { strokes.values.filter { $0.shot == shot }.sorted { $0.seen < $1.seen } }

    /// A finished stroke arrives as an ordinary add with the same id: stop drawing the live copy.
    public mutating func finished(_ ops: [RakugakiDocument.Op]) {
        for op in ops {
            if case .add(_, let item) = op { strokes[item.id] = nil }
        }
    }

    /// Drops quiet friends and abandoned strokes; returns the friends who went quiet (so their holds can be let go).
    @discardableResult
    public mutating func prune(at now: Double) -> [UUID] {
        strokes = strokes.filter { now - $0.value.seen < Self.strokeTimeout }
        let gone = cursors.filter { now - $0.value.seen >= Self.cursorTimeout }.map(\.key)
        for person in gone { cursors[person] = nil }
        recent.removeAll { cursors[$0] == nil }
        return gone
    }

    public mutating func remove(_ person: UUID) {
        cursors[person] = nil
        recent.removeAll { $0 == person }
        strokes = strokes.filter { $0.value.author != person }
    }

    /// Each person's colour, the same on every phone: their place in the host's roster (the host first), and for
    /// anyone not in it yet, a value taken from their id.
    public static func colourIndex(of person: UUID, in roster: [UUID]) -> Int {
        roster.firstIndex(of: person) ?? Int(person.uuid.0)
    }
}

/// Lets a message through at most once per interval (presence at about 10 Hz).
public struct SendThrottle: Sendable, Equatable {
    public let interval: Double
    public private(set) var last: Double = -.greatestFiniteMagnitude

    public init(interval: Double) { self.interval = interval }

    public mutating func ready(at now: Double) -> Bool {
        guard now - last >= interval else { return false }
        last = now
        return true
    }

    public mutating func reset() { last = -.greatestFiniteMagnitude }
}
