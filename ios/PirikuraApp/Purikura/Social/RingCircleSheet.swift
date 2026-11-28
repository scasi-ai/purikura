import PirikuraCore
import SwiftUI

/// Ring a circle to a live booth (boards "Ring a circle to a live booth"): pick one of my circles, see who's in it, and
/// ring them in one tap. Members get a notification and join with one tap; the code and QR still work for anyone else.
struct RingCircleSheet: View {
    let social: SocialModel
    let code: String?
    let close: () -> Void
    @Environment(\.themePack) private var theme
    @State private var chosen: CircleInfo?
    @State private var rang: Set<String> = []
    @State private var working = false

    var body: some View {
        NavigationStack { Group {
            VStack(alignment: .leading, spacing: PKSpace.s) {
                ScrollView {
                    VStack(spacing: PKSpace.xs) {
                        ForEach(social.circles) { circle in
                            Button { chosen = circle } label: { row(circle) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(chosen?.id == circle.id ? .isSelected : [])
                                .accessibilityIdentifier("ring.circle")
                        }
                        if social.circles.isEmpty {
                            Text("pk.person.noCircle").pkFont(.body).multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity).padding(.top, 40)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                // Board: one glass panel at the bottom: who's in the chosen circle, Ring them, and the note.
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    if let chosen {
                        let people = (social.circleMembers[chosen.id] ?? []).filter { SocialModel.normal($0.handle) != SocialModel.normal(social.myHandle) }
                        HStack(spacing: PKSpace.xxs) {
                            ForEach(people.prefix(8)) { AvatarBadge(social: social, card: $0, size: 36) }
                            if people.count > 8 { Text(verbatim: "+\(people.count - 8)").pkFont(.label).padding(.leading, PKSpace.xxs) }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: people.map(\.displayName).formatted(.list(type: .and))))
                        .task(id: chosen.id) { if social.circleMembers[chosen.id] == nil { _ = await social.members(chosen) } }
                    }
                    Button {
                        guard let chosen, let code else { return }
                        Task {
                            working = true
                            if await social.ring(chosen, code: code) { rang.insert(chosen.id) }
                            working = false
                        }
                    } label: {
                        Text(LocalizedStringKey(isRung ? "pk.circles.rang" : "pk.ring.button"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pkPrimary)
                    .disabled(chosen == nil || code == nil || working || isRung)
                    .accessibilityIdentifier("ring.go")
                    Text("pk.ring.note").pkFont(.caption).pkSecondaryInk().fixedSize(horizontal: false, vertical: true)
                    if let problem = social.problem { Text(problem).pkFont(.caption) }
                }
                .pkPanel()
            }
            .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.m).padding(.top, PKSpace.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("pk.circles.ring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close", action: close) } }
            .task {
                await social.refresh()
                if chosen == nil { chosen = social.circles.first }
                await social.loadActivity()
            }
        }.pkBackdrop() }
    }

    private var isRung: Bool { chosen.map { rang.contains($0.id) } ?? false }

    private func row(_ circle: CircleInfo) -> some View {
        // Board: emoji, name, "N people" on the right; the chosen one ringed in pop.
        HStack(spacing: PKSpace.s) {
            Text(verbatim: circle.emoji).font(.system(size: 26))
            Text(verbatim: circle.title).pkFont(.bodyStrong)
            Spacer(minLength: 0)
            Text("pk.circles.members \(circle.members)").pkFont(.caption).pkSecondaryInk()
        }
        .pkPanel(padding: PKSpace.s)
        .overlay(RoundedRectangle(cornerRadius: PKRadius.l, style: .continuous).strokeBorder(theme.pop, lineWidth: chosen?.id == circle.id ? 2 : 0))
        .contentShape(Rectangle())
    }
}
