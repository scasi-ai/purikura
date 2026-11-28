import Foundation
import Testing
@testable import PirikuraCore

@Test func groupPostcardFitsTheWholeStillAndReservesASeparateQRCodeArea() throws {
    let page = PostcardLayout.pageSize
    #expect(abs(page.width * 25.4 / 72 - 100) < 0.000001)
    #expect(abs(page.height * 25.4 / 72 - 148) < 0.000001)
    #expect(PostcardLayout.pixelSize(at: 300) == CGSize(width: 1181, height: 1748))
    let margin = 4.0 * 72 / 25.4
    for artwork in [CGSize(width: 720, height: 1440), CGSize(width: 1200, height: 1200),
                    CGSize(width: 720, height: 1066)] {
        let plain = try #require(PostcardLayout(artworkSize: artwork, includesPlayback: false))
        let linked = try #require(PostcardLayout(artworkSize: artwork, includesPlayback: true))
        let code = try #require(linked.playbackFrame)
        #expect(plain.playbackFrame == nil)
        #expect(code.minY - linked.artworkFrame.maxY >= margin - 0.000001)
        #expect(code.maxY <= page.height - margin + 0.000001)
        for frame in [plain.artworkFrame, linked.artworkFrame] {
            #expect(abs(frame.width / frame.height - artwork.width / artwork.height) < 0.000001)
            #expect(frame.minX >= margin - 0.000001 && frame.maxX <= page.width - margin + 0.000001)
            #expect(frame.minY >= margin - 0.000001 && frame.maxY <= page.height - margin + 0.000001)
        }
    }
    #expect(PostcardLayout(artworkSize: .zero, includesPlayback: false) == nil)
}
