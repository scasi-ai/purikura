import PirikuraCore
import SwiftUI

/// App settings (boards "Settings"): the title top-left, then one list of board `setRow` rows on a glass panel in the
/// board's order: username, name, recovery code, default beauty and theme (and the shoot defaults), sounds, haptics,
/// microphone, privacy, licences, and delete all data.
struct PurikuraSettingsView: View {
    let profile: ProfileModel
    let album: AlbumStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.themePack) private var theme
    @AppStorage("pk.musicOn") private var musicOn = true
    @AppStorage("pk.haptics") private var haptics = true
    @AppStorage("pk.theme") private var themeRaw = ThemePack.kawaii.rawValue
    @State private var confirmDelete = false
    @AppStorage("pk.solo.countdown") private var countdown = 3
    @AppStorage("pk.solo.shots") private var shots = 6
    @AppStorage("pk.solo.shutter") private var shutter = "auto"
    @AppStorage("pk.solo.rakugaki") private var rakugaki = 120

    var body: some View {
        NavigationStack { Group {
            ScrollView {
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    // Owner rule: Pino on every screen (top right, clear of the board layout).
                    HStack { Spacer(minLength: 0); Pino(pose: .peace, size: 56) }
                    VStack(spacing: 0) {
                        SettingsSetRow("@", "pk.settings.username") { Text(verbatim: profile.handle.isEmpty ? "—" : "@\(profile.handle)") }
                        SettingsSetRow("🙂", "pk.settings.name") { Text(verbatim: profile.displayName) }
                        // Recovery code row (boards 3·9 Settings): make one, shown once.
                        if let code = profile.recoveryCode {
                            SettingsSetRow("🔑", "pk.settings.recovery") {
                                Text(verbatim: code).font(PKType.code(.body)).textSelection(.enabled)
                            }
                            Text("pk.settings.recoveryOnce").pkFont(.caption).pkSecondaryInk()
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, PKSpace.xs)
                        } else {
                            SettingsSetRow("🔑", "pk.settings.recovery") {
                                Button(LocalizedStringKey(profile.saved?.profile.hasRecoveryCode == true ? "pk.settings.recoveryNew" : "pk.settings.recoveryMake")) {
                                    Task { await profile.makeRecoveryCode() }
                                }
                                .buttonStyle(.pkQuiet)
                                .disabled(profile.busy)
                            }
                        }
                        SettingsSetRow("✨", "pk.settings.defaultBeauty") {
                            Picker(selection: Binding(get: { BeautySettings.load().level }, set: { level in
                                var b = BeautySettings.load(); b.level = level; b.save()
                            })) {
                                ForEach(BeautySettings.Level.allCases) { Text(LocalizedStringKey("pk.beauty." + $0.rawValue)).tag($0) }
                            } label: { Text("pk.settings.defaultBeauty") }
                            .pickerStyle(.menu).labelsHidden()
                        }
                        SettingsSetRow("🎨", "pk.settings.defaultTheme") {
                            Picker(selection: $themeRaw) {
                                ForEach(ThemePack.allCases) { Text($0.title).tag($0.rawValue) }
                            } label: { Text("pk.settings.defaultTheme") }
                            .pickerStyle(.menu).labelsHidden()
                        }
                        SettingsSetRow("♪", "pk.settings.sounds") {
                            Toggle(isOn: $musicOn) { Text("pk.settings.sounds") }.labelsHidden()
                        }
                        SettingsSetRow("📳", "pk.settings.haptics") {
                            Toggle(isOn: $haptics) { Text("pk.settings.haptics") }.labelsHidden()
                        }
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } label: { SettingsSetRow("🎙", "pk.settings.microphone") { Text(verbatim: "›") } }
                        .buttonStyle(.plain)
                        NavigationLink { PrivacyExplainer() } label: { SettingsSetRow("🔒", "pk.settings.privacy") { Text(verbatim: "›") } }
                            .buttonStyle(.plain)
                        NavigationLink { LicencesView() } label: { SettingsSetRow("📄", "pk.settings.licences") { Text(verbatim: "›") } }
                            .buttonStyle(.plain)
                        Button(role: .destructive) { confirmDelete = true } label: {
                            SettingsSetRow("🗑", "pk.settings.deleteAll", divider: false) { Text(verbatim: "›") }
                                .foregroundStyle(theme.danger)
                        }
                        .buttonStyle(.plain)
                    }
                    .pkPanel(padding: PKSpace.m)
                    Text("pk.settings.soundsFooter").pkFont(.caption).pkSecondaryInk().padding(.horizontal, PKSpace.xxs)

                    // Not on the board's list: the Solo shoot defaults, as rows of the same kind.
                    PKSectionLabel("pk.shootSettings").padding(.top, PKSpace.s).padding(.horizontal, PKSpace.xxs)
                    VStack(spacing: 0) {
                        SettingsSetRow("⏱", "pk.countdown") {
                            Picker("pk.countdown", selection: $countdown) { ForEach(BoothSettings.countdowns, id: \.self) { Text(verbatim: "\($0) s").tag($0) } }
                                .pickerStyle(.menu).labelsHidden()
                        }
                        SettingsSetRow("📸", "pk.shots") {
                            Picker("pk.shots", selection: $shots) { ForEach(Array(BoothSettings.shotCounts), id: \.self) { Text(verbatim: "\($0)").tag($0) } }
                                .pickerStyle(.menu).labelsHidden()
                        }
                        SettingsSetRow("◉", "pk.shutter") {
                            Picker("pk.shutter", selection: $shutter) {
                                Text("pk.shutter.auto").tag("auto")
                                Text("pk.shutter.tap").tag("tap")
                                Text("pk.shutter.pose").tag("pose")
                                Text("pk.shutter.smile").tag("smile")
                            }
                            .pickerStyle(.menu).labelsHidden()
                        }
                        SettingsSetRow("✏︎", "pk.rakugakiTime", divider: false) {
                            Picker("pk.rakugakiTime", selection: $rakugaki) {
                                ForEach([90, 120, 180], id: \.self) { Text(verbatim: "\($0) s").tag($0) }
                                Text("pk.rakugaki.none").tag(0)
                            }
                            .pickerStyle(.menu).labelsHidden()
                        }
                    }
                    .pkPanel(padding: PKSpace.m)
                }
                .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.l)
            }
            // Board: the screen's title top-left in the display face (the large navigation title is drawn in it).
            .navigationTitle("pk.settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("pk.close") { dismiss() } } }
            .confirmationDialog("pk.settings.deleteAllTitle", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("pk.settings.deleteAllConfirm", role: .destructive) {
                    for entry in album.entries { album.delete(entry) }
                    Task { await profile.deleteEverything() }
                }
            } message: { Text("pk.settings.deleteAllBody") }
        }.pkBackdrop() }
    }
}

/// A board `setRow` with the board's glyph (PKRow takes SF Symbols only): glyph 20 px wide, the word, the value or
/// control on the right in secondary ink, a soft divider below.
private struct SettingsSetRow<Trailing: View>: View {
    let glyph: String
    let title: LocalizedStringKey
    var divider = true
    let trailing: Trailing
    @Environment(\.themePack) private var theme

    init(_ glyph: String, _ title: LocalizedStringKey, divider: Bool = true, @ViewBuilder trailing: () -> Trailing) {
        self.glyph = glyph
        self.title = title
        self.divider = divider
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: PKSpace.xs) {
            PKGlyph(glyph).pkFont(.bodyStrong).frame(width: 28)
            Text(title).pkFont(.bodyStrong).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PKSpace.xs)
            trailing.pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { if divider { Rectangle().fill(theme.chipSoft).frame(height: 1) } }
    }
}

/// What leaves the phone, in plain words (the owner's §9 rule): the title top-left like Settings, the promises as
/// rows on one glass panel.
struct PrivacyExplainer: View {
    @Environment(\.themePack) private var theme

    private let rows: [(String, LocalizedStringKey)] = [
        ("iphone", "pk.privacy.solo"),
        ("video", "pk.privacy.live"),
        ("mic", "pk.privacy.voice"),
        ("server.rack", "pk.privacy.server"),
        ("lock", "pk.privacy.encrypted"),
    ]

    var body: some View {
        ScrollView {
            // Owner rule: Pino on every screen (top right, clear of the board layout).
            HStack { Spacer(minLength: 0); Pino(pose: .heart, size: 56) }
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { k in
                    HStack(alignment: .firstTextBaseline, spacing: PKSpace.xs) {
                        privacyIcon(k).frame(width: 28).foregroundStyle(theme.pop)
                        Text(rows[k].1).pkFont(.body).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, PKSpace.s)
                    .overlay(alignment: .bottom) { if k < rows.count - 1 { Rectangle().fill(theme.chipSoft).frame(height: 1) } }
                    .accessibilityElement(children: .combine)
                }
            }
            .pkPanel()
            .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.l)
        }
        .navigationTitle("pk.settings.privacy")
        .navigationBarTitleDisplayMode(.large)
    }

    /// The same marks as before: SF Symbols for the phone, video and server, board glyphs for voice and encryption.
    @ViewBuilder private func privacyIcon(_ k: Int) -> some View {
        switch rows[k].0 {
        case "mic": PKGlyph("🎙")
        case "lock": PKGlyph("🔒")
        default: Image(systemName: rows[k].0).accessibilityHidden(true)
        }
    }
}

/// Every asset's licence (§10; boards "Licences and credits"): the title top-left, `setRow` rows with each asset's
/// glyph and licence on the right, the full list, and the note under them.
struct LicencesView: View {
    private let rows: [(String, LocalizedStringKey, LocalizedStringKey)] = [
        ("🐦", "pk.licence.piri", "pk.licence.original"),
        ("✨", "pk.licence.stickers", "pk.licence.original"),
        ("⬡", "pk.licence.models", "pk.licence.original"),
        ("🎵", "pk.licence.sounds", "pk.licence.soundsMixed"),
        ("🕺", "pk.licence.poses", "pk.licence.original"),
        ("🎨", "pk.licence.themes", "pk.licence.original"),
        ("😀", "pk.licence.emoji", "pk.licence.apple"),
        ("🔤", "pk.licence.fonts", "pk.licence.fontsMixed"),
        ("📞", "pk.licence.webrtc", "pk.licence.bsd"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PKSpace.s) {
                // Owner rule: Pino on every screen (top right, clear of the board layout).
                HStack { Spacer(minLength: 0); Pino(pose: .peace, size: 56) }
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { k in
                        SettingsSetRow(rows[k].0, rows[k].1) { Text(rows[k].2) }
                            .accessibilityElement(children: .combine)
                    }
                    NavigationLink { LicenceListView() } label: {
                        SettingsSetRow("📄", "pk.licence.fullList", divider: false) { Text(verbatim: "›") }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("licences.fullList")
                }
                .pkPanel()
                Text("pk.licence.detail").pkFont(.caption).pkSecondaryInk().padding(.horizontal, PKSpace.xxs)
            }
            .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.l)
        }
        .navigationTitle("pk.settings.licences")
        .navigationBarTitleDisplayMode(.large)
    }
}

/// The full list: every pack and asset group, what it is, and its licence (§10).
struct LicenceListView: View {
    private struct Entry {
        let name: Text
        let detail: Text
        let licence: LocalizedStringKey
    }

    private var sections: [(LocalizedStringKey, [Entry])] {
        let original: LocalizedStringKey = "pk.licence.original"
        let apple: LocalizedStringKey = "pk.licence.apple"
        return [
            ("pk.licence.section.characters", [
                Entry(name: Text("pk.licence.piri"), detail: Text("pk.licence.pinoDetail"), licence: original),
                Entry(name: Text("pk.licence.animals3d"), detail: Text("pk.licence.animals3dDetail"), licence: original),
            ]),
            ("pk.licence.section.stickers", StickerArt.Pack.allCases.map { pack in
                Entry(name: Text(LocalizedStringKey("pk.stickers.sub." + pack.rawValue)),
                      detail: Text("pk.licence.packCount \(pack.keys.count)"), licence: original)
            } + [
                Entry(name: Text("pk.licence.words"), detail: Text("pk.licence.wordsDetail"), licence: original),
                Entry(name: Text("pk.licence.frames"), detail: Text("pk.licence.designCount \(FrameArt.Kind.allCases.count)"), licence: original),
            ]),
            ("pk.licence.section.threeD", [
                Entry(name: Text("pk.licence.threeDPack"), detail: Text("pk.licence.threeDPackDetail"), licence: original),
                Entry(name: Text("pk.licence.food"), detail: Text("pk.licence.foodDetail"), licence: original),
                Entry(name: Text("pk.licence.puffy"), detail: Text("pk.licence.puffyDetail"), licence: "pk.licence.yours"),
                Entry(name: Text("pk.licence.scans"), detail: Text("pk.licence.scansDetail"), licence: "pk.licence.yours"),
            ]),
            ("pk.licence.section.looks", [
                Entry(name: Text("pk.licence.themes"), detail: Text("pk.licence.themesDetail \(ThemePack.allCases.count)"), licence: original),
                Entry(name: Text("pk.licence.worlds"), detail: Text("pk.licence.designCount \(WorldScene.allCases.count)"), licence: original),
                Entry(name: Text("pk.licence.poses"), detail: Text("pk.licence.posesDetail"), licence: original),
                Entry(name: Text("pk.licence.filters"), detail: Text("pk.licence.filtersDetail"), licence: "pk.licence.onPhone"),
            ]),
            ("pk.licence.section.system", [
                Entry(name: Text("pk.licence.emoji"), detail: Text("pk.licence.emojiDetail"), licence: apple),
                Entry(name: Text("pk.licence.symbols"), detail: Text("pk.licence.symbolsDetail"), licence: "pk.licence.sfSymbols"),
                Entry(name: Text(verbatim: "Mochiy Pop One"), detail: Text("pk.licence.mochiyDetail"), licence: "pk.licence.ofl"),
                Entry(name: Text(verbatim: "M PLUS Rounded 1c"), detail: Text("pk.licence.mplusDetail"), licence: "pk.licence.ofl"),
                Entry(name: Text("pk.licence.fonts"), detail: Text("pk.licence.fontsDetail"), licence: "pk.licence.systemFont"),
                Entry(name: Text("pk.licence.tune"), detail: Text("pk.licence.tuneDetail"), licence: original),
                Entry(name: Text("pk.licence.systemSounds"), detail: Text("pk.licence.systemSoundsDetail"), licence: "pk.licence.system"),
                Entry(name: Text("pk.licence.voice"), detail: Text("pk.licence.voiceDetail"), licence: apple),
            ]),
            ("pk.licence.section.code", [
                Entry(name: Text("pk.licence.webrtc"), detail: Text("pk.licence.webrtcDetail"), licence: "pk.licence.bsd"),
            ]),
        ]
    }

    @Environment(\.themePack) private var theme

    var body: some View {
        let all = sections
        return List {
            ForEach(all.indices, id: \.self) { k in
                Section {
                    ForEach(all[k].1.indices, id: \.self) { j in
                        let entry = all[k].1[j]
                        HStack(alignment: .firstTextBaseline, spacing: PKSpace.s) {
                            VStack(alignment: .leading, spacing: 2) {
                                entry.name.pkFont(.bodyStrong)
                                entry.detail.pkFont(.caption)
                            }
                            Spacer(minLength: 6)
                            Text(entry.licence).pkFont(.micro).multilineTextAlignment(.trailing)
                                .padding(.horizontal, PKSpace.xs).padding(.vertical, PKSpace.xxs)
                                .background(theme.pop2.opacity(0.18), in: Capsule())
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: { Text(all[k].0) }
                .panelRows()
            }
        }
        .purikuraForm()
        .navigationTitle("pk.licence.fullList")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Theme picker (boards "Theme picker"): the title centred at the top in the display face, the packs as chips, big
/// swipeable previews of each pack's booth, and one glass panel at the bottom with the hint and Use this theme.
struct ThemePickerView: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var page: String = ThemePack.kawaii.rawValue

    var body: some View {
        NavigationStack { Group {
            VStack(spacing: PKSpace.s) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: PKSpace.xs) {
                        ForEach(ThemePack.allCases) { pack in
                            Button { withAnimation { page = pack.rawValue } } label: {
                                Text(pack.title).pkFont(.label).padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs)
                                    .frame(minHeight: 32)
                                    .background(page == pack.rawValue ? pack.pop : pack.chipSoft, in: Capsule())
                                    .foregroundStyle(page == pack.rawValue ? .white : pack.ink)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(page == pack.rawValue ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, PKSpace.m)
                }
                // Big swipeable previews of each pack's booth (boards: cards 3:4, each in its own pack).
                TabView(selection: $page) {
                    ForEach(ThemePack.allCases) { pack in
                        ThemePreview(pack: pack).padding(.horizontal, PKSpace.l).tag(pack.rawValue)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .frame(maxHeight: .infinity)
                .layoutPriority(1)
                // Board: the hint in ink over the primary button, on one glass panel 12 px in from the edges.
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    Text("pk.theme.swipeHint").pkFont(.caption)
                    Button { selection = page; dismiss() } label: { Text("pk.theme.use").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("themes.use")
                }
                .pkPanel()
                .padding(.horizontal, PKSpace.m)
            }
            .padding(.bottom, PKSpace.m)
            .navigationTitle("pk.theme").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Board: "Theme" centred at the top in the display face.
                ToolbarItem(placement: .principal) {
                    Text("pk.theme").pkFont(.title).accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("pk.done") { dismiss() }.accessibilityIdentifier("themes.done")
                }
            }
            .onAppear { page = selection }
        }.pkBackdrop() }
    }
}

/// One theme's booth: its background and decorations, a sheet frame, Piri and two friends.
struct ThemePreview: View {
    let pack: ThemePack

    var body: some View {
        ZStack {
            pack.background
            ThemeDecor(pack: pack)
            VStack(spacing: PKSpace.s) {
                RoundedRectangle(cornerRadius: PKRadius.m).fill(.white.opacity(0.85))
                    .overlay {
                        HStack(alignment: .bottom, spacing: -10) {
                            Image(systemName: "person.fill").font(.system(size: 70))
                            Pino(pose: .peace, size: 80)
                            Image(systemName: "person.fill").font(.system(size: 60))
                        }
                        .foregroundStyle(pack.pop2.opacity(0.8))
                    }
                    .overlay(RoundedRectangle(cornerRadius: PKRadius.m).strokeBorder(pack.pop, lineWidth: 5))
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .padding(.horizontal, PKSpace.xl)
                Text(pack.title).popLettering(30).environment(\.themePack, pack)
            }
            .padding(.vertical, PKSpace.l)
        }
        .clipShape(RoundedRectangle(cornerRadius: PKRadius.l))
    }
}
