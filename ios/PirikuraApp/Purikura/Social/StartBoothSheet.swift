import SwiftUI

/// Start a booth: choose a style (boards "Start a booth: choose a style"). Live together right now with voice, or
/// Take turns as a pass-around booth or a relay, which stays open 7 days.
struct StartBoothSheet: View {
    enum Style { case live, pass, relay }

    let choose: (Style) -> Void
    let close: () -> Void
    @Environment(\.themePack) private var theme

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ThemeDecor(pack: theme, opacity: 0.45).ignoresSafeArea().accessibilityHidden(true)
            VStack(spacing: PKSpace.s) {
                HStack {
                    Spacer()
                    Button(action: close) { Label("pk.close", glyph: "✕") }
                        .buttonStyle(.pkSecondary)
                        .controlSize(.small)
                }
                Text("pk.startBooth").pkFont(.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                option("🎙", "pk.start.live", "pk.start.liveSub", prominent: true, id: "start.live") { choose(.live) }
                option("🔁", "pk.start.pass", "pk.start.passSub", prominent: false, id: "start.pass") { choose(.pass) }
                option("🏃", "pk.start.relay", "pk.start.relaySub", prominent: false, id: "start.relay") { choose(.relay) }
                Text("pk.start.note").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center).padding(.top, PKSpace.xxs)
                Spacer(minLength: 0)
            }
            .padding(PKSpace.m)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
        }
    }

    private func option(_ icon: String, _ title: LocalizedStringKey, _ sub: LocalizedStringKey, prominent: Bool, id: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: PKSpace.s) {
                Text(verbatim: icon).font(.system(size: 32)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).pkFont(.headline)
                    Text(sub).pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(PKSpace.m)
            .frame(maxWidth: .infinity, minHeight: 88)
            .pkGlass(PKRadius.l)
            .overlay(RoundedRectangle(cornerRadius: PKRadius.l).stroke(theme.pop, lineWidth: prominent ? 2 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }
}
