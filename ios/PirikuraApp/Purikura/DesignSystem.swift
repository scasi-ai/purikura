import SwiftUI
import UIKit

// The Pirikura design system: one place for type, spacing, shape and every shared control, taken from the approved
// boards (design/boards/pirikura-boards.html; token table in docs/design-system.md). Every colour comes from the
// screen's ThemePack. Screens use only these: `pkFont`, `PKSpace`, `PKRadius`, `PKButtonStyle` (`.pkPrimary`,
// `.pkSecondary`, `.pkQuiet`, `.pkDestructive`), `pkChip`, `PKSegmented`, `pkPanel`/`pkGlass`, `pkField`,
// `PKScreenHeader`, `PKSheetHeader`, `PKSectionLabel`, `PKRow`, `PKSliderRow`, `PKBanner`, `PKStep`, `PKSplitRow`.

// MARK: - Theme tokens the boards add to ThemePack

extension ThemePack {
    /// Secondary ink: captions and hints (`--ink2`).
    var ink2: Color {
        switch self {
        case .kawaii: Color(hex: 0x6E4D73)
        case .neon: Color(hex: 0xC9B8FF)
        case .sakura: Color(hex: 0x7A5A61)
        case .winter: Color(hex: 0x50607F)
        case .christmas: Color(hex: 0x6B3B33)
        case .newYear: Color(hex: 0x7A4A30)
        }
    }

    /// Unselected chips, row dividers and field borders (`--chip-soft`).
    var chipSoft: Color {
        switch self {
        case .kawaii: Color.white.opacity(0.55)
        case .neon: Color(hex: 0x2EF2FF).opacity(0.16)
        case .sakura, .winter: Color.white.opacity(0.6)
        case .christmas: Color(hex: 0xFFFAF2).opacity(0.6)
        case .newYear: Color(hex: 0xFFFDF7).opacity(0.6)
        }
    }

    /// Text-field fill (`--field-bg`).
    var field: Color {
        switch self {
        case .kawaii: Color.white.opacity(0.6)
        case .neon: Color.white.opacity(0.1)
        case .sakura, .winter: Color.white.opacity(0.65)
        case .christmas: Color(hex: 0xFFFAF2).opacity(0.7)
        case .newYear: Color(hex: 0xFFFDF7).opacity(0.7)
        }
    }

    /// Destructive actions (the boards' End booth and Delete buttons).
    var danger: Color { Color(hex: 0xD92D4C) }

    /// Behind modals (`.scrim`).
    var scrim: Color { Color(hex: 0x140A19).opacity(0.35) }

    /// The 1 pt edge of a glass panel (neon uses a lilac edge on the boards).
    var glassEdge: Color { self == .neon ? Color(hex: 0xC8B4FF).opacity(0.45) : Color.white.opacity(0.55) }
}

// MARK: - Fonts

/// The board faces, bundled in Fonts/ (SIL Open Font License) and registered with UIAppFonts in
/// ExtensionInfo/Pirikura-Info.plist. PostScript names as the font files declare them.
enum PKFonts {
    static let display = "MochiyPopOne-Regular"
    static let regular = "RoundedMplus1c-Regular"
    /// Weight 500 (the boards' segmented controls outside the phone); kept for completeness.
    static let medium = "RoundedMplus1c-Medium"
    static let bold = "RoundedMplus1c-Bold"
    static let extraBold = "RoundedMplus1c-ExtraBold"

    /// True when the bundled faces are registered; false falls back to SF Rounded at the same Dynamic Type styles.
    static let available: Bool = [display, regular, bold, extraBold].allSatisfy { UIFont(name: $0, size: 12) != nil }
}

/// The type scale. Board size × 1.4, snapped to a Dynamic Type style so it grows with the user's text size.
enum PKType {
    /// Screen titles (board `.h-disp` 20–22 px).
    case title
    /// Big option and card titles (board `.h-disp` 16–18 px).
    case headline
    /// Timers and codes (board `.timer` 15 px), monospaced digits.
    case numeric
    /// Panel titles (board `<b>` 12 px / 800).
    case sectionTitle
    /// Body copy (board 12 px / 400).
    case body
    /// Row and banner labels (board 11–12 px / 700–800).
    case bodyStrong
    /// Every button (board `.btn` 13 px / 800).
    case button
    /// Pills, chips and segments (board `.pill` 10 px / 700).
    case label
    /// Hints and values (board `.mini` 10 px); pair with `theme.ink2`.
    case caption
    /// Name tags, cursors and badges (board 9 px / 800).
    case micro

    private var spec: (face: String, size: CGFloat, relativeTo: Font.TextStyle, weight: Font.Weight) {
        switch self {
        case .title: (PKFonts.display, 28, .title, .black)
        case .headline: (PKFonts.display, 22, .title2, .black)
        case .numeric: (PKFonts.display, 20, .title3, .black)
        case .sectionTitle: (PKFonts.extraBold, 17, .headline, .heavy)
        case .body: (PKFonts.regular, 16, .callout, .regular)
        case .bodyStrong: (PKFonts.extraBold, 16, .callout, .heavy)
        case .button: (PKFonts.extraBold, 18, .body, .heavy)
        case .label: (PKFonts.bold, 14, .footnote, .bold)
        case .caption: (PKFonts.regular, 14, .footnote, .regular)
        case .micro: (PKFonts.extraBold, 12, .caption, .heavy)
        }
    }

    var font: Font {
        let s = spec
        let base = PKFonts.available ? Font.custom(s.face, size: s.size, relativeTo: s.relativeTo)
            : Font.system(s.relativeTo, design: .rounded, weight: s.weight)
        return self == .numeric ? base.monospacedDigit() : base
    }

    /// Join, invite and recovery codes: monospaced so 5/S and 2/Z, which the code alphabet keeps, can't be mistaken.
    /// (The board's code boxes use the display face, but each box there holds one character; a run of letters needs
    /// fixed-width glyphs to stay unambiguous.)
    static func code(_ style: Font.TextStyle) -> Font { Font.system(style, design: .monospaced, weight: .heavy) }

    /// The display face at any size (pop lettering, countdowns), scaling with Dynamic Type.
    static func display(_ size: CGFloat) -> Font {
        PKFonts.available ? Font.custom(PKFonts.display, size: size, relativeTo: .largeTitle)
            : Font.system(size: size, weight: .black, design: .rounded)
    }
}

extension View {
    func pkFont(_ type: PKType) -> some View { font(type.font) }
}

extension Text {
    /// Keeps `Text` so styled pieces can still be joined with `+`.
    func pkFont(_ type: PKType) -> Text { font(type.font) }
}

// MARK: - Spacing and shape

enum PKSpace {
    /// 4 pt: segment track padding, icon–label gap in pills (board 3 px).
    static let xxs: CGFloat = 4
    /// 8 pt: between chips, rows in a panel, icon–label gap in buttons (board 5–6 px).
    static let xs: CGFloat = 8
    /// 12 pt: between buttons and panel blocks (board 7–9 px).
    static let s: CGFloat = 12
    /// 16 pt: panel padding and the screen's side gutter (board 10–12 px).
    static let m: CGFloat = 16
    /// 24 pt: between sections, panel bottom inset (board 14–18 px).
    static let l: CGFloat = 24
    /// 32 pt: above the hero, big empty states (board 22–26 px).
    static let xl: CGFloat = 32
}

enum PKRadius {
    /// Sheet shots, small thumbnails (board 6–8 px).
    static let xs: CGFloat = 8
    /// Tool tiles, fields, small cards (board 10–12 px).
    static let s: CGFloat = 14
    /// Canvas, theme cards, thumbnails (board 14–16 px).
    static let m: CGFloat = 20
    /// Glass panels, mode buttons, option cards, modals (board 20–22 px).
    static let l: CGFloat = 28
    /// Buttons, pills, chips, segments.
    static let pill: CGFloat = 999
}

enum PKShadow {
    /// The printed sheet and postcard (board `0 10px 24px rgba(0,0,0,.2)`).
    static let sheet = (color: Color.black.opacity(0.2), radius: CGFloat(12), y: CGFloat(5))
    /// A sticker or chip lifted over a photo (board `0 4px 10px rgba(0,0,0,.25)`).
    static let lift = (color: Color.black.opacity(0.25), radius: CGFloat(5), y: CGFloat(2))
}

// MARK: - Backgrounds

extension View {
    /// Every sheet and full-screen cover: the theme (background, ink, tint, environment) over the whole
    /// presentation, so no sheet ever shows the system's white, grouped grey or black.
    func pkSheet(_ theme: ThemePack) -> some View {
        themed(theme).presentationBackground { ThemeBackdrop().environment(\.themePack, theme) }
    }

    /// Popovers: the theme behind them without stretching them to full size.
    func pkPopover(_ theme: ThemePack) -> some View {
        environment(\.themePack, theme)
            .foregroundStyle(theme.ink)
            .tint(theme.pop)
            .presentationBackground { ThemeBackdrop().environment(\.themePack, theme) }
    }

    /// Inside every NavigationStack (which otherwise paints the system background over everything behind it):
    /// the theme's backdrop edge to edge, with Form and List backgrounds hidden.
    func pkBackdrop() -> some View { modifier(PKBackdrop()) }
}

private struct PKBackdrop: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ThemeBackdrop() }
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Surfaces

extension View {
    /// A glass surface (board `.gl`): Liquid Glass on iOS 26, the Metal panel before, the theme's solid colour under
    /// Reduce Transparency and Increase Contrast.
    func pkGlass(_ radius: CGFloat = PKRadius.l, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(StudioPanel(cornerRadius: radius, tint: tint, interactive: interactive))
    }

    /// A padded glass panel (board `.gl.pad`).
    func pkPanel(padding: CGFloat = PKSpace.m, radius: CGFloat = PKRadius.l) -> some View {
        self.padding(padding).pkGlass(radius)
    }

    /// A text field's box (board `.field`).
    func pkField() -> some View { modifier(PKFieldBox()) }

    /// A chip (board `.pill`): soft when unselected, the theme's pop (or `accent`) when selected.
    func pkChip(selected: Bool = false, accent: Color? = nil) -> some View {
        modifier(PKChipBox(selected: selected, accent: accent))
    }

    /// Secondary ink for captions and hints (board `.mini`).
    func pkSecondaryInk() -> some View { modifier(PKSecondaryInk()) }
}

private struct PKFieldBox: ViewModifier {
    @Environment(\.themePack) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: PKRadius.s, style: .continuous)
        content
            .pkFont(.body)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, PKSpace.s).padding(.vertical, 10)
            .background(theme.field, in: shape)
            .overlay(shape.strokeBorder(theme.chipSoft, lineWidth: 1))
    }
}

private struct PKChipBox: ViewModifier {
    @Environment(\.themePack) private var theme
    let selected: Bool
    let accent: Color?

    func body(content: Content) -> some View {
        content
            .pkFont(.label)
            .lineLimit(1)
            .padding(.horizontal, PKSpace.s).padding(.vertical, 6)
            .frame(minHeight: 32)
            .foregroundStyle(selected ? Color.white : theme.ink)
            .background(selected ? (accent ?? theme.pop) : theme.chipSoft, in: Capsule())
            .contentShape(Capsule())
    }
}

private struct PKSecondaryInk: ViewModifier {
    @Environment(\.themePack) private var theme
    func body(content: Content) -> some View { content.foregroundStyle(theme.ink2) }
}

// MARK: - Buttons

/// Every button (board `.btn`): an icon before a word, never an icon alone. `.controlSize(.small)` gives the compact
/// pill used at the top of screens (board `.gl.pill`).
struct PKButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, destructive }

    var kind: Kind
    var radius: CGFloat

    init(_ kind: Kind, radius: CGFloat = PKRadius.pill) {
        self.kind = kind
        self.radius = radius
    }

    func makeBody(configuration: Configuration) -> some View {
        PKButtonBody(configuration: configuration, kind: kind, radius: radius)
    }
}

extension ButtonStyle where Self == PKButtonStyle {
    static var pkPrimary: PKButtonStyle { PKButtonStyle(.primary) }
    static var pkSecondary: PKButtonStyle { PKButtonStyle(.secondary) }
    static var pkQuiet: PKButtonStyle { PKButtonStyle(.quiet) }
    static var pkDestructive: PKButtonStyle { PKButtonStyle(.destructive) }
}

/// The view behind `PKButtonStyle` (a View, so it reads the environment safely).
struct PKButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PKButtonStyle.Kind
    let radius: CGFloat
    @Environment(\.themePack) private var theme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    private var compact: Bool { controlSize == .small || controlSize == .mini }

    private var ink: Color {
        switch kind {
        case .primary, .destructive: .white
        case .quiet: theme.pop
        case .secondary: configuration.role == .destructive ? theme.danger : theme.ink
        }
    }

    var body: some View {
        let label = configuration.label
            .pkFont(compact || kind == .quiet ? .label : .button)
            .labelStyle(PKLabelStyle())
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .padding(.horizontal, kind == .quiet ? PKSpace.xxs : (compact ? PKSpace.s : 20))
            .padding(.vertical, compact ? 6 : PKSpace.s)
            .frame(minHeight: kind == .quiet ? 32 : (compact ? 36 : 48))
        surface(label)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : (isEnabled ? 1 : 0.45))
    }

    @ViewBuilder private func surface<V: View>(_ content: V) -> some View {
        switch kind {
        case .primary: content.pkGlass(radius, tint: theme.pop, interactive: true)
        case .secondary: content.pkGlass(radius, interactive: true)
        case .destructive: content.pkGlass(radius, tint: theme.danger, interactive: true)
        case .quiet: content
        }
    }
}

/// Icon before the word with the board's 6 px (8 pt) gap.
struct PKLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: PKSpace.xs) {
            configuration.icon
            configuration.title
        }
    }
}

/// Icon over the word, for tool tiles.
struct PKStackedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 2) {
            configuration.icon.font(PKType.sectionTitle.font)
            configuration.title.lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// A board glyph used as an icon (the boards draw text glyphs and emoji, not SF Symbols): it takes the label's font
/// and colour like the boards' glyphs do, and VoiceOver reads only the word beside it.
struct PKGlyph: View {
    let glyph: String

    init(_ glyph: String) { self.glyph = glyph }

    var body: some View { Text(verbatim: glyph).accessibilityHidden(true) }
}

extension Label where Title == Text, Icon == PKGlyph {
    /// A word with the board's glyph before it: `Label("pk.album", glyph: "🖼")`.
    init(_ titleKey: LocalizedStringKey, glyph: String) {
        self.init { Text(titleKey) } icon: { PKGlyph(glyph) }
    }
}

/// A button with its word and optional icon, in one call.
struct PKButton: View {
    let title: LocalizedStringKey
    var systemImage: String?
    var kind: PKButtonStyle.Kind = .primary
    var fill = false
    let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String? = nil, kind: PKButtonStyle.Kind = .primary, fill: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.kind = kind
        self.fill = fill
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
            }
            .frame(maxWidth: fill ? .infinity : nil)
        }
        .buttonStyle(PKButtonStyle(kind))
    }
}

/// A chip as a button (board `.pill` controls): soft when off, pop when on.
struct PKChipStyle: ButtonStyle {
    var selected: Bool
    var accent: Color?

    init(selected: Bool, accent: Color? = nil) {
        self.selected = selected
        self.accent = accent
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(PKLabelStyle())
            .pkChip(selected: selected, accent: accent)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A rakugaki tool tile (board `.tool`): icon over its word, pop when chosen.
struct PKToolTileStyle: ButtonStyle {
    var selected: Bool

    init(selected: Bool) { self.selected = selected }

    func makeBody(configuration: Configuration) -> some View {
        PKToolTileBody(configuration: configuration, selected: selected)
    }
}

private struct PKToolTileBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    @Environment(\.themePack) private var theme

    var body: some View {
        configuration.label
            .labelStyle(PKStackedLabelStyle())
            .pkFont(.micro)
            .foregroundStyle(selected ? Color.white : theme.ink)
            .frame(minWidth: 50, minHeight: 44)
            .padding(.horizontal, PKSpace.xxs).padding(.vertical, PKSpace.xxs)
            .background(selected ? theme.pop : Color.clear, in: RoundedRectangle(cornerRadius: PKRadius.s, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: PKRadius.s, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

// MARK: - Segmented pills

/// Segmented pills (board `.seg-in`): a soft track with the chosen segment in pop. Becomes a stacked list at the
/// largest text sizes.
struct PKSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: LocalizedStringKey)]
    @Environment(\.themePack) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    init(selection: Binding<Value>, options: [(value: Value, title: LocalizedStringKey)]) {
        self._selection = selection
        self.options = options
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: PKSpace.xxs)) : AnyLayout(HStackLayout(spacing: 3))
        layout {
            ForEach(options.indices, id: \.self) { k in
                let option = options[k]
                let on = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .pkFont(.label)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .foregroundStyle(on ? Color.white : theme.ink)
                        .background(on ? theme.pop : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(PKSpace.xxs)
        .background(theme.chipSoft, in: RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? PKRadius.m : PKRadius.pill, style: .continuous))
    }
}

/// Themes the system segmented control the same way, for screens that keep a `Picker` (applied by `themed(_:)`).
@MainActor
enum PKAppearance {
    static func apply(_ theme: ThemePack) {
        let segments = UISegmentedControl.appearance()
        segments.selectedSegmentTintColor = UIColor(theme.pop)
        segments.backgroundColor = UIColor(theme.chipSoft)
        let face = (PKFonts.available ? UIFont(name: PKFonts.bold, size: 14) : nil) ?? .systemFont(ofSize: 14, weight: .bold)
        let font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: face)
        segments.setTitleTextAttributes([.foregroundColor: UIColor(theme.ink), .font: font], for: .normal)
        segments.setTitleTextAttributes([.foregroundColor: UIColor.white, .font: font], for: .selected)

        // Navigation bars: transparent over the theme, titles in the theme's ink and the board faces.
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        let titleFace = (PKFonts.available ? UIFont(name: PKFonts.extraBold, size: 17) : nil) ?? .systemFont(ofSize: 17, weight: .heavy)
        let largeFace = (PKFonts.available ? UIFont(name: PKFonts.display, size: 30) : nil) ?? .systemFont(ofSize: 30, weight: .black)
        bar.titleTextAttributes = [.foregroundColor: UIColor(theme.ink),
                                   .font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: titleFace)]
        bar.largeTitleTextAttributes = [.foregroundColor: UIColor(theme.ink),
                                        .font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: largeFace)]
        let navigation = UINavigationBar.appearance()
        navigation.standardAppearance = bar
        navigation.scrollEdgeAppearance = bar
        navigation.compactAppearance = bar
        navigation.tintColor = UIColor(theme.pop)

        // The system accent (alerts, confirmation dialogs, menus, share sheets, bar buttons) is the theme's pop,
        // never iOS blue.
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = UIColor(theme.pop)
        for scene in UIApplication.shared.connectedScenes {
            guard let windows = (scene as? UIWindowScene)?.windows else { continue }
            for window in windows { window.tintColor = UIColor(theme.pop) }
        }
    }
}

// MARK: - Headers and labels

/// The top of a screen (boards: Choose a mode, First launch, Theme, Start a booth): optional Pino beside a centred
/// display title, pop-lettered on the hero screens, plain ink elsewhere.
struct PKScreenHeader: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var pino: Pino.Pose?
    var pop = false

    init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, pino: Pino.Pose? = nil, pop: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.pino = pino
        self.pop = pop
    }

    var body: some View {
        VStack(spacing: PKSpace.xxs) {
            HStack(spacing: PKSpace.xs) {
                if let pino { Pino(pose: pino, size: pop ? 64 : 48) }
                Group {
                    if pop { Text(title).popLettering(44) } else { Text(title).pkFont(.title) }
                }
                .lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            }
            if let subtitle { Text(subtitle).pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The top row of a sheet or panel (board: "Solo settings · Remembers your last choice"): title, optional note,
/// optional close word.
struct PKSheetHeader: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    var closeTitle: LocalizedStringKey?
    var close: (() -> Void)?

    init(_ title: LocalizedStringKey, note: LocalizedStringKey? = nil, closeTitle: LocalizedStringKey? = nil,
         close: (() -> Void)? = nil) {
        self.title = title
        self.note = note
        self.closeTitle = closeTitle
        self.close = close
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PKSpace.xs) {
            Text(title).pkFont(.sectionTitle).accessibilityAddTraits(.isHeader)
            Spacer(minLength: PKSpace.xs)
            if let note { Text(note).pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.trailing) }
            if let close, let closeTitle { Button(closeTitle, action: close).buttonStyle(.pkQuiet) }
        }
    }
}

/// The small label above a control (board `.mini` above Beauty, Your name, Countdown).
struct PKSectionLabel: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title).pkFont(.caption).pkSecondaryInk()
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A settings or roster row (board `setRow`): icon, word, value or control on the right, soft divider below.
struct PKRow<Trailing: View>: View {
    let title: LocalizedStringKey
    var systemImage: String?
    var divider = true
    let trailing: Trailing
    @Environment(\.themePack) private var theme

    init(_ title: LocalizedStringKey, systemImage: String? = nil, divider: Bool = true, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.systemImage = systemImage
        self.divider = divider
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: PKSpace.xs) {
            if let systemImage { Image(systemName: systemImage).frame(width: 24).accessibilityHidden(true) }
            Text(title).pkFont(.bodyStrong)
            Spacer(minLength: PKSpace.xs)
            trailing.pkFont(.caption).pkSecondaryInk()
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { if divider { Rectangle().fill(theme.chipSoft).frame(height: 1) } }
    }
}

extension PKRow where Trailing == Text {
    init(_ title: LocalizedStringKey, systemImage: String? = nil, value: LocalizedStringKey, divider: Bool = true) {
        self.init(title, systemImage: systemImage, divider: divider) { Text(value) }
    }
}

extension PKRow where Trailing == EmptyView {
    init(_ title: LocalizedStringKey, systemImage: String? = nil, divider: Bool = true) {
        self.init(title, systemImage: systemImage, divider: divider) { EmptyView() }
    }
}

/// A labelled slider (board Beauty fine-tune: label · track · value).
struct PKSliderRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var shown: (Double) -> String

    init(_ title: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>,
         shown: @escaping (Double) -> String = { String(Int(($0 * 100).rounded())) }) {
        self.title = title
        self._value = value
        self.range = range
        self.shown = shown
    }

    var body: some View {
        HStack(spacing: PKSpace.xs) {
            Text(title).pkFont(.label).frame(minWidth: 88, alignment: .leading)
            Slider(value: $value, in: range) { Text(title) }
            Text(verbatim: shown(value)).pkFont(.label).monospacedDigit().frame(minWidth: 32, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

/// A toast or banner at the top of a screen (board: Everyone's in!, Hana's connection is slow).
struct PKBanner: View {
    let text: LocalizedStringKey
    var systemImage: String?

    init(_ text: LocalizedStringKey, systemImage: String? = nil) {
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: PKSpace.xs) {
            if let systemImage { Image(systemName: systemImage).font(PKType.headline.font).accessibilityHidden(true) }
            Text(text).pkFont(.bodyStrong).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
        .pkGlass(PKRadius.l)
        .accessibilityElement(children: .combine)
    }
}

/// A numbered step (board: the pop circle with a number).
struct PKStep: View {
    let number: Int
    let text: LocalizedStringKey
    @Environment(\.themePack) private var theme

    init(_ number: Int, _ text: LocalizedStringKey) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PKSpace.xs) {
            Text(verbatim: "\(number)").pkFont(.micro).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(theme.pop, in: Circle())
            Text(text).pkFont(.bodyStrong).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lays children side by side at fixed width ratios (board `row2`: secondary 1 : primary 1.3).
struct PKSplitRow: Layout {
    var weights: [CGFloat] = [1, 1.3]
    var spacing: CGFloat = PKSpace.s

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let widths = columns(width, count: subviews.count)
        var height: CGFloat = 0
        for (k, view) in subviews.enumerated() {
            height = max(height, view.sizeThatFits(ProposedViewSize(width: widths[k], height: proposal.height)).height)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = columns(bounds.width, count: subviews.count)
        var x = bounds.minX
        for (k, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                       proposal: ProposedViewSize(width: widths[k], height: bounds.height))
            x += widths[k] + spacing
        }
    }

    private func columns(_ total: CGFloat, count: Int) -> [CGFloat] {
        guard count > 0 else { return [] }
        let w = (0..<count).map { $0 < weights.count ? weights[$0] : 1 }
        let free = max(0, total - spacing * CGFloat(count - 1))
        let sum = w.reduce(0, +)
        return w.map { free * $0 / sum }
    }
}
