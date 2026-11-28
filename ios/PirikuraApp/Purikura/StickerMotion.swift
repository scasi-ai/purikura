import PirikuraCore
import SwiftUI
import UIKit

/// Animated stickers (boards 7.4c "▶︎ animated stickers"). A placed sticker keeps a motion id
/// (`RakugakiDocument.Item.motion`); the canvas plays it live, and exports draw a chosen moment (`ShotCanvas.time`).
/// Every motion loops in `StickerMotion.loop` seconds, so the animated sheet video loops cleanly.
enum StickerMotion: String, CaseIterable, Identifiable, Sendable {
    /// For anything: emoji, words, cut-outs, and pack stickers too.
    case bounce, wiggle, spin, pulse, float
    /// Pack stickers' own motions (and the frames' shimmer).
    case hose, squish, wobble, twinkle, bob, flutter, breathe
    /// Full-photo frames: a soft glow pulse that never moves the frame off the shot.
    case shimmer

    var id: String { rawValue }

    /// The motions offered for any sticker in the sheet's picker.
    static let generic: [StickerMotion] = [.bounce, .wiggle, .spin, .pulse, .float]

    /// One loop of every motion and part, in seconds.
    static let loop = 2.4

    /// Where the sticker is at one moment: offsets as a share of its size, stretch, and turn.
    struct Pose: Equatable, Sendable {
        var dx = 0.0
        var dy = 0.0
        var sx = 1.0
        var sy = 1.0
        var degrees = 0.0
        /// Squash and turn about the feet instead of the middle.
        var grounded = false
        var opacity = 1.0

        static let rest = Pose()
    }

    func pose(at time: Double) -> Pose {
        func phase(_ period: Double) -> Double {
            let u = time / period
            return u - u.rounded(.down)
        }
        let tau = 2 * Double.pi
        switch self {
        case .bounce:
            let h = sin(.pi * phase(0.8))
            let squash = pow(1 - h, 3) * 0.08
            return Pose(dy: -0.14 * h, sx: 1 + squash, sy: 1 - squash, grounded: true)
        case .wiggle:
            return Pose(degrees: 10 * sin(tau * phase(0.6)))
        case .spin:
            return Pose(degrees: 360 * phase(2.4))
        case .pulse:
            let s = 1 + 0.1 * pow(sin(.pi * phase(0.8)), 2)
            return Pose(sx: s, sy: s)
        case .float:
            let u = phase(2.4)
            return Pose(dy: -0.06 * sin(tau * u), degrees: 3 * sin(tau * u + 1))
        case .hose:
            let u = phase(0.6)
            let c = cos(tau * u)
            return Pose(dy: -0.07 * abs(sin(.pi * u)), sx: 1 + 0.08 * c, sy: 1 - 0.08 * c, grounded: true)
        case .squish:
            let c = sin(tau * phase(1.2))
            return Pose(sx: 1 + 0.08 * c, sy: 1 - 0.08 * c, grounded: true)
        case .wobble:
            return Pose(degrees: 8 * sin(tau * phase(1.2)), grounded: true)
        case .twinkle:
            let u = phase(1.2)
            let s = 1 + 0.12 * sin(tau * u)
            return Pose(sx: s, sy: s, degrees: 12 * sin(tau * u + 0.5))
        case .bob:
            let u = phase(1.2)
            return Pose(dy: -0.04 * abs(sin(tau * u)), degrees: 6 * sin(tau * u), grounded: true)
        case .flutter:
            let u = phase(1.2)
            return Pose(dy: -0.06 * sin(tau * u), degrees: 4 * sin(tau * u + 1))
        case .breathe:
            let c = sin(tau * phase(2.4))
            return Pose(sx: 1 + 0.045 * c, sy: 1 + 0.03 * c, grounded: true)
        case .shimmer:
            return Pose(opacity: 0.82 + 0.18 * cos(tau * phase(1.2)))
        }
    }

    /// Which drawn parts are on at `time` (see StickerArt's tags): a blink once a loop, quick wing flaps, an arm or
    /// leg swinging.
    static func parts(at time: Double) -> Set<String> {
        var on: Set<String> = []
        let u = time / loop - (time / loop).rounded(.down)
        if u > 0.94 { on.insert("blink") }
        if Int((time / 0.15).rounded(.down)) % 2 == 1 { on.insert("flap") }
        if Int((time / 0.3).rounded(.down)) % 2 == 1 { on.insert("alt") }
        return on
    }

    /// The floating overlay (notes, Zzz, steam): it drifts up and fades, every 1.2 s.
    static func fx(at time: Double) -> (dy: Double, opacity: Double) {
        let f = time / 1.2 - (time / 1.2).rounded(.down)
        return (-0.08 * f, 0.35 + 0.65 * sin(.pi * f))
    }

    /// A stable per-sticker head start, so a row of stickers doesn't move in lockstep.
    static func offset(_ id: UUID) -> Double { Double(id.uuid.0) / 255 * loop }

    /// What the sheet's motion picker means for a sticker: "auto" (the default: every sticker moves when placed) is a
    /// pack sticker's own motion, or `fallback` for anything else (emoji, words, bubbles, frames, cut-outs); "still" is
    /// none; anything else is that motion.
    static func choose(_ choice: String, art: String?, fallback: StickerMotion = .bounce) -> String? {
        switch choice {
        case "still": return nil
        case "auto":
            guard let art else { return fallback.rawValue }
            let parts = art.split(separator: "/")
            guard parts.count >= 2 else { return fallback.rawValue }
            return StickerArt.motions[String(parts[0]) + "/" + String(parts[1])] ?? fallback.rawValue
        default: return StickerMotion(rawValue: choice)?.rawValue
        }
    }
}

extension View {
    /// Plays a sticker's motion at `time` (nil = at rest). `side` is the sticker's drawn size in points.
    func stickerMotion(_ motion: String?, at time: Double?, side: CGFloat) -> some View {
        let pose = time.flatMap { t in motion.flatMap(StickerMotion.init(rawValue:))?.pose(at: t) } ?? .rest
        let anchor: UnitPoint = pose.grounded ? .bottom : .center
        return scaleEffect(x: pose.sx, y: pose.sy, anchor: anchor)
            .rotationEffect(.degrees(pose.degrees), anchor: anchor)
            .offset(x: pose.dx * side, y: pose.dy * side)
            .opacity(pose.opacity)
    }
}

extension StickerArt {
    /// One moment of a placed drawn sticker: the body with its parts set, and the floating fx overlay on its own.
    struct Frame {
        let base: UIImage
        let fx: UIImage?
    }

    @MainActor private static var frames: [String: UIImage] = [:]
    @MainActor private static var moving: [String: Bool] = [:]

    /// The parts of a placed drawn sticker at `time`, with the finish it was placed with. Nil when the art has no
    /// moving parts (the whole-sticker motion is enough) or isn't known.
    /// `art` is "pack/key/finish" (see `RakugakiDocument.Item.art`).
    @MainActor
    static func frame(_ art: String, at time: Double, theme: ThemePack) -> Frame? {
        let parts = art.split(separator: "/").map(String.init)
        guard parts.count >= 2, let pack = Pack(rawValue: parts[0]), let ops = pack.ops(parts[1]) else { return nil }
        let finish = parts.count > 2 ? StickerEffect(rawValue: parts[2]) ?? .none : .none
        let animated: Bool
        if let known = moving[art] {
            animated = known
        } else {
            animated = ops.contains { $0.hasPrefix("{") }
            moving[art] = animated
        }
        guard animated else { return nil }
        let used = Set(ops.compactMap { op -> String? in
            guard op.hasPrefix("{"), let close = op.firstIndex(of: "}") else { return nil }
            let tag = op[op.index(after: op.startIndex)..<close]
            return String(tag.hasPrefix("!") ? tag.dropFirst() : tag)
        })
        let active = StickerMotion.parts(at: time).intersection(used)
        let themeKey = pack.themed ? theme.rawValue : "any"
        func image(_ layer: Layer, _ name: String) -> UIImage? {
            let key = [art, themeKey, name].joined(separator: "|")
            if let hit = frames[key] { return hit }
            let data = render(ops, side: 480, pop: UIColor(theme.pop), pop2: UIColor(theme.pop2), active: active, layer: layer)
            guard var picture = UIImage(data: data) else { return nil }
            if finish != .none { picture = StickerEffects.render(picture, effect: finish) }
            frames[key] = picture
            return picture
        }
        guard let base = image(.base, active.sorted().joined(separator: "+")) else { return nil }
        return Frame(base: base, fx: used.contains("fx") ? image(.fx, "fx") : nil)
    }
}

/// The motion choice row in the sticker sheet: each pack sticker's own motion, still, or one for any sticker.
struct StickerMotionPicker: View {
    @Binding var selection: String
    @Environment(\.themePack) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PKSpace.xs) {
                // The boards mark moving stickers with ▶︎.
                PKGlyph("▶︎").pkFont(.label).foregroundStyle(theme.ink)
                ForEach(["auto", "still"] + StickerMotion.generic.map(\.rawValue), id: \.self) { key in
                    Button { selection = key } label: {
                        Text(LocalizedStringKey("pk.motion." + key)).pkChip(selected: selection == key, accent: theme.pop2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == key ? .isSelected : [])
                    .accessibilityIdentifier("stickers.motion." + key)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("pk.motion"))
    }
}
