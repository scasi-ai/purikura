import Foundation
import Testing
@testable import PirikuraCore

@Test func layersFromOlderDraftsDecodeWithoutAStyle() throws {
    let json = Data("""
        {"id":"7B0A8D42-1E3C-4B0B-9F40-1B2D9A3C4E5F","category":"sticker","content":{"text":{"_0":"Hi"}},
         "transform":{"position":{"x":0.5,"y":0.5},"scale":1,"rotation":0,"z":0},"color":"#784363","locked":false}
        """.utf8)
    let layer = try JSONDecoder().decode(Layer.self, from: json)
    #expect(layer.style == nil)
    #expect(layer.textStyle == .plain)
    #expect(layer.penStyle == PenStyle(kind: .marker, size: 2))
}

@Test func stylesRoundTripAndDuplicate() throws {
    var layer = Layer(content: .text("Merry"), style: TextStyle.neon.rawValue)
    let decoded = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
    #expect(decoded.textStyle == .neon)
    #expect(layer.duplicate().style == "neon")
    layer.style = PenStyle(kind: .highlighter, size: 9).raw
    #expect(layer.style == "pen.highlighter.3")
    #expect(layer.penStyle.kind == .highlighter)
    #expect(PenStyle(raw: "pen.glitter.2") == nil)
}

@Test func stickerCatalogHasEveryCategoryAndSeasonalPacks() {
    for category in StickerCatalog.Category.allCases {
        for theme in Theme.allCases {
            #expect(!StickerCatalog.stickers(category, theme: theme).isEmpty)
        }
    }
    #expect(StickerCatalog.seasonal(.newYear).contains("🎍"))
    let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 26))!
    #expect(StickerCatalog.dateStamp(date, calendar: Calendar(identifier: .gregorian)) == "2026.11.26")
}

@Test func nengajoUsesTheRightZodiacAndEraYear() {
    #expect(Nengajo.zodiac(2026).kanji == "午")
    #expect(Nengajo.zodiac(2027).name == "ひつじ")
    #expect(Nengajo.zodiac(2019).kanji == "亥")
    let formal = Nengajo.lines(year: 2027, tone: .formal, language: .japanese)
    #expect(formal.first == "謹賀新年")
    #expect(formal.last == "令和9年 元旦")
    #expect(Nengajo.lines(year: 2027, tone: .playful, language: .english).contains("More photos together in 2027"))
}
