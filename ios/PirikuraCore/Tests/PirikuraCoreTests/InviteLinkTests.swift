import Foundation
import Testing
@testable import PirikuraCore

@Test func httpsInviteLinksOnTheOriginRoute() {
    let origin = URL(string: "https://pirikura.example.test:24404")!
    #expect(InviteLink.parse(URL(string: "https://pirikura.example.test:24404/s#ABC-234")!, origin: origin) == .booth("ABC234"))
    #expect(InviteLink.parse(URL(string: "https://pirikura.example.test:24404/c#abcd-efgh")!, origin: origin) == .circle("ABCDEFGH"))
    #expect(InviteLink.parse(URL(string: "https://pirikura.example.test:24404/t#ABCD-EFGH")!, origin: origin) == .turns("ABCDEFGH"))
    // Another host, an unknown path or a bad code is not an invite.
    #expect(InviteLink.parse(URL(string: "https://elsewhere.test/c#ABCD-EFGH")!, origin: origin) == nil)
    #expect(InviteLink.parse(URL(string: "https://pirikura.example.test:24404/x#ABCD-EFGH")!, origin: origin) == nil)
    #expect(InviteLink.parse(URL(string: "https://pirikura.example.test:24404/s#ABC")!, origin: origin) == nil)
    #expect(InviteLink.parse(URL(string: "https://pirikura.example.test:24404/c")!, origin: origin) == nil)
}

@Test func customSchemeInviteLinksRoute() {
    #expect(InviteLink.parse(URL(string: "pirikura://s#ABC234")!) == .booth("ABC234"))
    #expect(InviteLink.parse(URL(string: "pirikura://c/ABCD-EFGH")!) == .circle("ABCDEFGH"))
    #expect(InviteLink.parse(URL(string: "pirikura:///t#ABCD-EFGH")!) == .turns("ABCDEFGH"))
    #expect(InviteLink.parse(URL(string: "pirikura://t?code=abcd-efgh")!) == .turns("ABCDEFGH"))
    #expect(InviteLink.parse(URL(string: "pirikura://settings")!) == nil)
    #expect(InviteLink.parse(URL(string: "line://c#ABCD-EFGH")!) == nil)
}
