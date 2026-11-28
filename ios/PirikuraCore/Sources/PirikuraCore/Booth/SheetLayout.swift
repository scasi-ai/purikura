import Foundation

/// The three approved sheet templates (boards §7.5): portrait 2:3, one hero, two medium, three small, and a title band.
/// Never a strip and never a uniform grid. Slots are in a 0…1 space over the whole sheet.
public enum SheetTemplate: String, CaseIterable, Codable, Sendable {
    case spotlight, sideBySide, centreStage

    /// The pixel size every template renders at, at least 1200×1800 (§7.5).
    public static let pixelSize = (width: 1200, height: 1800)

    public struct Layout: Sendable, Equatable {
        public let hero: NormalizedRect
        public let medium: [NormalizedRect]
        public let small: [NormalizedRect]
        public let band: NormalizedRect
        public var slots: [NormalizedRect] { [hero] + medium + small }
    }

    public var layout: Layout {
        switch self {
        case .spotlight:
            return Layout(
                hero: NormalizedRect(x: 0.05, y: 0.04, width: 0.90, height: 0.44),
                medium: [NormalizedRect(x: 0.05, y: 0.50, width: 0.44, height: 0.22),
                         NormalizedRect(x: 0.51, y: 0.50, width: 0.44, height: 0.22)],
                small: (0..<3).map { NormalizedRect(x: 0.05 + Double($0) * 0.307, y: 0.74, width: 0.286, height: 0.14) },
                band: NormalizedRect(x: 0, y: 0.90, width: 1, height: 0.10))
        case .sideBySide:
            return Layout(
                hero: NormalizedRect(x: 0.04, y: 0.11, width: 0.56, height: 0.56),
                medium: [NormalizedRect(x: 0.62, y: 0.11, width: 0.34, height: 0.27),
                         NormalizedRect(x: 0.62, y: 0.40, width: 0.34, height: 0.27)],
                small: (0..<3).map { NormalizedRect(x: 0.04 + Double($0) * 0.3125, y: 0.70, width: 0.295, height: 0.26) },
                band: NormalizedRect(x: 0, y: 0, width: 1, height: 0.09))
        case .centreStage:
            return Layout(
                hero: NormalizedRect(x: 0.16, y: 0.245, width: 0.68, height: 0.42),
                medium: [NormalizedRect(x: 0.04, y: 0.04, width: 0.44, height: 0.17),
                         NormalizedRect(x: 0.52, y: 0.04, width: 0.44, height: 0.17)],
                small: (0..<3).map { NormalizedRect(x: 0.04 + Double($0) * 0.3125, y: 0.71, width: 0.295, height: 0.16) },
                band: NormalizedRect(x: 0, y: 0.89, width: 1, height: 0.11))
        }
    }

    /// Assigns six shots to slots: the hero first, then the rest in shot order.
    public static func arrange(shots: [Int], hero: Int) -> [Int] {
        guard shots.contains(hero) else { return shots }
        return [hero] + shots.filter { $0 != hero }
    }

    /// "Choosing nothing gives the first template with the most-decorated shot as hero" (§7.5). Ties go to the
    /// earlier shot.
    public static func defaultChoice(decorationCounts: [Int: Int], shots: [Int]) -> (template: SheetTemplate, hero: Int) {
        let hero = shots.max { a, b in
            let ca = decorationCounts[a] ?? 0, cb = decorationCounts[b] ?? 0
            return ca == cb ? a > b : ca < cb
        } ?? shots.first ?? 0
        return (.spotlight, hero)
    }
}

/// Title band text: the date and everyone's names. Long names shrink the type, then wrap to two lines; a name is
/// never cut (boards "Six long names").
public enum TitleBand {
    public struct Fit: Equatable, Sendable {
        public let lines: [String]
        public let scale: Double
    }

    /// `width` is how many characters fit on one line at full size.
    public static func fit(title: String, date: String, names: [String], width: Int) -> Fit {
        let one = ([title, date] + names).joined(separator: " · ")
        if one.count <= width { return Fit(lines: [one], scale: 1) }
        let shrunk = Double(width) / Double(one.count)
        if shrunk >= 0.75 { return Fit(lines: [one], scale: shrunk) }
        let first = [title, date].joined(separator: " · ")
        let second = names.joined(separator: " ")
        let longest = max(first.count, second.count)
        return Fit(lines: [first, second], scale: min(1, Double(width) / Double(longest)))
    }
}

/// Postcards: one framed shot with a greeting (owner decision). Hagaki is 100 × 148 mm; 4×6 is 4 × 6 in.
public enum PostcardSize: String, CaseIterable, Codable, Sendable {
    case hagaki, fourBySix

    /// Pixels at 300 dpi.
    public var pixelSize: (width: Int, height: Int) {
        switch self {
        case .hagaki: (Int((100 / 25.4 * 300).rounded()), Int((148 / 25.4 * 300).rounded()))
        case .fourBySix: (1200, 1800)
        }
    }

    /// The photo window and greeting band, in 0…1 over the card.
    public var photo: NormalizedRect { NormalizedRect(x: 0.08, y: 0.07, width: 0.84, height: 0.69) }
    public var greeting: NormalizedRect { NormalizedRect(x: 0.06, y: 0.79, width: 0.88, height: 0.12) }
    /// Address backs are hagaki only.
    public var hasAddressBack: Bool { self == .hagaki }
}

/// Share-only sizes (owner decision): the sheet sits centred on its theme background, never cropped.
public enum ShareSize: String, CaseIterable, Codable, Sendable {
    case sheet, feed, story

    public var pixelSize: (width: Int, height: Int) {
        switch self {
        case .sheet: (1200, 1800)
        case .feed: (1080, 1350)
        case .story: (1080, 1920)
        }
    }

    /// Where a 2:3 sheet goes inside this canvas, with a margin, scaled to fit without cropping.
    public func sheetFrame(margin: Double = 0.06) -> (x: Double, y: Double, width: Double, height: Double) {
        let (w, h) = (Double(pixelSize.width), Double(pixelSize.height))
        if self == .sheet { return (0, 0, w, h) }
        let availableW = w * (1 - 2 * margin), availableH = h * (1 - 2 * margin)
        let scale = min(availableW / 2, availableH / 3)
        let sw = 2 * scale, sh = 3 * scale
        return ((w - sw) / 2, (h - sh) / 2, sw, sh)
    }
}
