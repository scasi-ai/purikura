import Foundation
import Testing
@testable import PirikuraCore

private let aoi = Participant(displayName: "Aoi", handle: "@aoi.pika")
private let mei = Participant(displayName: "Mei", handle: "@mei_mei")

private func shootAll(_ session: inout BoothSession) throws {
    while case .shooting(let i) = session.phase {
        try session.captured(at: i)
        try session.next()
    }
}

@Test func soloStartsAtOnceAndWalksThePhases() throws {
    var s = BoothSession(mode: .solo, host: aoi, settings: BoothSettings(rakugakiSeconds: nil))
    try s.start(by: aoi.id)
    #expect(s.phase == .shooting(shot: 0))
    try shootAll(&s)
    #expect(s.phase == .rakugaki)
    #expect(s.shots.map(\.index) == [0, 1, 2, 3, 4, 5])
    try s.beginRakugaki(at: Date(timeIntervalSince1970: 0))
    #expect(s.secondsLeft(at: Date(timeIntervalSince1970: 999)) == nil)
    #expect(!s.isLocked(at: Date(timeIntervalSince1970: 999)))
    try s.finishRakugaki(at: Date(timeIntervalSince1970: 999), by: aoi.id)
    #expect(s.phase == .choosing)
    #expect(s.sheetShots(for: aoi.id) == [0, 1, 2, 3, 4, 5])
    try s.reveal()
    #expect(s.phase == .reveal)
}

@Test func aLiveBoothNeedsAFriendAndCapsAtSix() throws {
    var s = BoothSession(mode: .live, host: aoi)
    #expect(throws: BoothSession.Failure.needsAFriend) { try s.start(by: aoi.id) }
    for k in 1...5 { try s.join(Participant(displayName: "F\(k)")) }
    #expect(throws: BoothSession.Failure.boothFull) { try s.join(Participant(displayName: "Seventh")) }
    #expect(throws: BoothSession.Failure.notHost) { try s.start(by: s.participants[1].id) }
    try s.start(by: aoi.id)
    #expect(s.phase == .shooting(shot: 0))
}

@Test func duplicateNamesGetALetter() throws {
    var s = BoothSession(mode: .live, host: aoi)
    try s.join(mei)
    try s.join(Participant(displayName: "Mei"))
    try s.join(Participant(displayName: "Mei"))
    #expect(s.participants.map(\.displayName) == ["Aoi", "Mei", "Mei A.", "Mei B."])
}

@Test func onlyTheHostRedoesInAGroupButSoloRedoesAnything() throws {
    var group = BoothSession(mode: .live, host: aoi)
    try group.join(mei)
    try group.start(by: aoi.id)
    try group.captured(at: 0)
    try group.next()
    try group.captured(at: 1)
    #expect(throws: BoothSession.Failure.redoNotAllowed) { try group.redo(0, by: mei.id) }
    try group.redo(0, by: aoi.id)
    #expect(group.phase == .shooting(shot: 0))
    try group.captured(at: 0)
    #expect(group.shots.first { $0.index == 0 }?.takes == 2)
    // After redoing shot 1 of 6, the booth carries on from the first shot not yet taken.
    try group.next()
    #expect(group.phase == .shooting(shot: 2))

    var solo = BoothSession(mode: .solo, host: aoi)
    try solo.start(by: aoi.id)
    try solo.captured(at: 0)
    try solo.redo(0, by: aoi.id)
    #expect(solo.phase == .shooting(shot: 0))
    #expect(throws: BoothSession.Failure.noSuchShot) { try solo.redo(4, by: aoi.id) }
}

@Test func rakugakiTimerExtendsOnceAndLocksWithAWarning() throws {
    var s = BoothSession(mode: .live, host: aoi, settings: BoothSettings(rakugakiSeconds: 90))
    try s.join(mei)
    try s.start(by: aoi.id)
    try shootAll(&s)
    let t0 = Date(timeIntervalSince1970: 1000)
    try s.beginRakugaki(at: t0)
    #expect(s.secondsLeft(at: t0.addingTimeInterval(60)) == 30)
    #expect(throws: BoothSession.Failure.notHost) { try s.extend(by: mei.id) }
    try s.extend(by: aoi.id)
    #expect(throws: BoothSession.Failure.alreadyExtended) { try s.extend(by: aoi.id) }
    #expect(s.secondsLeft(at: t0.addingTimeInterval(60)) == 60)
    #expect(s.isWarning(at: t0.addingTimeInterval(118)))
    #expect(!s.isLocked(at: t0.addingTimeInterval(118)))
    #expect(s.isLocked(at: t0.addingTimeInterval(120)))
    #expect(s.secondsLeft(at: t0.addingTimeInterval(500)) == 0)
    #expect(throws: BoothSession.Failure.notHost) { try s.finishRakugaki(at: t0.addingTimeInterval(10), by: mei.id) }
    try s.finishRakugaki(at: t0.addingTimeInterval(130), by: mei.id)
    #expect(s.phase == .choosing)
}

@Test func groupsAlwaysHaveATimer() throws {
    let s = BoothSession(mode: .live, host: aoi, settings: BoothSettings(rakugakiSeconds: nil))
    #expect(s.settings.rakugakiSeconds == 120)
}

@Test func withEightShotsEveryoneDecoratesAllAndPicksSix() throws {
    var s = BoothSession(mode: .live, host: aoi, settings: BoothSettings(shotCount: 8))
    try s.join(mei)
    try s.start(by: aoi.id)
    try shootAll(&s)
    #expect(s.shots.count == 8)
    try s.finishRakugaki(at: .now.addingTimeInterval(10_000), by: aoi.id)
    #expect(throws: BoothSession.Failure.pickSix(count: 5)) { try s.pick([0, 1, 2, 3, 4], for: mei.id) }
    #expect(throws: BoothSession.Failure.pickSix(count: 5)) { try s.pick([0, 1, 2, 3, 4, 4], for: mei.id) }
    try s.pick([7, 6, 5, 3, 1, 0], for: mei.id)
    #expect(s.sheetShots(for: mei.id) == [0, 1, 3, 5, 6, 7])
    #expect(s.sheetShots(for: aoi.id) == [0, 1, 2, 3, 4, 5])
}

@Test func soloBecomesALiveBoothKeepingItsShots() throws {
    var s = BoothSession(mode: .solo, host: aoi, settings: BoothSettings(rakugakiSeconds: nil))
    try s.start(by: aoi.id)
    try s.captured(at: 0)
    try s.next()
    try s.captured(at: 1)
    try s.next()
    try s.convertToLive(by: aoi.id)
    #expect(s.mode == .live)
    #expect(s.soloShotCount == 2)
    #expect(s.settings.rakugakiSeconds == 120)
    try s.join(mei)
    try s.captured(at: 2)
    #expect(s.shots[2].pictured == [aoi.id, mei.id])
    #expect(s.shots[0].pictured == [aoi.id])
}

@Test func leavingRemovesSomeoneFromLaterShots() throws {
    var s = BoothSession(mode: .live, host: aoi)
    try s.join(mei)
    try s.start(by: aoi.id)
    try s.captured(at: 0)
    try s.next()
    s.leave(mei.id)
    s.leave(aoi.id) // the host can't leave this way
    try s.captured(at: 1)
    #expect(s.shots[0].pictured == [aoi.id, mei.id])
    #expect(s.shots[1].pictured == [aoi.id])
    #expect(s.participants == [aoi])
}

@Test func aPostcardIsOneShot() throws {
    var s = BoothSession(mode: .solo, output: .postcard, host: aoi, settings: BoothSettings(shotCount: 8, rakugakiSeconds: nil))
    #expect(s.settings.shotCount == 1)
    try s.start(by: aoi.id)
    try shootAll(&s)
    #expect(s.shots.count == 1)
    #expect(s.phase == .rakugaki)
}

@Test func settingsKeepToTheAllowedValues() {
    var settings = BoothSettings(countdown: 7, shotCount: 12)
    #expect(settings.countdown == 3)
    #expect(settings.shotCount == 8)
    settings.countdown = 10
    settings.countdown = 4
    #expect(settings.countdown == 10)
}

@Test func aGuestAdoptsTheHostsShots() {
    var s = BoothSession(mode: .live, host: mei)
    s.adoptShots([2, 0, 1, 3, 4, 5], roster: [aoi, mei])
    #expect(s.phase == .rakugaki)
    #expect(s.shots.map(\.index) == [0, 1, 2, 3, 4, 5])
    #expect(s.participants == [aoi, mei])
}
