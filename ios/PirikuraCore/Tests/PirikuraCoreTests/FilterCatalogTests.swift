import Foundation
import Testing
@testable import PirikuraCore

@Test func filterCatalogIdsAreUniqueAndEveryGroupHasFilters() {
    #expect(Set(FilterCatalog.all.map(\.id)).count == FilterCatalog.all.count)
    for group in FilterCatalog.Group.allCases {
        #expect(!FilterCatalog.entries(in: group).isEmpty, "\(group) is empty")
        #expect(FilterCatalog.entries(in: group).allSatisfy { $0.id.hasPrefix(group.rawValue + ".") })
    }
    #expect(FilterCatalog.all.count >= 60)
}

@Test func olderLookRecipesDecodeWithoutFilterOrAdjustments() throws {
    let old = try JSONDecoder().decode(LookRecipe.self, from: Data(#"{"style":"film","intensity":0.4}"#.utf8))
    #expect(old == LookRecipe(style: .film, intensity: 0.4))
    #expect(old.filter == nil && old.adjust == nil)
}

@Test func filterAndAdjustmentsRoundTripAndUnknownFiltersAreDropped() throws {
    var adjust = LookAdjustments()
    adjust[.warmth] = 0.3
    adjust[.grain] = 2            // clamped to its 0...1 range
    adjust[.exposure] = .nan      // not finite: treated as 0
    #expect(adjust.grain == 1 && adjust.exposure == 0 && adjust.isValid)
    let recipe = LookRecipe(intensity: 0.8, filter: "photos.noir", adjust: adjust)
    let decoded = try JSONDecoder().decode(LookRecipe.self, from: JSONEncoder().encode(recipe))
    #expect(decoded == recipe)
    #expect(!decoded.isIdentity)
    #expect(LookRecipe(filter: "not.a.filter").filter == nil)
    #expect(LookRecipe().isIdentity)
    #expect(LookRecipe(adjust: LookAdjustments()).isIdentity)
}

@Test func stickerEffectsLiveOnlyOnStickerLayers() {
    var emoji = Layer(content: .sticker("🦄"))
    #expect(emoji.stickerEffect == .none)
    emoji.stickerEffect = .shiny
    #expect(emoji.style == "shiny" && emoji.stickerEffect == .shiny)
    emoji.stickerEffect = .none
    #expect(emoji.style == nil)
    var caption = Layer(content: .text("Hi"), style: "neon")
    caption.stickerEffect = .outline
    #expect(caption.style == "neon" && caption.stickerEffect == .none)
    let unknown = Layer(content: .sticker("★"), style: "sparkle-from-the-future")
    #expect(unknown.stickerEffect == .none)
}
