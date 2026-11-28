import Foundation
import Testing
@testable import PirikuraCore

private func area(_ r: NormalizedRect) -> Double { r.width * r.height * 1.5 } // in a 2:3 sheet's square units

private func overlaps(_ a: NormalizedRect, _ b: NormalizedRect) -> Bool {
    a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height
}

@Test(arguments: SheetTemplate.allCases)
func everyTemplateIsOneHeroTwoMediumThreeSmallWithABand(_ template: SheetTemplate) {
    let l = template.layout
    #expect(l.medium.count == 2)
    #expect(l.small.count == 3)
    let all = l.slots + [l.band]
    for r in all {
        #expect(r.x >= 0 && r.y >= 0 && r.x + r.width <= 1.0001 && r.y + r.height <= 1.0001)
    }
    for (i, a) in all.enumerated() {
        for b in all[(i + 1)...] { #expect(!overlaps(a, b)) }
    }
    #expect(area(l.hero) > 2 * l.medium.map(area).max()!)
    #expect(l.medium.map(area).min()! > l.small.map(area).max()!)
    #expect(SheetTemplate.pixelSize.width * 3 == SheetTemplate.pixelSize.height * 2)
    #expect(SheetTemplate.pixelSize.width >= 1200)
}

@Test(arguments: SheetTemplate.allCases)
func noTemplateIsAStripOrAUniformGrid(_ template: SheetTemplate) {
    let sizes = Set(template.layout.slots.map { (area($0) * 1000).rounded() })
    #expect(sizes.count >= 3)
    let columns = Set(template.layout.slots.map { ($0.x * 100).rounded() })
    #expect(columns.count > 1)
}

@Test func theDefaultIsSpotlightWithTheMostDecoratedShot() {
    let choice = SheetTemplate.defaultChoice(decorationCounts: [0: 2, 3: 9, 4: 9, 5: 1], shots: [0, 1, 2, 3, 4, 5])
    #expect(choice.template == .spotlight)
    #expect(choice.hero == 3)
    #expect(SheetTemplate.defaultChoice(decorationCounts: [:], shots: [0, 1, 2, 3, 4, 5]).hero == 0)
    #expect(SheetTemplate.arrange(shots: [0, 1, 2, 3, 4, 5], hero: 3) == [3, 0, 1, 2, 4, 5])
}

@Test func titleBandShrinksThenWrapsAndNeverCutsAName() {
    let short = TitleBand.fit(title: "BEST DAY", date: "2026.11.27", names: ["Aoi", "Mei"], width: 60)
    #expect(short.lines.count == 1 && short.scale == 1)
    let names = ["Alexandrina", "Bartholomew", "Christabelle", "Maximiliano", "Anastasiya", "Konstantinos"]
    let long = TitleBand.fit(title: "BEST DAY", date: "2026.11.27", names: names, width: 60)
    #expect(long.lines.count == 2)
    for name in names { #expect(long.lines.joined(separator: " ").contains(name)) }
    #expect(long.scale <= 1 && long.scale > 0.5)
}

@Test func postcardSizesMatchHagakiAndFourBySix() {
    #expect(PostcardSize.hagaki.pixelSize.width == 1181)
    #expect(PostcardSize.hagaki.pixelSize.height == 1748)
    #expect(PostcardSize.fourBySix.pixelSize.width == 1200)
    #expect(PostcardSize.hagaki.hasAddressBack)
    #expect(!PostcardSize.fourBySix.hasAddressBack)
    let card = PostcardSize.hagaki
    #expect(card.photo.y + card.photo.height <= card.greeting.y)
}

@Test(arguments: ShareSize.allCases)
func shareSizesHoldTheWholeSheetWithoutCropping(_ size: ShareSize) {
    let f = size.sheetFrame()
    let (w, h) = (Double(size.pixelSize.width), Double(size.pixelSize.height))
    #expect(abs(f.width / f.height - 2.0 / 3.0) < 0.0001)
    #expect(f.x >= 0 && f.y >= 0 && f.x + f.width <= w + 0.001 && f.y + f.height <= h + 0.001)
    #expect(abs(f.x - (w - f.x - f.width)) < 0.001)
}
