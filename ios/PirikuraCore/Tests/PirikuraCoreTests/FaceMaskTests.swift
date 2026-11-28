#if canImport(CoreImage)
import CoreGraphics
import Foundation
import Testing
@testable import PirikuraCore

/// A 200 × 200 test card: a checkerboard face area on the left, plain color on the right.
private func testCard() throws -> CGImage {
    let side = 200
    let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    for x in stride(from: 20, to: 80, by: 4) {
        for y in stride(from: 100, to: 160, by: 4) where (x + y) / 4 % 2 == 0 {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: x, y: y, width: 4, height: 4))
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: x + 2, y: y, width: 2, height: 4))
        }
    }
    return try #require(context.makeImage())
}

private func pixels(_ image: CGImage) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return bytes
}

/// Mean absolute difference between neighbouring pixels: high for sharp detail, low once blurred.
private func detail(_ bytes: [UInt8], width: Int, rows: Range<Int>, columns: Range<Int>) -> Double {
    var total = 0.0, count = 0.0
    for y in rows { for x in columns.dropLast() {
        let a = (y * width + x) * 4, b = a + 4
        total += Double(abs(Int(bytes[a]) - Int(bytes[b])))
        count += 1
    } }
    return total / count
}

@Test func blurringRemovesDetailInsideTheFaceAndKeepsTheRestUntouched() throws {
    let card = try testCard()
    // The face sits at x 20–80 and, from the top, y 40–100 of the 200-pixel card.
    let blurred = try #require(FaceMask.blur(card, regions: [[0.1, 0.2, 0.3, 0.3]]))
    #expect(blurred.width == card.width && blurred.height == card.height)
    let before = try pixels(card), after = try pixels(blurred)
    let faceBefore = detail(before, width: 200, rows: 50..<90, columns: 30..<70)
    let faceAfter = detail(after, width: 200, rows: 50..<90, columns: 30..<70)
    #expect(faceBefore > 40)
    #expect(faceAfter < faceBefore / 4)
    // The right half, far from the padded region, is byte-for-byte unchanged.
    for y in 0..<200 { for x in 150..<200 {
        let i = (y * 200 + x) * 4
        #expect(abs(Int(before[i]) - Int(after[i])) <= 1)
    } }
}

@Test func noRegionsLeavesTheImageAsItWas() throws {
    let card = try testCard()
    let same = try #require(FaceMask.blur(card, regions: []))
    #expect(try pixels(same) == pixels(card))
}
#endif

#if canImport(CoreImage)
@Test func retouchBrightensOnlyInsideTheFaceAndIsOffByDefault() throws {
    var project = Project()
    #expect(project.design.retouch == nil)
    project.design.layers.append(Layer(content: .sticker("★")))
    guard case let .proposal(operations) = EditingAgent.interpret("brighten my face", project: project, selectedLayer: nil) else {
        Issue.record("Expected a retouch proposal")
        return
    }
    #expect(operations == [.retouch(0.6)])
    #expect(try EditingAgent.apply(operations, to: project).design.retouch == 0.6)
    #expect(try EditingAgent.apply([.retouch(0)], to: project).design.retouch == nil)

    let side = 120
    let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.4, green: 0.3, blue: 0.25, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let card = try #require(context.makeImage())
    let retouched = try #require(FaceMask.retouch(card, regions: [[0.25, 0.25, 0.5, 0.5]], amount: 1))
    func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let probe = try #require(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        probe.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return bytes
    }
    let centerBefore = try pixel(card, 60, 60), centerAfter = try pixel(retouched, 60, 60)
    #expect(Int(centerAfter[0]) > Int(centerBefore[0]) + 10)
    #expect(try pixel(retouched, 3, 3) == pixel(card, 3, 3))
}
#endif
