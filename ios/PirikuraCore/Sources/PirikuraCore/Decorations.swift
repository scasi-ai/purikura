import Foundation

/// Lettering styles for text layers.
public enum TextStyle: String, CaseIterable, Identifiable, Sendable {
    case plain, bubble, outline, neon, stamp
    public var id: String { rawValue }
}

/// Pens for drawing layers. Stored in `Layer.style` as "pen.<kind>.<size>".
public struct PenStyle: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case marker, neon, highlighter
        public var id: String { rawValue }
    }

    public var kind: Kind
    /// 1 (fine) to 3 (bold).
    public var size: Int

    public init(kind: Kind = .marker, size: Int = 2) {
        self.kind = kind
        self.size = min(3, max(1, size))
    }

    public init?(raw: String?) {
        guard let parts = raw?.split(separator: "."), parts.count == 3, parts[0] == "pen",
              let kind = Kind(rawValue: String(parts[1])), let size = Int(parts[2]) else { return nil }
        self.init(kind: kind, size: size)
    }

    public var raw: String { "pen.\(kind.rawValue).\(size)" }
}

extension Layer {
    public var textStyle: TextStyle { style.flatMap(TextStyle.init(rawValue:)) ?? .plain }
    public var penStyle: PenStyle { PenStyle(raw: style) ?? PenStyle() }
}

/// The sticker catalog from the design system, grouped as the editor shows it.
public enum StickerCatalog {
    public enum Category: String, CaseIterable, Identifiable, Sendable {
        case kira, love, cute, shapes, season
        public var id: String { rawValue }
    }

    public static func stickers(_ category: Category, theme: Theme) -> [String] {
        switch category {
        case .kira: ["★", "✦", "✧", "✶", "✺", "❋", "✨", "💫"]
        case .love: ["♥", "♡", "❣", "💕", "💖", "💗", "💝", "🫶"]
        case .cute: ["🎀", "👑", "🐱", "🐰", "🌸", "🍓", "🧸", "🦄"]
        case .shapes: ["💬", "☁︎", "◎", "○", "◆", "▲", "☀︎", "☾"]
        case .season: seasonal(theme)
        }
    }

    public static func seasonal(_ theme: Theme) -> [String] {
        switch theme {
        case .booth: ["📸", "🎞️", "🌈", "🍭"]
        case .christmas: ["🎄", "🎅", "🎁", "⛄", "🔔", "❄︎"]
        case .winter: ["❄︎", "☃︎", "🧣", "🧤", "☕", "🕯️"]
        case .newYear: ["🎍", "🐴", "⛩️", "🎐", "🧧", "🌅"]
        }
    }

    /// A date stamp in the strip's language, e.g. "2026.11.26".
    public static func dateStamp(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d.%02d.%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Japanese New Year postcard (年賀状) wording.
public enum Nengajo {
    public enum Tone: String, CaseIterable, Identifiable, Sendable {
        case formal, playful
        public var id: String { rawValue }
    }

    private static let animals = ["子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥"]
    private static let animalNames = ["ねずみ", "うし", "とら", "うさぎ", "たつ", "へび", "うま", "ひつじ", "さる", "とり", "いぬ", "いのしし"]

    /// The zodiac sign of a Gregorian year (2020 was the rat).
    public static func zodiac(_ year: Int) -> (kanji: String, name: String) {
        let index = ((year - 2020) % 12 + 12) % 12
        return (animals[index], animalNames[index])
    }

    /// Lines for the card, top to bottom.
    public static func lines(year: Int, tone: Tone, language: StudioLanguage) -> [String] {
        switch (tone, language) {
        case (.formal, .japanese): ["謹賀新年", "旧年中は大変お世話になりました", "本年もどうぞよろしくお願い申し上げます", "令和\(year - 2018)年 元旦"]
        case (.playful, .japanese): ["あけおめ！", "今年もいっぱい撮ろうね", "\(year)年 \(zodiac(year).name)どし"]
        case (.formal, .korean): ["근하신년", "새해 복 많이 받으세요", "\(year)년 새해 아침"]
        case (.playful, .korean): ["새해 복 많이 받아!", "올해도 많이 찍자", "\(year)"]
        case (.formal, _): ["Happy New Year", "With warm wishes for \(year)", "January 1, \(year)"]
        case (.playful, _): ["Happy New Year!", "More photos together in \(year)", "\(year)"]
        }
    }
}

/// Finishes for emoji, Genmoji, scanned and generated stickers, like the effects in Messages.
/// Stored in `Layer.style` for sticker and image layers.
public enum StickerEffect: String, CaseIterable, Identifiable, Sendable {
    case none, outline, shadow, shiny, puffy, comic
    public var id: String { rawValue }
}

extension Layer {
    /// Emoji, image and 3D layers can carry a sticker finish.
    public var takesStickerEffect: Bool {
        switch content {
        case .sticker, .image, .spatial: true
        case .text, .drawing: false
        }
    }

    /// The sticker finish of an emoji, image or 3D layer. Text and drawings keep their own styles.
    public var stickerEffect: StickerEffect {
        get {
            switch content {
            case .sticker, .image, .spatial: style.flatMap(StickerEffect.init(rawValue:)) ?? .none
            case .text, .drawing: .none
            }
        }
        set {
            switch content {
            case .sticker, .image, .spatial: style = newValue == .none ? nil : newValue.rawValue
            case .text, .drawing: break
            }
        }
    }
}
