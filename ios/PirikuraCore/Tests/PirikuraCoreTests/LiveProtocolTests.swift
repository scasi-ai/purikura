import Foundation
import Testing
@testable import PirikuraCore

private func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }

@Test func outgoingMessagesMatchTheProtocol() throws {
    #expect(object(try SignalOut.create.json())["type"] as? String == "create")
    let join = object(try SignalOut.join(code: "abc-234").json())
    #expect(join["type"] as? String == "join" && join["code"] as? String == "ABC234")
    let offer = object(try SignalOut.signal(to: "p2", data: .offer(sdp: "v=0")).json())
    #expect((offer["data"] as? [String: Any])?["kind"] as? String == "offer")
    let cand = object(try SignalOut.signal(to: "p2", data: .candidate(candidate: "candidate:1", sdpMid: "0", sdpMLineIndex: nil, usernameFragment: nil)).json())
    let inner = ((cand["data"] as? [String: Any])?["candidate"] as? [String: Any])
    #expect(inner?["candidate"] as? String == "candidate:1")
    #expect(inner?["sdpMLineIndex"] is NSNull)
    #expect(object(try SignalOut.newCode.json())["type"] as? String == "new-code")
    #expect(object(try SignalOut.lock(true).json())["locked"] as? Bool == true)
    #expect(object(try SignalOut.remove(participantId: "g1").json())["participantId"] as? String == "g1")
}

@Test func incomingMessagesParse() {
    let turn = #""turn":{"username":"1:abc","credential":"x","ttl":600,"expires":1,"uris":["turn:h:3920?transport=udp"]}"#
    let created = SignalIn.parse(Data(#"{"type":"created","sessionId":"s","participantId":"h","token":"t","code":"ABC234","joinUrl":"https://x/s#ABC234","codeExpires":1,"maxParticipants":6,"endsAt":2,\#(turn)}"#.utf8))
    guard case .created(let p, _, let code, _, let max, let t) = created else { Issue.record("created"); return }
    #expect(p == "h" && code == "ABC234" && max == 6 && t.uris.count == 1)
    #expect(SignalIn.parse(Data(#"{"type":"peer-joined","participantId":"g","resumed":true}"#.utf8)) == .peerJoined(participantId: "g", resumed: true))
    #expect(SignalIn.parse(Data(#"{"type":"signal","from":"g","data":{"kind":"answer","sdp":"v=0"}}"#.utf8)) == .signal(from: "g", data: .answer(sdp: "v=0")))
    #expect(SignalIn.parse(Data(#"{"type":"session-ended","reason":"expired"}"#.utf8)) == .sessionEnded(reason: "expired"))
    #expect(SignalIn.parse(Data(#"{"type":"error","code":"rate_limited","retryAfter":30}"#.utf8)) == .error(code: "rate_limited", retryAfter: 30))
    #expect(SignalIn.parse(Data(#"{"type":"mystery"}"#.utf8)) == nil)
}

@Test func joinCodesAcceptSpacesHyphensAndLinks() {
    #expect(JoinCode.normalise("abc 234") == "ABC234")
    #expect(JoinCode.normalise("ABC-234") == "ABC234")
    #expect(JoinCode.normalise("ABO234") == nil) // O isn't in the alphabet
    #expect(JoinCode.normalise("AB234") == nil)
    #expect(JoinCode.display("ABC234") == "ABC 234")
    #expect(JoinCode.fromLink(URL(string: "https://pirikura.mediaglyphics.com:24404/s#ABC-234")!) == "ABC234")
    #expect(JoinCode.fromLink(URL(string: "https://pirikura.mediaglyphics.com:24404/other#ABC234")!) == nil)
}

@Test func boothMessagesRoundTripAndStillsReassemble() throws {
    let me = Participant(displayName: "Aoi")
    let messages: [BoothWire] = [
        .ping(sent: 1), .pong(sent: 1, hostReceived: 2, hostSent: 3), .roster([me]), .settings(BoothSettings(shotCount: 7)),
        .phase("rakugaki", shot: nil), .shutter(ShutterPlan(shot: 1, fireAt: 10, countdown: 3)),
        .rakugaki([.add(shot: 0, item: .init(id: UUID(), author: me.id, content: .sticker("💖"), center: .center, scale: 1, rotation: 0, z: 1, faceAnchor: nil))]),
        .place(id: me.id, x: 0.3, front: true), .mute(me.id, true), .sameRoom(me.id, true),
    ]
    for m in messages { #expect(BoothWire.decode(try m.encoded()) == m) }

    let still = Data((0..<40_000).map { UInt8($0 % 251) })
    let parts = BoothWire.chunks(still, shot: 2) { .stillChunk(shot: $0, index: $1, count: $2, data: $3) }
    #expect(parts.count == 4)
    var assembler = ChunkAssembler()
    var result: Data?
    for part in parts.reversed() {
        guard case .stillChunk(let shot, let i, let n, let d) = part else { continue }
        #expect(try part.encoded().count < 17_000)
        result = assembler.add(key: "g1-\(shot)", index: i, count: n, data: d) ?? result
    }
    #expect(result == still)
}

@Test func presenceRoundTripsWithAndWithoutAFinger() throws {
    let id = UUID()
    let messages: [BoothWire] = [.presence(id: id, shot: 3, x: 0.25, y: 0.75), .presence(id: id, shot: 0, x: nil, y: nil)]
    for m in messages { #expect(BoothWire.decode(try m.encoded()) == m) }
}

@Test func presenceTracksWhoIsOnWhichShotAndForgetsTheQuiet() {
    let hana = UUID(), mei = UUID()
    var presence = RakugakiPresence()
    presence.update(hana, shot: 3, point: Point(x: 0.2, y: 0.3), at: 0)
    presence.update(mei, shot: 1, point: nil, at: 1)
    #expect(presence.latest?.person == mei && presence.latest?.shot == 1)
    #expect(presence.people(on: 3) == [hana])
    // A heartbeat in the same place doesn't make someone the latest.
    presence.update(mei, shot: 1, point: nil, at: 2)
    presence.update(hana, shot: 3, point: nil, at: 3)
    #expect(presence.latest?.person == mei)
    // Lifting the finger leaves the marker where it was; moving to another shot clears it.
    #expect(presence.cursors[hana]?.point == Point(x: 0.2, y: 0.3) && presence.cursors[hana]?.touching == false)
    presence.update(hana, shot: 4, point: nil, at: 4)
    #expect(presence.latest?.person == hana && presence.latest?.shot == 4)
    #expect(presence.cursors[hana]?.point == nil)
    let gone = presence.prune(at: 2 + RakugakiPresence.cursorTimeout)
    #expect(gone == [mei])
    #expect(presence.cursors[mei] == nil && presence.recent == [hana])
}

@Test func coloursAreTheRosterOrderOnEveryPhone() {
    let host = UUID(), guest = UUID(), stranger = UUID()
    #expect(RakugakiPresence.colourIndex(of: host, in: [host, guest]) == 0)
    #expect(RakugakiPresence.colourIndex(of: guest, in: [host, guest]) == 1)
    #expect(RakugakiPresence.colourIndex(of: stranger, in: []) == RakugakiPresence.colourIndex(of: stranger, in: [host]))
}

@Test func presenceIsThrottledToAboutTenASecond() {
    var throttle = SendThrottle(interval: 0.1)
    let r103 = throttle.ready(at: 0)
    #expect(r103)
    let r104 = throttle.ready(at: 0.05)
    #expect(!r104)
    let r105 = throttle.ready(at: 0.1)
    #expect(r105)
    let sent = (0..<100).filter { throttle.ready(at: 1 + Double($0) * 0.01) }.count
    #expect((9...10).contains(sent))
}

@Test func liveStrokesRoundTripAndAreReplacedByTheFinishedStroke() throws {
    let id = UUID(), hana = UUID()
    let first: BoothWire = .liveStroke(id: id, author: hana, shot: 2, pen: .glitter, colour: 0xFF4F9A, width: 8, from: 0,
                                       points: [Point(x: 0.1, y: 0.2), Point(x: 0.3, y: 0.4)])
    #expect(BoothWire.decode(try first.encoded()) == first)

    var presence = RakugakiPresence()
    presence.stroke(id, author: hana, shot: 2, pen: .glitter, colour: 0xFF4F9A, width: 8, from: 0,
                    points: [Point(x: 0.1, y: 0.2), Point(x: 0.3, y: 0.4)], at: 0)
    presence.stroke(id, author: hana, shot: 2, pen: .glitter, colour: 0xFF4F9A, width: 8, from: 2,
                    points: [Point(x: 0.5, y: 0.6)], at: 0.1)
    // A repeat of the second batch replaces rather than doubles it.
    presence.stroke(id, author: hana, shot: 2, pen: .glitter, colour: 0xFF4F9A, width: 8, from: 2,
                    points: [Point(x: 0.5, y: 0.6)], at: 0.2)
    #expect(presence.strokes(on: 2).first?.points.count == 3)
    #expect(presence.strokes(on: 1).isEmpty)

    var doc = RakugakiDocument()
    doc.add(.stroke(pen: .glitter, colour: 0xFF4F9A, width: 8, points: [Point(x: 0.1, y: 0.2), Point(x: 0.5, y: 0.6)]), to: 2, by: hana, id: id)
    presence.finished(doc.lastOps)
    #expect(presence.strokes(on: 2).isEmpty)
}

@Test func holdsRoundTripAndCrossingGrabsSettleTheSameEverywhere() throws {
    let mei = UUID(), you = UUID(), heart = UUID()
    let messages: [BoothWire] = [.hold(id: mei, item: heart, holding: true), .hold(id: mei, item: heart, holding: false)]
    for m in messages { #expect(BoothWire.decode(try m.encoded()) == m) }

    // Mei holds the heart: you can't grab it until she lets go.
    var doc = RakugakiDocument()
    let r140 = doc.remoteHold(heart, by: mei, holding: true)
    #expect(r140)
    let r141 = doc.grab(heart, by: you)
    #expect(!r141)
    doc.remoteHold(heart, by: mei, holding: false)
    let r143 = doc.grab(heart, by: you)
    #expect(r143)

    // Both grab at once: each phone hears the other's grab, and both end with the same holder.
    let (low, high) = mei.uuidString < you.uuidString ? (mei, you) : (you, mei)
    var lowPhone = RakugakiDocument(), highPhone = RakugakiDocument()
    lowPhone.grab(heart, by: low)
    highPhone.grab(heart, by: high)
    lowPhone.remoteHold(heart, by: high, holding: true)
    highPhone.remoteHold(heart, by: low, holding: true)
    #expect(lowPhone.held[heart] == low && highPhone.held[heart] == low)

    // Someone who goes quiet lets go of everything.
    lowPhone.releaseAll(by: low)
    #expect(lowPhone.held[heart] == nil)
}

@Test func framingGuidanceNamesTheFurthestOff() {
    #expect(FramingHint.from(.init(coverage: 0.3, balance: 0)) == nil)
    #expect(FramingHint.from(.init(coverage: 0.005, balance: 0)) == nil)
    #expect(FramingHint.from(.init(coverage: 0.05, balance: 0)) == .closer)
    #expect(FramingHint.from(.init(coverage: 0.7, balance: 0)) == .back)
    #expect(FramingHint.from(.init(coverage: 0.3, balance: 0.6)) == .stepLeft)
    #expect(FramingHint.from(.init(coverage: 0.3, balance: -0.6)) == .stepRight)
    let mei = UUID(), ren = UUID(), aoi = UUID()
    let picked = FramingHint.pick([(aoi, .init(coverage: 0.3, balance: 0)), (mei, .init(coverage: 0.3, balance: 0.5)),
                                   (ren, .init(coverage: 0.3, balance: -0.8))])
    #expect(picked?.id == ren && picked?.hint == .stepRight)
    #expect(FramingHint.pick([(aoi, .init(coverage: 0.3, balance: 0))]) == nil)
    let wire = BoothWire.guidance(mei, .stepLeft)
    #expect(BoothWire.decode(try! wire.encoded()) == wire)
    #expect(BoothWire.decode(try! BoothWire.guidance(nil, nil).encoded()) == .guidance(nil, nil))
}

@Test func joinErrorsMapToTheBoardsMessages() {
    #expect(JoinProblem.from(errorCode: "session_full", typed: true) == .full)
    #expect(JoinProblem.from(errorCode: "invalid_code", typed: true) == .wrongCode)
    #expect(JoinProblem.from(errorCode: "invalid_code", typed: false) == .expired)
    #expect(JoinProblem.from(errorCode: "session_locked", typed: true) == .shooting)
    #expect(JoinProblem.from(errorCode: "resume_unavailable", typed: false) == .ended)
    #expect(JoinProblem.from(errorCode: "rate_limited", typed: true) == .tooManyTries)
    #expect(JoinProblem.from(errorCode: "hello_timeout", typed: true) == .other)
    #expect(JoinProblem.from(endReason: "host_left") == .ended)
}

@Test func latePhotoAndSlowNoticesRoundTrip() {
    let hana = UUID()
    for wire in [BoothWire.stillWait(shot: 2, late: [hana], seconds: 2), .stillWait(shot: 2, late: [], seconds: 0),
                 .slow(hana, true), .slow(hana, false)] {
        #expect(BoothWire.decode(try! wire.encoded()) == wire)
    }
}

@Test func groupRakugakiTimerRoundTrips() {
    for wire in [BoothWire.rakugakiStart(at: 1234.5), .extend] {
        #expect(BoothWire.decode(try! wire.encoded()) == wire)
    }
}

@Test func groupSessionKeepsTheHostsRakugakiTime() throws {
    let host = Participant(displayName: "Aoi"), guest = Participant(displayName: "Hana")
    var session = BoothSession(mode: .live, host: host, settings: BoothSettings(rakugakiSeconds: 90))
    session.adoptShots([0, 1], roster: [host, guest])
    let start = Date(timeIntervalSince1970: 1000)
    try session.beginRakugaki(at: start)
    #expect(session.secondsLeft(at: start) == 90)
    #expect(throws: BoothSession.Failure.notHost) { try session.extend(by: guest.id) }
    try session.extend(by: session.host.id)
    #expect(session.secondsLeft(at: start.addingTimeInterval(100)) == 20)
}

@Test func boothOutputRoundTripsAndPostcardTakesOneShot() {
    #expect(BoothWire.decode(try! BoothWire.output("postcard").encoded()) == .output("postcard"))
    let session = BoothSession(mode: .live, output: .postcard, host: Participant(displayName: "Aoi"), settings: BoothSettings(shotCount: 6))
    #expect(session.settings.shotCount == 1)
}

@Test func sheetChoiceRoundTrips() {
    let wire = BoothWire.sheetChoice(id: UUID(), template: SheetTemplate.allCases[0].rawValue)
    #expect(BoothWire.decode(try! wire.encoded()) == wire)
}

@Test func warmRoundTrips() {
    for wire in [BoothWire.warm(true), .warm(false)] { #expect(BoothWire.decode(try! wire.encoded()) == wire) }
}

@Test func imagesTravelInChunksAndComeBackWhole() throws {
    let image = Data((0..<30_000).map { UInt8($0 % 251) })
    let parts = BoothWire.imageChunks(image, ref: "abc")
    #expect(parts.count == 3)
    var assembler = ChunkAssembler()
    var whole: Data?
    for part in parts {
        let decoded = try #require(BoothWire.decode(try part.encoded()))
        #expect(decoded == part)
        #expect(try part.encoded().count < 17_000)
        guard case .imageChunk(let ref, let index, let count, let data) = decoded else { Issue.record("chunk"); continue }
        whole = assembler.add(key: ref, index: index, count: count, data: data) ?? whole
    }
    #expect(whole == image)
}

@Test func styleImagesTravelUnderTheirShotAndStyle() {
    let ref = BoothWire.styleImageRef(shot: 3, style: "playgroundAnimation")
    #expect(BoothWire.styleImage(from: ref)?.shot == 3)
    #expect(BoothWire.styleImage(from: ref)?.style == "playgroundAnimation")
    // Ordinary image refs (UUIDs) are not style pictures.
    #expect(BoothWire.styleImage(from: UUID().uuidString) == nil)
    #expect(BoothWire.styleImage(from: "style:x:anime") == nil)
}

@Test func aLateGuestCatchesUpFromTheHostsSnapshot() throws {
    let host = UUID(), guest = UUID()
    #expect(BoothWire.decode(try BoothWire.catchUp(guest).encoded()) == .catchUp(guest))

    var hostDoc = RakugakiDocument()
    let heart = hostDoc.add(.sticker("💖"), to: 0, by: host)
    hostDoc.transform(heart.id, on: 0, center: Point(x: 0.2, y: 0.3), scale: 2, rotation: 10, by: host)
    // Enough long strokes that the snapshot needs several parts.
    let long = (0..<500).map { Point(x: Double($0) / 500, y: 0.5) }
    for shot in 0..<4 { hostDoc.add(.stroke(pen: .neon, colour: 0x2EF2FF, width: 8, points: long), to: shot, by: host) }
    hostDoc.setBackground("winter", on: 1, by: host)
    hostDoc.setStyle("anime", on: 2, by: host)
    let gone = hostDoc.add(.sticker("🦄"), to: 3, by: host)
    hostDoc.delete(gone.id, on: 3, by: host)

    let parts = BoothWire.snapshot(hostDoc.snapshot())
    #expect(parts.count > 1)
    // A guest coming back still has the unicorn the host deleted while they were away: the snapshot replaces it.
    var guestDoc = RakugakiDocument()
    guestDoc.applyRemote([.add(shot: 3, item: gone)])
    var received: [Int: [RakugakiDocument.Op]] = [:]
    var total = 0
    for part in parts {
        let decoded = try #require(BoothWire.decode(try part.encoded()))
        guard case .rakugakiSnapshot(let index, let count, let ops) = decoded else { Issue.record("part"); continue }
        received[index] = ops
        total = count
    }
    guestDoc.adopt((0..<total).flatMap { received[$0] ?? [] })
    #expect(guestDoc.shots == hostDoc.shots)
    #expect(guestDoc.backgrounds == hostDoc.backgrounds && guestDoc.styles == hostDoc.styles)
    #expect(guestDoc.items(on: 0).first { $0.id == heart.id }?.scale == 2)
}

@Test func anEmptySnapshotStillClearsTheGuest() {
    let parts = BoothWire.snapshot([])
    #expect(parts == [.rakugakiSnapshot(part: 0, count: 1, ops: [])])
}

@Test func aLateGuestsTimerAndHoldsMatchTheHost() throws {
    let host = Participant(displayName: "Aoi"), guest = Participant(displayName: "Mei"), hana = UUID()
    let heart = UUID(), star = UUID(), mine = UUID()
    let state: BoothWire = .rakugakiState(elapsed: 50, extended: true, holds: [heart: hana])
    #expect(BoothWire.decode(try state.encoded()) == state)

    // The guest's own session, as it starts on arrival: full time on the clock.
    var session = BoothSession(mode: .live, host: host, settings: BoothSettings(rakugakiSeconds: 120))
    session.adoptShots([0, 1], roster: [host, guest])
    let now = Date.now
    session.adoptRakugakiClock(startedAt: now.addingTimeInterval(-50), extended: true)
    // Starting the view afterwards doesn't restart the host's clock.
    #expect(throws: BoothSession.Failure.self) { try session.beginRakugaki(at: now) }
    #expect(abs((session.secondsLeft(at: now) ?? 0) - 100) < 0.01)
    #expect(session.extended)

    // Holds: the host's replace friends' (Hana let go of the star while the guest was away), the guest's own stay.
    var doc = RakugakiDocument()
    doc.remoteHold(star, by: hana, holding: true)
    doc.grab(mine, by: guest.id)
    doc.adoptHolds([heart: hana], keeping: guest.id)
    #expect(doc.held == [heart: hana, mine: guest.id])
}
