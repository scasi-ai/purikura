import PirikuraCore
import SwiftUI

/// "⚙︎ Theme · Beauty" in the Solo shoot (boards "Solo settings (from the ⚙︎ chip)"). Solo skips the lobby and starts
/// with the last choices; this chip changes them, and Invite friends turns the session into a booth.
struct SoloSettingsChip: View {
    @Environment(\.themePack) private var theme
    let controller: SessionController
    @State private var open = false

    var body: some View {
        if !controller.isGroup {
            Button { open = true } label: {
                (Text(verbatim: "⚙︎ ") + Text("pk.theme") + Text(verbatim: " · ") + Text("pk.beauty"))
                    .pkFont(.label)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, 7)
                    .pkGlass(PKRadius.pill)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("pk.solo.settings"))
            .accessibilityIdentifier("shoot.soloSettings")
            .sheet(isPresented: $open) { Group {
                SoloSettingsSheet(controller: controller) {
                    open = false
                    // The booth opens once the sheet has gone.
                    Task { try? await Task.sleep(for: .milliseconds(350)); controller.inviteFriends?() }
                }
                .presentationDetents([.medium, .large])
            }.pkSheet(theme) }
        }
    }
}

struct SoloSettingsSheet: View {
    @Bindable var controller: SessionController
    let invite: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("pk.theme") private var themeRaw = ThemePack.kawaii.rawValue
    @AppStorage("pk.solo.name") private var name = ""
    @AppStorage("pk.solo.countdown") private var countdown = 3
    @AppStorage("pk.solo.shots") private var shots = 6
    @AppStorage("pk.solo.shutter") private var shutter = BoothSettings.Shutter.auto.rawValue
    /// 0 means no timer.
    @AppStorage("pk.solo.rakugaki") private var rakugaki = 120

    /// 90, 120 or 180 seconds, or no timer (Solo only).
    private var rakugakiOptions: [(value: Int, title: LocalizedStringKey)] {
        var options: [(value: Int, title: LocalizedStringKey)] = [90, 120, 180].map { (value: $0, title: LocalizedStringKey("\($0) s")) }
        options.append((value: 0, title: "pk.rakugaki.none"))
        return options
    }

    var body: some View {
        // Boards "Solo settings" (soloLobby) and "Shoot settings": a panel with its title and note, the beauty level
        // as pop segments, the name field; a second panel of segmented shoot settings; then ＋ Invite friends : Done.
        ScrollView {
            VStack(alignment: .leading, spacing: PKSpace.s) {
                HStack { Spacer(minLength: 0); Pino(pose: .peace, size: 56) }
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    PKSheetHeader("pk.solo.settings", note: "pk.solo.remembers")
                    PKSectionLabel("pk.theme")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: PKSpace.xs) {
                            ForEach(ThemePack.allCases) { pack in
                                Button { themeRaw = pack.rawValue } label: { Text(pack.title) }
                                    .buttonStyle(PKChipStyle(selected: themeRaw == pack.rawValue))
                                    .accessibilityAddTraits(themeRaw == pack.rawValue ? .isSelected : [])
                            }
                        }
                    }
                    PKSectionLabel("pk.beauty")
                    PKSegmented(selection: $controller.beauty.level,
                                options: BeautySettings.Level.allCases.map { (value: $0, title: LocalizedStringKey("pk.beauty." + $0.rawValue)) })
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(Text("pk.beauty"))
                    PKSectionLabel("pk.yourName")
                    TextField("pk.yourName", text: $name)
                        .textContentType(.nickname)
                        .submitLabel(.done)
                        .pkField()
                }
                .pkPanel()
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    PKSheetHeader("pk.shootSettings")
                    PKSectionLabel("pk.countdown")
                    PKSegmented(selection: $countdown, options: BoothSettings.countdowns.map { (value: $0, title: LocalizedStringKey("\($0) s")) })
                        .accessibilityElement(children: .contain).accessibilityLabel(Text("pk.countdown"))
                    PKSectionLabel("pk.shots")
                    PKSegmented(selection: $shots, options: Array(BoothSettings.shotCounts).map { (value: $0, title: LocalizedStringKey(String($0))) })
                        .accessibilityElement(children: .contain).accessibilityLabel(Text("pk.shots"))
                    PKSectionLabel("pk.shutter")
                    PKSegmented(selection: $shutter, options: BoothSettings.Shutter.allCases.map {
                        (value: $0.rawValue, title: LocalizedStringKey("pk.shutter." + $0.rawValue))
                    })
                        .accessibilityElement(children: .contain).accessibilityLabel(Text("pk.shutter"))
                    PKSectionLabel("pk.rakugakiTime")
                    PKSegmented(selection: $rakugaki, options: rakugakiOptions)
                        .accessibilityElement(children: .contain).accessibilityLabel(Text("pk.rakugakiTime"))
                    // The running shoot keeps its countdown and shot count; theme and beauty change now.
                    Text("pk.solo.nextShoot").pkFont(.caption).pkSecondaryInk()
                }
                .pkPanel()
                Text("pk.solo.inviteFriends.note").pkFont(.caption).pkSecondaryInk()
                PKSplitRow {
                    Button(action: invite) { Label("pk.solo.inviteFriends", glyph: "＋").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("solo.inviteFriends")
                    Button { dismiss() } label: { Text("pk.done").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary)
                }
            }
            .padding(PKSpace.m)
        }
        .pkBackdrop()
        .onChange(of: controller.beauty) { _, value in value.save(); controller.camera.beauty = value }
        .onChange(of: themeRaw) { _, raw in controller.theme = ThemePack(rawValue: raw) ?? controller.theme }
    }
}
