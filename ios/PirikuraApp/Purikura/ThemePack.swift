import SwiftUI

/// The approved theme packs. Each one sets every colour the app uses (owner decision: no light or dark mode; the
/// theme is the only source of the look). System-drawn UI follows the pack's light or dark base.
enum ThemePack: String, CaseIterable, Identifiable, Codable {
    case kawaii, neon, sakura, winter, christmas, newYear

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .kawaii: "pk.theme.kawaii"
        case .neon: "pk.theme.neon"
        case .sakura: "pk.theme.sakura"
        case .winter: "pk.theme.winter"
        case .christmas: "pk.theme.christmas"
        case .newYear: "pk.theme.newYear"
        }
    }

    var base: ColorScheme { self == .neon ? .dark : .light }

    var ink: Color {
        switch self {
        case .kawaii: Color(hex: 0x3B2140)
        case .neon: Color(hex: 0xF7F2FF)
        case .sakura: Color(hex: 0x3D2A2F)
        case .winter: Color(hex: 0x1F2B45)
        case .christmas: Color(hex: 0x3A1414)
        case .newYear: Color(hex: 0x3A1A14)
        }
    }

    var pop: Color {
        switch self {
        case .kawaii: Color(hex: 0xFF4F9A)
        case .neon: Color(hex: 0xFF3FB0)
        case .sakura: Color(hex: 0xF0679A)
        case .winter: Color(hex: 0xE8457A)
        case .christmas: Color(hex: 0xC8283C)
        case .newYear: Color(hex: 0xD23A2A)
        }
    }

    var pop2: Color {
        switch self {
        case .kawaii: Color(hex: 0x6FC3FF)
        case .neon: Color(hex: 0x2EF2FF)
        case .sakura: Color(hex: 0x74B88A)
        case .winter: Color(hex: 0x8FC7FF)
        case .christmas: Color(hex: 0x2F8A55)
        case .newYear: Color(hex: 0xC99A2E)
        }
    }

    /// Chips, fields and name tags.
    var chip: Color {
        switch self {
        case .neon: Color(hex: 0x241A4A)
        case .christmas: Color(hex: 0xFFFAF2)
        case .newYear: Color(hex: 0xFFFDF7)
        case .sakura: Color(hex: 0xFFFAFB)
        default: .white
        }
    }

    /// Opaque panel colour for Reduce Transparency and Increase Contrast.
    var solid: Color {
        switch self {
        case .kawaii: Color(hex: 0xFFF2F8)
        case .neon: Color(hex: 0x1C1633)
        case .sakura: Color(hex: 0xFFF5F6)
        case .winter: Color(hex: 0xF2F6FD)
        case .christmas: Color(hex: 0xFFFAF2)
        case .newYear: Color(hex: 0xFFFDF7)
        }
    }

    var backgroundStops: [Color] {
        switch self {
        case .kawaii: [Color(hex: 0xFFD6EC), Color(hex: 0xE8D4FF), Color(hex: 0xC9E9FF)]
        case .neon: [Color(hex: 0x0D0A24), Color(hex: 0x1A1240), Color(hex: 0x3A1D6E)]
        case .sakura: [Color(hex: 0xFDE3EA), Color(hex: 0xFFF4EC), Color(hex: 0xE4F3E2)]
        case .winter: [Color(hex: 0xA9C8F2), Color(hex: 0xDBE8FB), .white]
        case .christmas: [Color(hex: 0x7A1B26), Color(hex: 0xB23A3F), Color(hex: 0xF2E6D8)]
        case .newYear: [Color(hex: 0xF7D9C9), Color(hex: 0xFFF4E6), Color(hex: 0xF2E2C4)]
        }
    }

    var background: LinearGradient {
        LinearGradient(colors: backgroundStops, startPoint: .top, endPoint: .bottom)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

private struct ThemePackKey: EnvironmentKey {
    static let defaultValue: ThemePack = .kawaii
}

extension EnvironmentValues {
    var themePack: ThemePack {
        get { self[ThemePackKey.self] }
        set { self[ThemePackKey.self] = newValue }
    }
}

/// Applies a theme to a whole screen: its background, its ink colour, its tint, and its fixed light or dark base.
struct Themed: ViewModifier {
    let theme: ThemePack

    func body(content: Content) -> some View {
        ZStack {
            // The theme fills the whole screen, edge to edge, whatever size the content is.
            theme.background.ignoresSafeArea()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(theme.ink)
        .tint(theme.pop)
        .environment(\.themePack, theme)
        .preferredColorScheme(theme.base)
        .onAppear { PKAppearance.apply(theme) }
        .onChange(of: theme) { _, pack in PKAppearance.apply(pack) }
    }
}

extension View {
    func themed(_ theme: ThemePack) -> some View { modifier(Themed(theme: theme)) }
}

/// The display face for big purikura lettering: rounded, heavy, outlined in the theme's colour.
struct PopLettering: ViewModifier {
    @Environment(\.themePack) private var theme
    var size: CGFloat

    private var edge: CGFloat { max(1.5, min(4, size * 0.07)) }

    func body(content: Content) -> some View {
        content
            .font(PKType.display(size))
            .foregroundStyle(.white)
            // Board: white fill with a pop stroke of about a tenth of the letter size.
            .shadow(color: theme.pop, radius: 0, x: edge, y: edge)
            .shadow(color: theme.pop, radius: 0, x: -edge, y: -edge)
            .shadow(color: theme.pop, radius: 0, x: edge, y: -edge)
            .shadow(color: theme.pop, radius: 0, x: -edge, y: edge)
            .shadow(color: theme.pop, radius: 0, x: 0, y: edge * 1.3)
            .shadow(color: theme.pop, radius: 0, x: 0, y: -edge * 1.3)
            .shadow(color: theme.pop, radius: 0, x: edge * 1.3, y: 0)
            .shadow(color: theme.pop, radius: 0, x: -edge * 1.3, y: 0)
    }
}

extension View {
    func popLettering(_ size: CGFloat) -> some View { modifier(PopLettering(size: size)) }
}

/// Each pack's own decorations, scattered over its backgrounds (boards: theme packs carry their own art).
struct ThemeDecor: View {
    let pack: ThemePack
    var opacity: Double = 0.9

    private var glyphs: [String] {
        switch pack {
        case .kawaii: ["💖", "✨", "🎀", "⭐️", "🍓", "🫧"]
        case .neon: ["✦", "⚡️", "💜", "★", "✧", "💫"]
        case .sakura: ["🌸", "🌸", "🍃", "✿", "🌷", "🌸"]
        case .winter: ["❄️", "⛄️", "✨", "❅", "❄️", "🧤"]
        case .christmas: ["🎄", "🎁", "⭐️", "❄️", "🔔", "🍬"]
        case .newYear: ["🎍", "🧧", "🌅", "🎉", "🐉", "🎊"]
        }
    }

    var body: some View {
        GeometryReader { box in
            ForEach(0..<14, id: \.self) { k in
                // Fixed positions per index, so the art doesn't jump between renders.
                let x = (Double((k * 37) % 100) / 100.0) * box.size.width
                let y = (Double((k * 61 + 13) % 100) / 100.0) * box.size.height
                Text(verbatim: glyphs[k % glyphs.count])
                    .font(.system(size: 18 + Double((k * 7) % 16)))
                    .rotationEffect(.degrees(Double((k * 29) % 50) - 25))
                    .position(x: x, y: y)
                    .opacity(opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Segmented controls become lists at the largest text sizes (boards §8 "Largest text").
struct AdaptiveSegmented: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size
    func body(content: Content) -> some View {
        if size.isAccessibilitySize { content.pickerStyle(.inline) } else { content.pickerStyle(.segmented) }
    }
}

extension View {
    func adaptiveSegmented() -> some View { modifier(AdaptiveSegmented()) }
}
