import Foundation

/// Shared clock for Shoot Together (§4): every phone hits zero and captures at the same instant, timed against the
/// host's clock rather than message arrival. Each guest pings the host over the data channel and estimates the offset
/// NTP-style, trusting the samples with the shortest round trip.
public struct ClockSync: Sendable, Equatable {
    /// One ping: guest sent at `sent`, host received at `hostReceived`, host replied at `hostSent`, guest got it at
    /// `received`. Guest times are on the guest's clock, host times on the host's.
    public struct Sample: Sendable, Equatable {
        public let sent: Double
        public let hostReceived: Double
        public let hostSent: Double
        public let received: Double

        public init(sent: Double, hostReceived: Double, hostSent: Double, received: Double) {
            self.sent = sent
            self.hostReceived = hostReceived
            self.hostSent = hostSent
            self.received = received
        }

        /// host clock − guest clock
        public var offset: Double { ((hostReceived - sent) + (hostSent - received)) / 2 }
        public var roundTrip: Double { (received - sent) - (hostSent - hostReceived) }
    }

    public static let maxSamples = 16
    public private(set) var samples: [Sample] = []

    public init() {}

    public mutating func add(_ sample: Sample) {
        guard sample.roundTrip >= 0 else { return }
        samples.append(sample)
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }
    }

    /// The offset from the quickest third of the samples (at least one), median of those.
    public var offset: Double? {
        guard !samples.isEmpty else { return nil }
        let best = samples.sorted { $0.roundTrip < $1.roundTrip }.prefix(max(1, samples.count / 3))
        let offsets = best.map(\.offset).sorted()
        return offsets[offsets.count / 2]
    }

    /// Half the best round trip: the worst error the offset can have, used to decide whether a phone is in sync.
    public var uncertainty: Double? {
        samples.map(\.roundTrip).min().map { $0 / 2 }
    }

    public func hostTime(fromLocal local: Double) -> Double? { offset.map { local + $0 } }
    public func localTime(fromHost host: Double) -> Double? { offset.map { host - $0 } }

    /// The budget for shutter sync error; phones above it show "syncing" instead of their own countdown.
    public static let syncBudget = 0.020

    public var isInSync: Bool { (uncertainty ?? .infinity) <= Self.syncBudget }
}

/// The host announces when shot N fires on its clock; each phone counts down locally to its own equivalent time and
/// plays the booth sounds itself (§5: never streamed).
public struct ShutterPlan: Sendable, Equatable, Codable {
    public let shot: Int
    /// Host-clock time at which every phone captures.
    public let fireAt: Double
    public let countdown: Int

    public init(shot: Int, fireAt: Double, countdown: Int) {
        self.shot = shot
        self.fireAt = fireAt
        self.countdown = countdown
    }

    /// The host schedules far enough ahead for the plan to reach everyone before the countdown starts.
    public static func schedule(shot: Int, hostNow: Double, countdown: Int, lead: Double = 0.5) -> ShutterPlan {
        ShutterPlan(shot: shot, fireAt: hostNow + lead + Double(countdown), countdown: countdown)
    }

    /// What a phone shows at local time `now`: the number on screen (3, 2, 1), or nil before the countdown starts and
    /// after zero.
    public func displayed(atLocal now: Double, clock: ClockSync) -> Int? {
        guard let fire = clock.localTime(fromHost: fireAt) else { return nil }
        let left = fire - now
        guard left > 0, left <= Double(countdown) else { return nil }
        return Int(left.rounded(.up))
    }
}
