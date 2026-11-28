import SwiftUI

/// The purikura look for screens that are built from system forms and lists (claim username, Settings, My stickers,
/// the Make 3D flow): the theme's background over the whole viewport with its decorations faintly scattered, rows on
/// soft theme panels, and Pino at the top. Keeps every system control (pickers, toggles, text fields) working.
struct ThemeBackdrop: View {
    @Environment(\.themePack) private var theme
    var decor = 0.35

    var body: some View {
        ZStack {
            theme.background
            ThemeDecor(pack: theme, opacity: decor)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A form or list row on a soft theme panel (the StudioPanel look, as a row background).
private struct PanelRows: ViewModifier {
    @Environment(\.themePack) private var theme

    func body(content: Content) -> some View {
        content.listRowBackground(theme.chip.opacity(0.88))
            .font(PKType.body.font)
    }
}

/// Uses the theme chosen in Settings, for screens shown outside the themed purikura root (first-run claim).
private struct ThemedFromSettings: ViewModifier {
    @AppStorage("pk.theme") private var themeRaw = ThemePack.kawaii.rawValue

    func body(content: Content) -> some View {
        content.themed(ThemePack(rawValue: themeRaw) ?? .kawaii)
    }
}

extension View {
    /// A form or list over the full-viewport theme background.
    func purikuraForm() -> some View {
        scrollContentBackground(.hidden).background { ThemeBackdrop() }
    }

    /// Rows of a section on soft theme panels.
    func panelRows() -> some View { modifier(PanelRows()) }

    /// Applies the user's chosen theme to a screen.
    func themedFromSettings() -> some View { modifier(ThemedFromSettings()) }
}

/// Pino and a big pop-lettered title, for the top of a themed screen.
struct PinoHeader: View {
    var pose: Pino.Pose = .wave
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?

    var body: some View {
        HStack(spacing: PKSpace.s) {
            Pino(pose: pose, size: 64)
            // Boards (Settings, My stickers): a plain display-face title in the theme's ink.
            VStack(alignment: .leading, spacing: PKSpace.xxs) {
                Text(title).pkFont(.title).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).pkFont(.caption).pkSecondaryInk() }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, PKSpace.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// The header as a clear form section (so it sits on the backdrop, not on a panel).
struct PinoHeaderSection: View {
    var pose: Pino.Pose = .wave
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?

    var body: some View {
        Section {
            PinoHeader(pose: pose, title: title, subtitle: subtitle)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
    }
}
