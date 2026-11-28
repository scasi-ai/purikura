import Foundation
import Testing
@testable import PirikuraCore

@Test(arguments: [("@AOI", "aoi"), ("aoi.kira", "aoi.kira"), (" Aoi_2026 ", "aoi_2026"), ("ａｏｉ", "aoi")])
func uniqueNamesNormalizeTheSameWayAsTheService(raw: String, expected: String) {
    #expect(Handle.normalize(raw) == expected)
}

@Test(arguments: ["ab", String(repeating: "a", count: 21), "aoi..kira", "aoi__kira", "_aoi", "aoi.", "aoi kira", "あおい", "ao!i", ""])
func uniqueNamesRejectWhatTheServiceRejects(raw: String) {
    #expect(Handle.normalize(raw) == nil)
}

@Test
func photoAvatarsNeverCarryImageData() throws {
    let photo = ProfileAvatar(kind: .photo, value: "data:image/jpeg;base64,AAAA")
    #expect(photo.value.isEmpty)
    let encoded = try JSONEncoder().encode(photo)
    #expect(String(decoding: encoded, as: UTF8.self).contains("data:") == false)
    #expect(ProfileAvatar(kind: .sticker, value: String(repeating: "s", count: 100)).value.count == 64)
}

@Test
func profileDecodesTheServiceShape() throws {
    let json = Data("""
    {"handle":"aoi.kira","displayName":"あおい","findable":true,
     "avatar":{"kind":"sticker","value":"star"},"hasRecoveryCode":false}
    """.utf8)
    let profile = try JSONDecoder().decode(Profile.self, from: json)
    #expect(profile == Profile(handle: "aoi.kira", displayName: "あおい", avatar: ProfileAvatar(kind: .sticker, value: "star")))
}

@Test
func requestsCarryTheDeviceTokenAndNoCookies() throws {
    let client = ProfileClient(origin: URL(string: "https://pirikura.example.test")!)
    let credential = DeviceCredential(deviceId: "device", token: "secret-token")
    let check = client.makeRequest("GET", ["handles", "aoi.kira"], credential: credential, body: nil)
    #expect(check.url?.absoluteString == "https://pirikura.example.test/api/v1/handles/aoi.kira")
    #expect(check.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token")
    #expect(check.httpShouldHandleCookies == false)
    #expect(check.value(forHTTPHeaderField: "Content-Type") == nil)
    let register = client.makeRequest("POST", ["devices"], credential: nil, body: Data("{}".utf8))
    #expect(register.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(register.value(forHTTPHeaderField: "Content-Type") == "application/json")
}

@Test
func invalidNamesAreAnsweredWithoutCallingTheService() async throws {
    // An unreachable origin proves no request is made for a locally invalid name.
    let client = ProfileClient(origin: URL(string: "https://unreachable.invalid")!)
    let result = try await client.check("a!", credential: DeviceCredential(deviceId: "d", token: "t"))
    #expect(result == HandleCheck(handle: "a!", available: false, reason: "invalid"))
    await #expect(throws: ProfileFailure(status: 404, code: "recovery_failed")) {
        _ = try await client.recover(handle: "x", code: "AAAA-BBBB-CCCC-DDDD", installId: UUID())
    }
}

@Test
func circlesUseTheServiceRoutesAndDecodeItsCircleShape() throws {
    let client = CirclesClient(origin: URL(string: "https://pirikura.example.test")!)
    let request = client.makeRequest("GET", ["circles", "c1", "posts", "p1", "media"], credential: DeviceCredential(deviceId: "d", token: "t"))
    #expect(request.url?.absoluteString == "https://pirikura.example.test/api/v1/circles/c1/posts/p1/media")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
    #expect(CirclePostOptions(days: 3, everyoneApproved: true).days == 30)
    let owned = try JSONDecoder().decode(PrivateCircle.self, from: Data(#"{"id":"c1","name":"カラオケ","memberId":"m1","role":"owner"}"#.utf8))
    #expect(owned.owner && owned.memberId == "m1" && owned.members == nil)
    let joined = try JSONDecoder().decode(PrivateCircle.self, from: Data(#"{"id":"c2","name":"x","memberId":"m2","role":"member"}"#.utf8))
    #expect(!joined.owner)
}
