import PirikuraCore
import SwiftUI

/// One decorated shot: the photo, its background swap, and every decoration in z order. The same view draws the live
/// rakugaki canvas and, through ImageRenderer, the exported shots and sheets, so what you see is what's saved.
struct ShotCanvas: View {
    let photo: UIImage?
    let items: [RakugakiDocument.Item]
    let images: [String: UIImage]
    var selected: UUID?
    var names: [UUID: String] = [:]
    /// Sheets fill their slot (cropping the 3:4 shot); the editor shows the whole shot.
    var fill = false
    /// Animated stickers: the moment to draw (exports and the animated sheet video). nil draws them at rest.
    var time: Double? = nil
    /// Plays animated stickers on screen (rakugaki, the reveal); still under Reduce Motion.
    var live = false
    @Environment(\.themePack) private var theme

    static let aspect: CGFloat = 3.0 / 4.0

    var body: some View {
        GeometryReader { box in
            let size = box.size
            ZStack {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
                } else {
                    theme.background
                }
                // The photo's light, measured only when a 3D sticker asks to match it.
                let light = items.contains { $0.matchesLight == true } ? photo.flatMap(ShotLight.of) : nil
                ForEach(items) { item in
                    ItemView(item: item, size: size, images: images, names: names, theme: theme,
                             selected: item.id == selected && !item.isStroke, light: light, time: time, live: live)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .aspectRatio(Self.aspect, contentMode: fill ? .fill : .fit)
    }
}

extension RakugakiDocument.Item {
    var isStroke: Bool { if case .stroke = content { true } else { false } }
}

private struct ItemView: View {
    let item: RakugakiDocument.Item
    let size: CGSize
    let images: [String: UIImage]
    let names: [UUID: String]
    let theme: ThemePack
    var selected = false
    var light: ShotLight?
    var time: Double?
    var live = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if live, item.motion != nil || item.isAnimated3D, !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                content(at: context.date.timeIntervalSinceReferenceDate + StickerMotion.offset(item.id))
            }
        } else {
            content(at: time.map { $0 + StickerMotion.offset(item.id) })
        }
    }

    @ViewBuilder
    private func content(at time: Double?) -> some View {
        switch item.content {
        case .stroke(let pen, let colour, let width, let points):
            StrokeView(pen: pen, colour: Color(hex: colour), width: width, points: points, size: size)
                .allowsHitTesting(false)
        case .sticker(let glyph):
            placed(Text(verbatim: glyph).font(.system(size: size.width * 0.16)), side: size.width * 0.16, time: time)
        case .image(let ref):
            placed(picture(ref, time: time).frame(width: size.width * 0.3, height: size.width * 0.3), side: size.width * 0.3, time: time)
        case .text(let text, let style):
            placed(LetteringView(text: text, style: style, size: size.width * 0.08, theme: theme), side: size.width * 0.1, time: time)
        case .nameTag(let person):
            placed(Text(verbatim: names[person] ?? "")
                .font(.system(size: size.width * 0.045, weight: .heavy, design: .rounded))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(theme.chip, in: Capsule()).overlay(Capsule().strokeBorder(theme.pop, lineWidth: 2))
                .foregroundStyle(theme.ink))
        case .model3D(let ref):
            // Rendered at its on-screen size (scale included) so a big 3D sticker stays sharp.
            placed(ThreeDStickerView(ref: ref, orientation: item.orientation, light: item.matchesLight == true ? light : nil,
                                     side: size.width * 0.3, detail: item.scale, fallback: images[ThreeDRef.imageKey(ref)],
                                     frame: item.isAnimated3D ? time.map(ThreeDMotion.frame(at:)) : nil, motion: item.motion))
        }
    }

    /// An image sticker; a drawn pack sticker that is moving shows its moving parts (blink, wings, floating notes).
    @ViewBuilder
    private func picture(_ ref: String, time: Double?) -> some View {
        if let time, let art = item.art, item.motion != nil, let frame = StickerArt.frame(art, at: time, theme: theme) {
            let drift = StickerMotion.fx(at: time)
            ZStack {
                Image(uiImage: frame.base).resizable().scaledToFit()
                if let fx = frame.fx {
                    Image(uiImage: fx).resizable().scaledToFit()
                        .offset(y: drift.dy * size.width * 0.3)
                        .opacity(drift.opacity)
                }
            }
        } else if let image = images[ref] {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            Color.clear
        }
    }

    private func placed(_ view: some View, side: CGFloat = 0, time: Double? = nil) -> some View {
        view
            .stickerMotion(item.motion, at: time, side: side)
            .overlay { if selected { selection } }
            .scaleEffect(item.scale)
            .rotationEffect(.degrees(item.rotation))
            .position(x: item.center.x * size.width, y: item.center.y * size.height)
    }
}

extension ItemView {
    /// Selection frame with corner handles and a rotate knob (boards 7.4c "Place it"), around the object itself.
    var selection: some View {
        RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .foregroundStyle(.white).shadow(color: theme.pop, radius: 1)
            .padding(-6)
            .overlay(alignment: .topLeading) { handle.offset(x: -11, y: -11) }
            .overlay(alignment: .topTrailing) { handle.offset(x: 11, y: -11) }
            .overlay(alignment: .bottomLeading) { handle.offset(x: -11, y: 11) }
            .overlay(alignment: .bottomTrailing) { handle.offset(x: 11, y: 11) }
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white).frame(width: 20, height: 20).background(theme.pop, in: Circle())
                    Rectangle().fill(.white).frame(width: 1.5, height: 10)
                }
                .offset(y: -36)
            }
    }

    private var handle: some View {
        Circle().fill(.white).frame(width: 10, height: 10).overlay(Circle().strokeBorder(theme.pop, lineWidth: 2))
    }
}

/// Pens (§7.4): neon glows, glitter sparkles in a rainbow, outline is white with a coloured edge, highlighter is wide
/// and see-through, the heart roll stamps a chain of looped hearts along the line.
struct StrokeView: View {
    let pen: RakugakiDocument.Pen
    let colour: Color
    let width: Double
    let points: [Point]
    let size: CGSize

    var body: some View {
        let path = Path { p in
            guard let first = points.first else { return }
            p.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
            for point in points.dropFirst() { p.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
        }
        let w = width * size.width / 400
        let round = StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
        switch pen {
        case .neon:
            path.stroke(colour, style: round).shadow(color: colour, radius: w * 0.8).shadow(color: colour, radius: w * 0.3)
        case .glitter:
            path.stroke(LinearGradient(colors: [Color(hex: 0xFFD23F), Color(hex: 0xFF8FC2), Color(hex: 0x8FB6FF)],
                                       startPoint: .leading, endPoint: .trailing), style: round)
                .overlay(path.stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: w * 0.25, lineCap: .round, dash: [1, w * 0.9])))
        case .outline:
            ZStack {
                path.stroke(colour, style: StrokeStyle(lineWidth: w * 1.8, lineCap: .round, lineJoin: .round))
                path.stroke(.white, style: round)
            }
        case .highlighter:
            path.stroke(colour.opacity(0.45), style: StrokeStyle(lineWidth: w * 2.4, lineCap: .butt, lineJoin: .round))
        case .heartRoll:
            HeartRoll(points: points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }, width: w)
        case .eraser:
            EmptyView()
        }
    }
}

/// The heart roll stamp: one light-blue ribbon looping into hearts, with small pink and purple hearts floating over
/// every other loop. The pattern is drawn as curves and bent along the stroke, so it stays sharp and unbroken at any
/// size. Like the glitter pen it has its own colours. A new heart appears each time the stroke is long enough for one.
struct HeartRoll: View {
    /// The stroke, in view coordinates.
    let points: [CGPoint]
    /// The pen width; one repeat of the pattern is `period` pen widths long.
    let width: CGFloat

    static let period: CGFloat = 4
    /// The pattern's full height in pen widths, floating hearts included.
    static let height: CGFloat = 8.4

    var body: some View {
        let unit = width * Self.period / Self.repeatLength
        let line = Spine(points, smoothing: width * 1.5)
        let count = max(1, Int(line.length / (width * Self.period)))
        Canvas { context, _ in
            guard line.length > 0 else { return }
            /// From the design's units (x along the roll, y down, 0 on the stroke) to the view.
            func place(_ p: CGPoint, _ index: Int) -> CGPoint {
                line.point(at: (CGFloat(index) * Self.repeatLength + Self.repeatLength / 2 + p.x) * unit, offset: p.y * unit)
            }
            var ribbon = Path()
            for index in 0..<count {
                for (step, p) in Self.loop.enumerated() {
                    if index == 0, step == 0 { ribbon.move(to: place(p, index)) } else { ribbon.addLine(to: place(p, index)) }
                }
            }
            func stroke(_ colour: UInt32, _ size: CGFloat) {
                context.stroke(ribbon, with: .color(Color(hex: colour)), style: StrokeStyle(lineWidth: size * unit, lineCap: .round, lineJoin: .round))
            }
            stroke(0xA6CEF8, 8)
            stroke(0xD6EAFE, 3.4)
            for index in stride(from: 0, to: count, by: 2) {
                let pink = index % 4 == 0
                let centre = CGPoint(x: pink ? 5 : -4, y: -78), tilt: CGFloat = pink ? 0.2 : 0.3
                // Turned with the stroke but not bent by it: at this distance from the line a curve would squash it.
                let middle = place(centre, index), top = place(CGPoint(x: centre.x, y: centre.y - 10), index)
                let turn = atan2(top.y - middle.y, top.x - middle.x) + .pi / 2 + tilt
                var heart = Path()
                heart.addLines(Self.heart)
                heart.closeSubpath()
                heart = heart.applying(CGAffineTransform(translationX: middle.x, y: middle.y).rotated(by: turn).scaledBy(x: unit, y: unit))
                context.fill(heart, with: .color(Color(hex: pink ? 0xEBA9C6 : 0xD3B2F5)))
                context.stroke(heart, with: .color(Color(hex: pink ? 0xDD91B0 : 0xBF9BEA)), style: StrokeStyle(lineWidth: 2.4 * unit, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: The design

    private static let repeatLength: CGFloat = 61

    /// One repeat of the ribbon: up through the crossing, round the right lobe, into the notch, and the same mirrored.
    private static let loop: [CGPoint] = {
        let half = curve(from: CGPoint(x: -30.5, y: 44), [
            (CGPoint(x: -18, y: 44), CGPoint(x: -9, y: 33), CGPoint(x: 0, y: 22)),
            (CGPoint(x: 11, y: 8.6), CGPoint(x: 28, y: -5), CGPoint(x: 28, y: -24)),
            (CGPoint(x: 28, y: -36), CGPoint(x: 22, y: -44), CGPoint(x: 14, y: -44)),
            (CGPoint(x: 6, y: -44), CGPoint(x: 0, y: -38), CGPoint(x: 0, y: -29)),
        ])
        return half + half.reversed().dropFirst().map { CGPoint(x: -$0.x, y: $0.y) }
    }()

    /// A small floating heart around its centre.
    private static let heart: [CGPoint] = {
        let half = curve(from: CGPoint(x: 0, y: 12), [
            (CGPoint(x: 5, y: 8), CGPoint(x: 13, y: 3), CGPoint(x: 13, y: -4)),
            (CGPoint(x: 13, y: -12), CGPoint(x: 3, y: -13), CGPoint(x: 0, y: -6)),
        ])
        return half + half.reversed().dropFirst().map { CGPoint(x: -$0.x, y: $0.y) }
    }()

    private static func curve(from start: CGPoint, _ parts: [(CGPoint, CGPoint, CGPoint)]) -> [CGPoint] {
        var out = [start], a = start
        for (b, c, d) in parts {
            for step in 1...12 {
                let t = CGFloat(step) / 12, u = 1 - t
                func mix(_ k: KeyPath<CGPoint, CGFloat>) -> CGFloat {
                    u * u * u * a[keyPath: k] + 3 * u * u * t * b[keyPath: k] + 3 * u * t * t * c[keyPath: k] + t * t * t * d[keyPath: k]
                }
                out.append(CGPoint(x: mix(\.x), y: mix(\.y)))
            }
            a = d
        }
        return out
    }

    /// The stroke as evenly spaced, smoothed points, so the pattern can be placed by distance along it.
    private struct Spine {
        private(set) var length: CGFloat = 0
        private var dots: [CGPoint] = []
        private var step: CGFloat = 1
        /// The side the hearts stand on: upright whichever way the stroke starts out.
        private var side: CGFloat = 1

        init(_ raw: [CGPoint], smoothing: CGFloat) {
            guard let first = raw.first else { return }
            step = max(0.5, smoothing / 6)
            dots = [first]
            for p in raw.dropFirst() {
                while let last = dots.last, hypot(p.x - last.x, p.y - last.y) >= step {
                    let d = hypot(p.x - last.x, p.y - last.y)
                    dots.append(CGPoint(x: last.x + (p.x - last.x) / d * step, y: last.y + (p.y - last.y) / d * step))
                }
            }
            // Even the smallest dab stamps one heart, level.
            if dots.count == 1 { dots.append(CGPoint(x: first.x + step, y: first.y)) }
            // A finger's jitter would shake the hearts: average each point with its neighbours, fewer near the ends.
            let source = dots
            for i in source.indices {
                let reach = min(6, i, source.count - 1 - i)
                let near = source[(i - reach)...(i + reach)]
                dots[i] = CGPoint(x: near.map(\.x).reduce(0, +) / CGFloat(near.count), y: near.map(\.y).reduce(0, +) / CGFloat(near.count))
            }
            length = CGFloat(dots.count - 1) * step
            let early = dots[min(dots.count - 1, 24)]
            side = early.x < dots[0].x - step ? -1 : 1
        }

        /// The place `distance` along the stroke and `offset` to its side; past the ends it carries straight on.
        func point(at distance: CGFloat, offset: CGFloat) -> CGPoint {
            let exact = distance / step
            let i = min(dots.count - 2, max(0, Int(exact.rounded(.down))))
            let a = dots[i], b = dots[i + 1], t = exact - CGFloat(i)
            let before = dots[max(0, i - 5)], after = dots[min(dots.count - 1, i + 6)]
            let dx = after.x - before.x, dy = after.y - before.y, d = max(0.001, hypot(dx, dy))
            return CGPoint(x: a.x + (b.x - a.x) * t - dy / d * offset * side, y: a.y + (b.y - a.y) * t + dx / d * offset * side)
        }
    }
}

/// Purikura lettering styles (boards: Plain, Bubble, Outline, Neon, Stamp).
struct LetteringView: View {
    let text: String
    let style: String
    let size: CGFloat
    let theme: ThemePack

    var body: some View {
        let base = Text(verbatim: text).font(.system(size: size, weight: .black, design: .rounded))
        switch style {
        case "bubble":
            base.foregroundStyle(theme.ink).padding(.horizontal, size * 0.5).padding(.vertical, size * 0.25)
                .background(.white, in: Capsule()).overlay(Capsule().strokeBorder(theme.pop, lineWidth: 3))
        case "neon":
            base.foregroundStyle(.white).shadow(color: theme.pop2, radius: size * 0.2).shadow(color: theme.pop2, radius: size * 0.08)
        case "stamp":
            base.foregroundStyle(theme.pop).padding(size * 0.2)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.pop, lineWidth: 2.5)).rotationEffect(.degrees(-6))
        case "plain":
            base.foregroundStyle(theme.ink)
        default: // outline
            base.foregroundStyle(.white)
                .shadow(color: theme.pop, radius: 0, x: 1.5, y: 1.5).shadow(color: theme.pop, radius: 0, x: -1.5, y: -1.5)
                .shadow(color: theme.pop, radius: 0, x: 1.5, y: -1.5).shadow(color: theme.pop, radius: 0, x: -1.5, y: 1.5)
        }
    }
}

/// Listens for the Apple Pencil's double-tap (and squeeze on Pencil Pro).
struct PencilDoubleTap: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = true
        let interaction = UIPencilInteraction()
        interaction.delegate = context.coordinator
        view.addInteraction(interaction)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.action = action }

    final class Coordinator: NSObject, UIPencilInteractionDelegate {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) { action() }
    }
}

/// Apple Pencil pressure and tilt for the stroke being drawn, read without taking touches from SwiftUI's gestures.
@Observable
final class PencilReading {
    var isPencil = false
    var averageForce: Double = 0.5
    var altitude: Double = .pi / 2
    private var total: Double = 0
    private var count: Double = 0

    func add(force: Double, altitude: Double) {
        isPencil = true
        total += force; count += 1
        averageForce = total / count
        self.altitude = altitude
    }

    func reset() { total = 0; count = 0; isPencil = false; averageForce = 0.5 }
}

struct PencilForceReader: UIViewRepresentable {
    let reading: PencilReading

    func makeUIView(context: Context) -> HostView { HostView(reading: reading) }
    func updateUIView(_ view: HostView, context: Context) {}

    /// Puts the observer on the window, so it sees Pencil touches that SwiftUI's drawing gesture also gets.
    final class HostView: UIView {
        private let observer: PencilObserver
        init(reading: PencilReading) {
            observer = PencilObserver(reading: reading)
            observer.cancelsTouchesInView = false
            observer.delaysTouchesBegan = false
            observer.delaysTouchesEnded = false
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            observer.view?.removeGestureRecognizer(observer)
            window?.addGestureRecognizer(observer)
        }
    }

    /// Watches touches and never recognises, so drawing keeps working through SwiftUI.
    final class PencilObserver: UIGestureRecognizer {
        let reading: PencilReading
        init(reading: PencilReading) { self.reading = reading; super.init(target: nil, action: nil) }

        private func record(_ touches: Set<UITouch>) {
            guard let touch = touches.first, touch.type == .pencil, touch.maximumPossibleForce > 0 else { return }
            reading.add(force: Double(touch.force / touch.maximumPossibleForce) * 1.6, altitude: Double(touch.altitudeAngle))
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { record(touches) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { record(touches) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    }
}
