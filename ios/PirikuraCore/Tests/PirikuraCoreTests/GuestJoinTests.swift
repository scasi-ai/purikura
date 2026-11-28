import Foundation
import Testing
@testable import PirikuraCore

private let room = String(repeating: "a1", count: 16)
private let secret = "Zx9_-" + String(repeating: "k", count: 38)

@Test func inviteLinksParseOnlyTheJoinFragment() throws {
    let link = try #require(RoomInviteLink("https://pirikura.mediaglyphics.com:24404/join#\(room).\(secret)\n"))
    #expect(link.roomId == room && link.secret == secret)
    #expect(link.belongs(to: RoomClient.publicOrigin))
    #expect(!link.belongs(to: URL(string: "https://pirikura.mediaglyphics.com")!))
    #expect(RoomInviteLink("https://evil.example/join#\(room).\(secret)")?.belongs(to: RoomClient.publicOrigin) == false)
    #expect(RoomInviteLink("https://pirikura.mediaglyphics.com:24404/other#\(room).\(secret)") == nil)
    #expect(RoomInviteLink("https://pirikura.mediaglyphics.com:24404/join#\(room)") == nil)
    #expect(RoomInviteLink("https://pirikura.mediaglyphics.com:24404/join#XYZ.\(secret)") == nil)
    #expect(RoomInviteLink("https://pirikura.mediaglyphics.com:24404/join#\(room).short") == nil)
    #expect(RoomInviteLink("https://pirikura.mediaglyphics.com:24404/join#\(room).\(secret)<script>") == nil)
    #expect(RoomInviteLink("ftp://pirikura.mediaglyphics.com/join#\(room).\(secret)") == nil)
}

@Test func pendingGuestSnapshotsDecode() throws {
    let pending = try JSONDecoder().decode(GuestRoomStatus.self, from: Data(#"{"status":"pending","nativeGuests":true,"csrf":null}"#.utf8))
    #expect(pending.status == "pending" && pending.remote == nil)
}

/// End to end against a running service (Codex's backend). Set PIRIKURA_CONTRACT_ORIGIN, e.g. http://127.0.0.1:8341.
private let contractOrigin = ProcessInfo.processInfo.environment["PIRIKURA_CONTRACT_ORIGIN"].flatMap(URL.init(string:))

@Test(.enabled(if: contractOrigin != nil, "Set PIRIKURA_CONTRACT_ORIGIN to run against a live service"))
func nativeGuestJoinsWaitsAndSendsTheirOwnFrame() async throws {
    let client = RoomClient(origin: try #require(contractOrigin))
    #expect(await client.supportsNativeGuests())
    let host = try await client.create(name: "Contract host")
    let invite = try await client.invite(host)
    let link = try #require(RoomInviteLink(invite.url.absoluteString))
    let guest = try await client.joinAsGuest(link, name: "Native guest")
    #expect(guest.roomId == host.roomId && guest.token.hasPrefix("ng."))
    #expect(try await client.guestStatus(guest).status == "pending")

    let waiting = try await client.snapshot(host).members.first { $0.id == guest.memberId }
    try await client.change(try #require(waiting), status: "approved", in: host)
    #expect(try await client.guestStatus(guest).status == "approved")
    let admitted = try await client.snapshot(guest)
    #expect(admitted.memberId == guest.memberId)

    try await client.scheduleRemote(host)
    let round = try #require(try await client.guestStatus(guest).remote)
    try await client.setRemoteParticipation(true, round: round, access: guest)
    let jpeg = try #require(Data(base64Encoded: fixtureJPEG))
    try await client.sendRemoteFrame(jpeg, digest: fixtureDigest, slot: 1, captured: nil, round: round, access: guest)
    try await client.sendRemoteFrame(jpeg, digest: fixtureDigest, slot: 1, captured: nil, round: round, access: guest) // exact retry

    try await client.leave(guest)
    await #expect(throws: RoomFailure.self) { _ = try await client.snapshot(guest) }
    try await client.close(host)
}

private let fixtureDigest = "01e733cda05e9d63265ae3552b45f7446edff41b8e2b3d6c99d5bdef783073a3"
private let fixtureJPEG = "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCAAYACADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDGooorc/SgooooAKKKKACiiigD/9k="
