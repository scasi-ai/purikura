import Foundation

/// One purikura session. Solo is the same model with one participant and no network (spec §1): the phases, rules and
/// output are shared by every mode, so there is one code path.
public struct BoothSession: Sendable, Equatable {
    public enum Mode: String, Codable, Sendable { case solo, live, passAround, relay }
    public enum Output: String, Codable, Sendable { case sheet, postcard }

    public enum Phase: Equatable, Sendable {
        case lobby
        case shooting(shot: Int)
        case reviewing(shot: Int)
        case rakugaki
        case choosing
        case reveal
        case finished
    }

    public enum Failure: Error, Equatable {
        case notHost
        case needsAFriend
        case wrongPhase
        case noSuchShot
        case redoNotAllowed
        case alreadyExtended
        case canvasLocked
        case pickSix(count: Int)
        case unknownParticipant
        case boothFull
        case cannotConvert
    }

    public static let maxParticipants = 6

    public private(set) var mode: Mode
    public let output: Output
    public private(set) var settings: BoothSettings
    public private(set) var participants: [Participant]
    public private(set) var phase: Phase = .lobby
    public private(set) var shots: [Shot] = []
    /// Shots taken before a Solo session became a booth (§1 "Invite friends"; owner ruling: kept, just you).
    public private(set) var soloShotCount = 0
    public private(set) var rakugakiStartedAt: Date?
    public private(set) var extended = false
    public private(set) var picks: [UUID: [Int]] = [:]

    public init(mode: Mode, output: Output = .sheet, host: Participant, settings: BoothSettings = BoothSettings()) {
        self.mode = mode
        self.output = output
        var settings = settings
        if output == .postcard { settings.shotCount = 1 }
        if mode != .solo, settings.rakugakiSeconds == nil { settings.rakugakiSeconds = 120 }
        self.settings = settings
        self.participants = [host]
    }

    public var host: Participant { participants[0] }
    public var isGroup: Bool { mode != .solo }

    // MARK: Lobby

    public mutating func join(_ person: Participant) throws {
        guard isGroup else { throw Failure.wrongPhase }
        guard participants.count < Self.maxParticipants else { throw Failure.boothFull }
        guard !participants.contains(where: { $0.id == person.id }) else { return }
        var person = person
        person.displayName = uniqueName(person.displayName)
        participants.append(person)
    }

    /// Anyone can leave at any time and disappears from later shots (§9). The host leaving ends the session elsewhere.
    public mutating func leave(_ id: UUID) {
        guard id != host.id else { return }
        participants.removeAll { $0.id == id }
        picks[id] = nil
    }

    public mutating func update(_ settings: BoothSettings, by id: UUID) throws {
        guard id == host.id else { throw Failure.notHost }
        guard phase == .lobby else { throw Failure.wrongPhase }
        var settings = settings
        if output == .postcard { settings.shotCount = 1 }
        if isGroup, settings.rakugakiSeconds == nil { settings.rakugakiSeconds = 120 }
        self.settings = settings
    }

    /// Solo starts at once (Solo skips the lobby); a live booth needs at least one friend.
    public mutating func start(by id: UUID) throws {
        guard id == host.id else { throw Failure.notHost }
        guard phase == .lobby else { throw Failure.wrongPhase }
        if mode == .live, participants.count < 2 { throw Failure.needsAFriend }
        phase = .shooting(shot: 0)
    }

    /// Solo becomes a live booth without starting over; shots already taken stay (they show just the host).
    public mutating func convertToLive(by id: UUID) throws {
        guard mode == .solo, id == host.id else { throw Failure.cannotConvert }
        switch phase {
        case .lobby, .shooting, .reviewing: break
        default: throw Failure.cannotConvert
        }
        mode = .live
        soloShotCount = shots.count
        if settings.rakugakiSeconds == nil { settings.rakugakiSeconds = 120 }
    }

    // MARK: Shoot

    public mutating func captured(at index: Int) throws {
        guard case .shooting(let current) = phase, current == index else { throw Failure.wrongPhase }
        let pictured = participants.map(\.id)
        if let existing = shots.firstIndex(where: { $0.index == index }) {
            shots[existing].pictured = pictured
            shots[existing].takes += 1
        } else {
            shots.append(Shot(index: index, pictured: pictured))
        }
        phase = .reviewing(shot: index)
    }

    /// After the two-second look: on to the next pose, or rakugaki after the last one.
    public mutating func next() throws {
        guard case .reviewing(let index) = phase else { throw Failure.wrongPhase }
        if let missing = (0..<settings.shotCount).first(where: { i in !shots.contains { $0.index == i } }), missing > index {
            phase = .shooting(shot: missing)
        } else if shots.count >= settings.shotCount {
            phase = .rakugaki
        } else {
            phase = .shooting(shot: index + 1)
        }
    }

    /// Any shot can be redone (owner decision); in a group only the host decides.
    public mutating func redo(_ index: Int, by id: UUID) throws {
        guard shots.contains(where: { $0.index == index }) else { throw Failure.noSuchShot }
        guard !isGroup || id == host.id else { throw Failure.redoNotAllowed }
        switch phase {
        case .shooting, .reviewing: phase = .shooting(shot: index)
        default: throw Failure.redoNotAllowed
        }
    }

    /// A guest's copy of a live session takes the host's finished shots as they are and goes to rakugaki.
    public mutating func adoptShots(_ indices: [Int], roster: [Participant]) {
        participants = roster.isEmpty ? participants : roster
        shots = indices.sorted().map { Shot(index: $0, pictured: participants.map(\.id)) }
        phase = .rakugaki
    }

    /// The host's latest roster (someone joined or came back during rakugaki), host first.
    public mutating func adoptRoster(_ roster: [Participant]) {
        guard !roster.isEmpty else { return }
        participants = roster
    }

    /// The host's timer for someone who joined or came back during rakugaki: when it started and whether +30 s
    /// was used, so everyone's canvas locks together.
    public mutating func adoptRakugakiClock(startedAt: Date?, extended: Bool) {
        guard phase == .rakugaki else { return }
        if let startedAt { rakugakiStartedAt = startedAt }
        if extended { self.extended = true }
    }

    // MARK: Rakugaki

    public mutating func beginRakugaki(at date: Date) throws {
        guard phase == .rakugaki, rakugakiStartedAt == nil else { throw Failure.wrongPhase }
        rakugakiStartedAt = date
    }

    /// One +30 s per session: the host in a group, the person themselves in Solo.
    public mutating func extend(by id: UUID) throws {
        guard phase == .rakugaki, settings.rakugakiSeconds != nil else { throw Failure.wrongPhase }
        guard !isGroup || id == host.id else { throw Failure.notHost }
        guard !extended else { throw Failure.alreadyExtended }
        extended = true
    }

    /// Seconds left, or nil when there's no timer (Solo with "None"). Never negative.
    public func secondsLeft(at date: Date) -> Double? {
        guard let total = settings.rakugakiSeconds else { return nil }
        guard let start = rakugakiStartedAt else { return Double(total + (extended ? 30 : 0)) }
        return max(0, Double(total + (extended ? 30 : 0)) - date.timeIntervalSince(start))
    }

    /// The warning shows this many seconds before the canvas locks (§7.4 "locks three seconds after a warning").
    public static let lockWarning: Double = 3

    public func isWarning(at date: Date) -> Bool {
        guard let left = secondsLeft(at: date) else { return false }
        return left > 0 && left <= Self.lockWarning
    }

    public func isLocked(at date: Date) -> Bool {
        phase != .rakugaki || secondsLeft(at: date) == 0
    }

    /// Finish rakugaki: when the timer runs out, or the Finish button with no timer.
    public mutating func finishRakugaki(at date: Date, by id: UUID) throws {
        guard phase == .rakugaki else { throw Failure.wrongPhase }
        if let left = secondsLeft(at: date), left > 0, isGroup, id != host.id { throw Failure.notHost }
        phase = .choosing
    }

    // MARK: Sheets

    /// The shots a person's sheet can use: with 6 shots all of them, with 7 or 8 their six picks (owner ruling).
    public func sheetShots(for id: UUID) -> [Int] {
        let all = shots.map(\.index).sorted()
        if output == .postcard { return Array(all.prefix(1)) }
        if all.count <= 6 { return all }
        return picks[id] ?? Array(all.prefix(6))
    }

    public mutating func pick(_ indices: [Int], for id: UUID) throws {
        guard phase == .choosing else { throw Failure.wrongPhase }
        guard participants.contains(where: { $0.id == id }) else { throw Failure.unknownParticipant }
        let unique = Array(Set(indices)).sorted()
        guard unique.count == 6, unique.allSatisfy({ i in shots.contains { $0.index == i } }) else {
            throw Failure.pickSix(count: unique.count)
        }
        picks[id] = unique
    }

    public mutating func reveal() throws {
        guard phase == .choosing else { throw Failure.wrongPhase }
        phase = .reveal
    }

    public mutating func finish() {
        phase = .finished
    }

    // MARK: Names

    /// Duplicate display names get a letter: "Mei", "Mei R." (lobby board).
    func uniqueName(_ name: String) -> String {
        let taken = Set(participants.map(\.displayName))
        guard taken.contains(name) else { return name }
        for letter in "ABCDEFGHJKLMNPQRSTUVWXYZ" {
            let candidate = "\(name) \(letter)."
            if !taken.contains(candidate) { return candidate }
        }
        return "\(name) \(participants.count + 1)"
    }
}

public struct Participant: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var displayName: String
    public var handle: String?

    public init(id: UUID = UUID(), displayName: String, handle: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.handle = handle
    }
}

public struct Shot: Codable, Sendable, Equatable {
    public let index: Int
    /// Who was in the booth when it was taken (later shots re-layout without people who left).
    public var pictured: [UUID]
    public var takes = 1

    public init(index: Int, pictured: [UUID]) {
        self.index = index
        self.pictured = pictured
    }
}

public struct BoothSettings: Codable, Sendable, Equatable {
    /// auto: a countdown per shot; tap: the shutter button; pose: a ✌️ to the camera; smile: a smile (both hands-free).
    public enum Shutter: String, Codable, Sendable, CaseIterable { case auto, tap, pose, smile }

    public static let countdowns = [3, 5, 10]
    public static let shotCounts = 6...8
    public static let rakugakiChoices: [Int?] = [90, 120, 180, nil]

    public var countdown: Int { didSet { if !Self.countdowns.contains(countdown) { countdown = oldValue } } }
    public var shotCount: Int { didSet { shotCount = min(max(shotCount, 1), Self.shotCounts.upperBound) } }
    public var shutter: Shutter
    /// nil means no timer, which only Solo allows.
    public var rakugakiSeconds: Int?

    public init(countdown: Int = 3, shotCount: Int = 6, shutter: Shutter = .auto, rakugakiSeconds: Int? = 120) {
        self.countdown = Self.countdowns.contains(countdown) ? countdown : 3
        self.shotCount = min(max(shotCount, 1), Self.shotCounts.upperBound)
        self.shutter = shutter
        self.rakugakiSeconds = rakugakiSeconds
    }
}
