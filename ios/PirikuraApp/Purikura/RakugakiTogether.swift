import PirikuraCore
import SwiftUI

// Decorating together (boards 7.4 "Rakugaki (group)", 7.4f "Two people, one sticker"): friends' named markers on
// the canvas, who is on which shot, and who is holding what.

extension ThemePack {
    /// Each person's colour, from the pack's own pop colours and then the boards' friend colours. The index is the
    /// person's place in the roster, so everyone sees the same colour on every phone.
    func person(_ index: Int) -> Color {
        let palette: [Color] = [pop, Color(hex: 0x6F7DFF), Color(hex: 0x16B39A), Color(hex: 0xFF9F1C), Color(hex: 0x9B5DE5), pop2]
        return palette[((index % palette.count) + palette.count) % palette.count]
    }
}

/// A friend's name in their colour, pointing at their finger (the boards' `.cursor`).
struct FriendMarker: View {
    let name: String
    let colour: Color
    var holding = false

    var body: some View {
        Text(verbatim: holding ? "✋ \(name)" : name)
            .pkFont(.micro)
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, PKSpace.xs).padding(.vertical, 2)
            .background(colour, in: UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 2,
                                                           bottomTrailingRadius: 8, topTrailingRadius: 8))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
            .fixedSize()
    }
}

/// Over the canvas: each friend's marker where their finger is on this shot, and "✋ Mei" on anything a friend holds.
struct FriendMarkers: View {
    let controller: SessionController
    let shot: Int
    @Environment(\.themePack) private var theme

    var body: some View {
        GeometryReader { box in
            let names = controller.names
            ZStack(alignment: .topLeading) {
                ForEach(controller.presence.people(on: shot), id: \.self) { person in
                    if let point = controller.presence.cursors[person]?.point {
                        FriendMarker(name: names[person] ?? "", colour: theme.person(controller.colourIndex(of: person)))
                            // The marker's corner sits on the finger, like a pointer.
                            .alignmentGuide(.leading) { _ in -point.x * box.size.width }
                            .alignmentGuide(.top) { d in d.height - point.y * box.size.height }
                            .animation(.linear(duration: 0.1), value: point)
                    }
                }
                ForEach(controller.items(on: shot)) { item in
                    if let holder = controller.holder(of: item.id) {
                        FriendMarker(name: names[holder] ?? "", colour: theme.person(controller.colourIndex(of: holder)), holding: true)
                            .alignmentGuide(.leading) { d in d.width / 2 - item.center.x * box.size.width }
                            .alignmentGuide(.top) { d in d.height / 2 - item.center.y * box.size.height }
                    }
                }
            }
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// "Hana on shot 4": the friend who moved last and where; tapping it goes to that shot.
struct FriendShotPill: View {
    let controller: SessionController
    let go: (Int) -> Void
    @Environment(\.themePack) private var theme

    var body: some View {
        if let latest = controller.presence.latest {
            let number = (controller.shotIndices.firstIndex(of: latest.shot) ?? latest.shot) + 1
            let name = controller.names[latest.person] ?? ""
            Button { go(latest.shot) } label: {
                HStack(spacing: PKSpace.xs) {
                    Circle().fill(theme.person(controller.colourIndex(of: latest.person))).frame(width: 9, height: 9)
                    Text("pk.onShot \(name) \(number)").lineLimit(1)
                }
                .pkFont(.label)
                .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs)
                .pkGlass(PKRadius.pill)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("rakugaki.friendShot")
        }
    }
}

/// The coloured dots on a shot thumbnail, one for each friend decorating it.
struct FriendDots: View {
    let controller: SessionController
    let shot: Int
    @Environment(\.themePack) private var theme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(controller.presence.people(on: shot).prefix(3), id: \.self) { person in
                Circle().fill(theme.person(controller.colourIndex(of: person)))
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            }
        }
        .padding(3)
        .allowsHitTesting(false)
    }
}
