import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PirikuraCore

@Test func socialRequestsCarryTheTokenAndTheRightShapes() {
    let client = SocialClient(credential: DeviceCredential(deviceId: "d", token: "tok"), origin: URL(string: "https://example.test:24404")!)
    let post = client.makeRequest("POST", ["circles", "c1", "posts"], body: Data([1, 2]), contentType: "application/octet-stream",
                                  headers: ["X-Pirikura-Sheet": "group", "X-Pirikura-Approval": "a1"])
    #expect(post.url?.absoluteString == "https://example.test:24404/api/v1/circles/c1/posts")
    #expect(post.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
    #expect(post.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
    #expect(post.value(forHTTPHeaderField: "X-Pirikura-Sheet") == "group")
    let list = client.makeRequest("GET", ["turns", "t1", "pieces"], body: nil, query: ["after": "4"])
    #expect(list.url?.absoluteString == "https://example.test:24404/api/v1/turns/t1/pieces?after=4")
    #expect(list.value(forHTTPHeaderField: "Content-Type") == nil)
}

@Test func socialModelsDecodeTheContract() throws {
    let card = #"{"personId":"p1","handle":"aoi.kira","displayName":"あおい","avatar":{"kind":"sticker","value":"star"}}"#
    let ring = try JSONDecoder().decode(Ring.self, from: Data(#"{"id":"r","circle":"c","from":\#(card),"sessionCode":"K7M2QP","link":"https://x/s#K7M2QP","created":1,"expires":2}"#.utf8))
    #expect(ring.from.handle == "aoi.kira" && ring.sessionCode == "K7M2QP")
    let post = try JSONDecoder().decode(FeedPost.self, from: Data(#"{"id":"p","circle":"c","author":\#(card),"mine":true,"sheet":"group","contentHash":"ab","pictured":[],"size":5,"sha256":"x","reactions":{"♥":2},"myReaction":"♥","comments":3,"allowComments":true,"created":1,"expires":2}"#.utf8))
    #expect(post.reactions["♥"] == 2 && post.contentHash == "ab")
    let turn = try JSONDecoder().decode(TurnSession.self, from: Data(#"{"id":"t","style":"relay","circle":null,"host":"p1","mine":true,"phase":"shooting","holder":"p1","participants":[{"personId":"p1","handle":"aoi.kira","displayName":"あおい","avatar":{"kind":"letter","value":"A"},"position":0,"ready":false,"collected":false}],"pieces":0,"bytes":0,"seq":0,"created":1,"expires":2,"code":"ABCD-EFGH","link":"https://x/t#ABCD-EFGH"}"#.utf8))
    #expect(turn.style == "relay" && turn.participants.count == 1 && turn.code == "ABCD-EFGH")
}

@Test func cardCarriesTheEncryptedAvatarHash() throws {
    let withPhoto = try JSONDecoder().decode(Card.self, from: Data(#"{"personId":"p1","handle":"aoi","displayName":"あおい","avatar":{"kind":"photo","value":""},"avatarBlob":{"sha256":"abc","updated":5}}"#.utf8))
    #expect(withPhoto.avatarBlob?.sha256 == "abc")
    let without = try JSONDecoder().decode(Card.self, from: Data(#"{"personId":"p1","handle":"aoi","displayName":"あおい","avatar":{"kind":"letter","value":"A"},"avatarBlob":null}"#.utf8))
    #expect(without.avatarBlob == nil)
}

@Test func circleDecodesTheServersRoleAndMemberCount() throws {
    let served = try JSONDecoder().decode(CircleInfo.self, from: Data(#"{"id":"c1","name":"🌸 Besties","memberId":"m1","role":"owner","memberCount":5}"#.utf8))
    #expect(served.owner && served.members == 5 && served.name == "🌸 Besties")
    let member = try JSONDecoder().decode(CircleInfo.self, from: Data(#"{"id":"c2","name":"Band","memberId":"m2","role":"member","memberCount":4}"#.utf8))
    #expect(!member.owner && member.members == 4)
    let older = try JSONDecoder().decode(CircleInfo.self, from: Data(#"{"id":"c3","name":"Old","members":3,"owner":true}"#.utf8))
    #expect(older.owner && older.members == 3)
    let again = try JSONDecoder().decode(CircleInfo.self, from: JSONEncoder().encode(served))
    #expect(again == served)
}

@Test func turnCarriesItsCircleAndStart() throws {
    let turn = try JSONDecoder().decode(TurnSession.self, from: Data(#"{"id":"t","style":"pass","circle":"c1","host":"p1","mine":false,"phase":"shooting","holder":null,"participants":[],"pieces":0,"bytes":0,"seq":0,"created":10,"expires":20}"#.utf8))
    #expect(turn.circle == "c1" && turn.created == 10 && turn.code == nil)
}

/// Answers every request with `reply` and keeps what was sent, so the client's routes can be checked end to end.
final class SocialStub: URLProtocol {
    nonisolated(unsafe) static var seen: [URLRequest] = []
    nonisolated(unsafe) static var reply = Data("{}".utf8)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var copy = request
        if copy.httpBody == nil, let stream = copy.httpBodyStream { copy.httpBody = Self.readAll(stream) }
        Self.seen.append(copy)
        if let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Self.reply)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    static func client() -> SocialClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SocialStub.self]
        return SocialClient(credential: DeviceCredential(deviceId: "d", token: "tok"), origin: URL(string: "https://example.test")!,
                            session: URLSession(configuration: configuration))
    }
}

@Suite(.serialized) struct SocialRoutes {
    @Test func leavingAndDeletingUseTheContractRoutes() async throws {
        SocialStub.seen = []
        SocialStub.reply = Data()
        let client = SocialStub.client()
        try await client.leaveCircle("c1")
        try await client.deleteCircle("c2")
        #expect(SocialStub.seen.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } == ["DELETE /api/v1/circles/c1/membership", "DELETE /api/v1/circles/c2"])
    }

    @Test func passingGoesToTheNextPersonOrTheOneNamed() async throws {
        SocialStub.seen = []
        SocialStub.reply = Data()
        let client = SocialStub.client()
        try await client.pass("t1")
        try await client.pass("t1", to: "p2")
        #expect(SocialStub.seen.count == 2)
        #expect(SocialStub.seen.allSatisfy { $0.httpMethod == "POST" && $0.url?.path == "/api/v1/turns/t1/pass" })
        #expect(SocialStub.seen.first?.httpBody?.isEmpty ?? true)
        let named = try JSONDecoder().decode([String: String].self, from: SocialStub.seen.last?.httpBody ?? Data())
        #expect(named["to"] == "p2")
    }

    @Test func onePersonsKeysForAPreview() async throws {
        SocialStub.seen = []
        SocialStub.reply = Data(#"{"personId":"p2","devices":[{"deviceId":"d1","suite":"x25519","publicKey":"AAAA","keyId":"k1","updated":3}]}"#.utf8)
        let keys = try await SocialStub.client().personKeys("p2")
        #expect(SocialStub.seen.first?.url?.path == "/api/v1/people/p2/keys")
        #expect(keys.personId == "p2" && keys.devices.map(\.keyId) == ["k1"])
    }

    @Test func oneApprovalIsReadByItsId() async throws {
        SocialStub.seen = []
        let card = #"{"personId":"p1","handle":"aoi","displayName":"あおい","avatar":{"kind":"letter","value":"A"}}"#
        SocialStub.reply = Data(#"{"id":"a1","circle":{"id":"c1","name":"Besties"},"author":\#(card),"mine":true,"contentHash":"ab","status":"pending","pictured":[{"person":\#(card),"decision":"approve"}],"created":1,"expires":2}"#.utf8)
        let approval = try await SocialStub.client().approval("a1")
        #expect(SocialStub.seen.first?.url?.path == "/api/v1/approvals/a1" && SocialStub.seen.first?.httpMethod == "GET")
        #expect(approval.status == "pending" && approval.pictured.first?.decision == "approve")
    }
}
