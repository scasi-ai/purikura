import Foundation
import Testing
@testable import PirikuraCore

@Test func clockOffsetComesFromTheQuickestPings() {
    var clock = ClockSync()
    #expect(clock.offset == nil)
    // Host clock is 5.000 s ahead. Pings with symmetric delay give the exact offset; slow, lopsided ones would mislead.
    let trueOffset = 5.0
    for (k, (up, down)) in [(0.004, 0.004), (0.150, 0.010), (0.003, 0.003), (0.090, 0.200), (0.005, 0.005), (0.004, 0.006)].enumerated() {
        let sent = Double(k) * 10
        let hostReceived = sent + up + trueOffset
        let hostSent = hostReceived + 0.001
        clock.add(.init(sent: sent, hostReceived: hostReceived, hostSent: hostSent, received: hostSent - trueOffset + down))
    }
    #expect(abs(clock.offset! - trueOffset) < 0.002)
    #expect(clock.uncertainty! <= 0.0031)
    #expect(clock.isInSync)
    #expect(abs(clock.hostTime(fromLocal: 100)! - 105) < 0.002)
}

@Test func impossibleSamplesAreIgnoredAndOnlyTheLatestAreKept() {
    var clock = ClockSync()
    clock.add(.init(sent: 10, hostReceived: 0, hostSent: 20, received: 11)) // negative round trip
    #expect(clock.samples.isEmpty)
    for k in 0..<40 { clock.add(.init(sent: Double(k), hostReceived: Double(k) + 1, hostSent: Double(k) + 1, received: Double(k) + 0.2)) }
    #expect(clock.samples.count == ClockSync.maxSamples)
    #expect(clock.samples.first?.sent == 24)
}

@Test func slowLinksAreNotInSync() {
    var clock = ClockSync()
    clock.add(.init(sent: 0, hostReceived: 0.2, hostSent: 0.2, received: 0.4))
    #expect(!clock.isInSync)
}

@Test func everyPhoneCountsDownToTheSameHostInstant() {
    let plan = ShutterPlan.schedule(shot: 2, hostNow: 1000, countdown: 3)
    #expect(plan.fireAt == 1003.5)
    var guest = ClockSync()
    guest.add(.init(sent: 0, hostReceived: 900.002, hostSent: 900.002, received: 0.004)) // host 900 s ahead
    // Guest local 103.5 == host 1003.5: zero. Half a second before: shows 1.
    #expect(plan.displayed(atLocal: 103.0, clock: guest) == 1)
    #expect(plan.displayed(atLocal: 101.0, clock: guest) == 3)
    #expect(plan.displayed(atLocal: 100.0, clock: guest) == nil)
    #expect(plan.displayed(atLocal: 103.6, clock: guest) == nil)
}

private func person(_ face: Double, depth: Double? = nil, pinX: Double? = nil, front: Bool? = nil, id: UUID = UUID()) -> SceneLayout.Person {
    SceneLayout.Person(id: id, cutout: (720, 1280), faceHeight: face, depth: depth, pinnedX: pinX, pinnedFront: front)
}

@Test func headsEndUpTheSameSizeOnOneFloorLine() {
    let people = [person(200), person(400), person(300)]
    let placed = SceneLayout.place(people)
    for (p, pl) in zip(people, placed) {
        #expect(abs(p.faceHeight! * pl.scale - SceneLayout.faceTarget) < 1e-9)
        #expect(pl.bottomY == SceneLayout.floorY)
        #expect(!pl.backRow)
    }
    #expect(placed.map(\.centerX).sorted() == placed.map(\.centerX)) // arrival order left to right
}

@Test func soloIsOneCutOutInTheMiddle() {
    let placed = SceneLayout.place([person(250)])
    #expect(placed.count == 1)
    #expect(placed[0].centerX == 0.5)
}

@Test func nearerPeopleAreInFrontAndMoreThanThreeMakeABackRow() {
    let ids = (0..<5).map { _ in UUID() }
    let people = [person(200, depth: 1.4, id: ids[0]), person(200, depth: 0.6, id: ids[1]), person(200, depth: 1.0, id: ids[2]),
                  person(200, depth: 2.0, id: ids[3]), person(200, depth: 0.8, id: ids[4])]
    let placed = Dictionary(uniqueKeysWithValues: SceneLayout.place(people).map { ($0.id, $0) })
    // Nearest three (0.6, 0.8, 1.0) in front, the rest behind, smaller and higher.
    #expect(!placed[ids[1]]!.backRow && !placed[ids[4]]!.backRow && !placed[ids[2]]!.backRow)
    #expect(placed[ids[0]]!.backRow && placed[ids[3]]!.backRow)
    #expect(placed[ids[0]]!.bottomY < SceneLayout.floorY)
    #expect(placed[ids[0]]!.scale < placed[ids[2]]!.scale)
    // Draw order: every front-row person over every back-row person; nearer over farther within a row.
    #expect(placed[ids[2]]!.z > placed[ids[0]]!.z)
    #expect(placed[ids[1]]!.z > placed[ids[2]]!.z)
}

@Test func draggingOverridesSlotAndDepth() {
    let a = UUID(), b = UUID()
    let placed = Dictionary(uniqueKeysWithValues: SceneLayout.place([
        person(200, depth: 0.5, id: a), person(200, depth: 1.5, pinX: 0.2, front: true, id: b),
    ]).map { ($0.id, $0) })
    #expect(placed[b]!.centerX == 0.2)
    #expect(placed[b]!.z > placed[a]!.z)
    #expect(SceneLayout.canMove(a, by: a, host: b))
    #expect(SceneLayout.canMove(a, by: b, host: b))
    #expect(!SceneLayout.canMove(b, by: a, host: b))
}

@Test func coloursMeetInTheMiddleWithinLimits() {
    let dim = UUID(), bright = UUID(), warm = UUID()
    let gains = ColourMatch.gains(faceAverages: [
        dim: .init(r: 0.30, g: 0.25, b: 0.22),
        bright: .init(r: 0.75, g: 0.65, b: 0.60),
        warm: .init(r: 0.70, g: 0.45, b: 0.30),
    ])
    #expect(gains[dim]!.g > 1)
    #expect(gains[bright]!.g < 1)
    #expect(gains[warm]!.r < gains[warm]!.b)
    for g in gains.values {
        for v in [g.r, g.g, g.b] { #expect(v <= ColourMatch.maxGain && v >= ColourMatch.minGain) }
    }
    let alone = ColourMatch.gains(faceAverages: [dim: .init(r: 0.3, g: 0.25, b: 0.22)])
    #expect(alone[dim] == .init(r: 1, g: 1, b: 1))
}

@Test func theHostPicksWhoIsUnderTheFingerAndVerticalDragsStep() {
    let a = UUID(), b = UUID(), c = UUID()
    let placed = SceneLayout.place([a, b, c].map { SceneLayout.Person(id: $0, cutout: (360, 640), faceHeight: nil) })
    #expect(SceneLayout.person(at: 0.1, in: placed) == a)
    #expect(SceneLayout.person(at: 0.5, in: placed) == b)
    #expect(SceneLayout.person(at: 0.9, in: placed) == c)
    #expect(SceneLayout.person(at: 0.5, in: []) == nil)
    #expect(SceneLayout.front(afterDrag: -0.2, was: nil) == true)
    #expect(SceneLayout.front(afterDrag: 0.2, was: true) == false)
    #expect(SceneLayout.front(afterDrag: 0.01, was: true) == true)
}

@Test func halfAHeartGoesToTheMiddleNeighbours() {
    let ids = (0..<4).map { _ in UUID() }
    let four = SceneLayout.place(ids.map { SceneLayout.Person(id: $0, cutout: (360, 640), faceHeight: nil) })
    let pair = SceneLayout.halfHeartPair(four)
    #expect(pair != nil)
    let front = four.filter { !$0.backRow }.sorted { $0.centerX < $1.centerX }.map(\.id)
    #expect(pair?.left == front[0] && pair?.right == front[1])
    let three = Array(ids.prefix(3))
    let placed3 = SceneLayout.place(three.map { SceneLayout.Person(id: $0, cutout: (360, 640), faceHeight: nil) })
    let p3 = SceneLayout.halfHeartPair(placed3)
    #expect(p3?.left == three[0] && p3?.right == three[1])
    #expect(SceneLayout.halfHeartPair(Array(placed3.prefix(1))) == nil)
}
