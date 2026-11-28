import PencilKit
import PirikuraCore
import SwiftUI

/// Rakugaki (boards §7.4, approved layout): a big canvas for the current shot, a slim tool bar (Pens, Stickers,
/// Text, AI, More) with favourites, undo and redo, the shots along the bottom, and the timer with one +30 s.
struct RakugakiView: View {
    let controller: SessionController
    @Environment(\.themePack) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shot = 0
    @State private var tool: Tool = .pen
    @State private var pen: RakugakiDocument.Pen = .neon
    @State private var colour: UInt32 = 0x2EF2FF
    @State private var width: Double = 8
    @State private var stroke: [Point] = []
    /// The stroke's id while drawing, so the copy friends see streaming is replaced by the finished one.
    @State private var strokeID = UUID()
    @State private var selected: UUID?
    @State private var live: (center: Point, scale: Double, rotation: Double)?
    @State private var liveTurn: RakugakiDocument.Orientation3D?
    @State private var showStickers = false
    @State private var showText = false
    @State private var showMore = false
    @State private var showAI = false
    @State private var showFilters = false
    @State private var showGreeting = false
    private var isPostcard: Bool { controller.session.output == .postcard }
    @State private var penBeforeEraser: RakugakiDocument.Pen?
    @State private var pencil = PencilReading()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var timesUp = false

    enum Tool { case pen, select }

    private static let colours: [UInt32] = [0xFF4F9A, 0x2EF2FF, 0xFFD23F, 0x7CFF6B, 0xB28CFF, 0xFFFFFF]
    /// Pinned stickers (long-press in the sticker sheet).
    @AppStorage("pk.favourites") private var favouritesRaw = "🦄,💖,✨"
    /// How often each emoji sticker has been placed: "glyph:count" pairs.
    @AppStorage("pk.stickerUse") private var usageRaw = ""
    /// The favourites bar fills itself (boards 7.4): pinned stickers always first, then the most-used ones.
    private var favourites: [String] {
        let pinned = favouritesRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        let used = StickerUsage.parse(usageRaw).sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key).filter { !pinned.contains($0) }
        return Array((pinned + used).prefix(max(6, pinned.count)))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let left = controller.session.secondsLeft(at: context.date)
            Group {
                if sizeClass == .regular {
                    // iPad and Stage Manager (boards 7.4 iPad, 7.4a step 3): the slim tool rail on the left, the canvas
                    // with the favourites row under it, and the pens panel over the shots on the right.
                    VStack(spacing: PKSpace.xs) {
                        topBar(left: left)
                        HStack(alignment: .top, spacing: PKSpace.s) {
                            toolRail
                            VStack(spacing: PKSpace.xs) {
                                canvas
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .layoutPriority(1)
                                favouritesRow
                            }
                            VStack(spacing: PKSpace.s) {
                                bottomPanel
                                ScrollView {
                                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.xs), count: 3), spacing: PKSpace.xs) {
                                        thumbnailButtons(height: 110)
                                    }
                                }
                            }
                            .frame(width: 320)
                        }
                        .frame(maxHeight: .infinity)
                    }
                } else {
                    // iPhone (boards 7.4 and 7.4a): timer and counter pills, the canvas filling the middle, the pens
                    // panel, the slim tool tray, and the shots along the bottom.
                    VStack(spacing: PKSpace.xs) {
                        topBar(left: left)
                        canvas
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .layoutPriority(1)
                        bottomPanel
                        toolBar
                        thumbnails
                    }
                }
            }
            .padding(.horizontal, PKSpace.xs)
            .overlay { if controller.session.isWarning(at: context.date), !timesUp { warning(left ?? 0) } }
            .overlay { if timesUp { timesUpScreen } }
            .onChange(of: controller.session.isLocked(at: context.date)) { _, locked in
                guard locked, !timesUp else { return }
                commitStroke()
                withAnimation { timesUp = true }
                BoothAudio.tap(.heavy)
                Task { try? await Task.sleep(for: .seconds(2.5)); controller.finishRakugaki() }
            }
        }
        // Decorating needs no camera; turning it off saves battery and heat (owner decision).
        .onAppear { controller.beginRakugaki(); controller.movePresence(shot: shot, point: nil); controller.camera.stop() }
        // Apple Pencil double-tap or squeeze switches to the eraser and back (boards 7.4a step 3).
        .background(PencilDoubleTap {
            if pen == .eraser { pen = penBeforeEraser ?? .neon } else { penBeforeEraser = pen; pen = .eraser }
            tool = .pen
        })
        .sheet(isPresented: $showStickers) { Group {
            PurikuraStickerSheet(controller: controller, shot: shot) { item, glyph in
                selected = item.id; tool = .select
                if let glyph { remember(glyph) }
            }
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }.pkSheet(theme) }
        .sheet(isPresented: $showText) { Group {
            TextComposer(add: { text, style in
                let item = controller.decorate(.text(text, style: style), on: shot, motion: StickerMotion.wiggle.rawValue)
                selected = item.id; tool = .select
            }, addImage: { png in
                let item = controller.decorate(image: png, on: shot, motion: StickerMotion.bounce.rawValue)
                selected = item.id; tool = .select
            })
            .presentationDetents([.medium])
        }.pkSheet(theme) }
        .sheet(isPresented: $showAI) { Group { AIToolSheet(controller: controller, shot: shot) }.pkSheet(theme) }
        .sheet(isPresented: $showFilters) { Group {
            ShotFilterSheet(controller: controller, shot: shot)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }.pkSheet(theme) }
        .sheet(isPresented: $showGreeting) { Group { GreetingPicker(controller: controller) }.pkSheet(theme) }
        .sheet(isPresented: $showMore) { Group {
            MoreTools(controller: controller, shot: shot) { item in selected = item?.id; tool = .select }
                .presentationDetents([.medium, .large])
        }.pkSheet(theme) }
    }

    // MARK: Parts

    /// Boards 7.4: the timer pill top-left, the "2 / 6" (or friend's shot) pill top-right. The +30 s sits by the
    /// timer it extends, and Done beside the counter.
    private func topBar(left: Double?) -> some View {
        HStack(spacing: PKSpace.xs) {
            Text(verbatim: left.map { String(format: "%d:%02d", Int($0) / 60, Int($0) % 60) } ?? "∞")
                .pkFont(.numeric).monospacedDigit()
                .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
                .accessibilityLabel(Text("pk.timeLeft"))
            if left != nil, !controller.session.extended, controller.canExtend {
                Button("pk.extend", action: controller.extendRakugaki).buttonStyle(.pkSecondary).controlSize(.small)
            }
            Spacer(minLength: PKSpace.xs)
            if controller.isTogether, controller.presence.latest != nil {
                // Group (boards 7.4): which shot the friend who moved last is on, in place of "2 / 6".
                FriendShotPill(controller: controller) { go(to: $0) }
            } else {
                Text("pk.rakugakiOf \((controller.shotIndices.firstIndex(of: shot) ?? 0) + 1) \(controller.shotIndices.count)")
                    .pkFont(.label).padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
            }
            Button("pk.finish") { commitStroke(); controller.finishRakugaki() }
                .buttonStyle(.pkPrimary).controlSize(.small).accessibilityIdentifier("rakugaki.finish")
        }
    }

    /// Undo and redo (boards 7.4a step 2: "↶ Undo", "↷ Redo" pills in the pens panel).
    private var undoRedo: some View {
        HStack(spacing: PKSpace.xs) {
            Button { controller.undo() } label: { Label("pk.undo", glyph: "↶").pkFont(.label) }
                .buttonStyle(.pkSecondary).controlSize(.small).disabled(!controller.canUndo).accessibilityLabel(Text("pk.undo"))
            Button { controller.redoEdit() } label: { Label("pk.redoEdit", glyph: "↷").pkFont(.label) }
                .buttonStyle(.pkSecondary).controlSize(.small).disabled(!controller.canRedo).accessibilityLabel(Text("pk.redoEdit"))
        }
    }

    private var canvas: some View {
        let items = controller.items(on: shot).map { item -> RakugakiDocument.Item in
            guard item.id == selected, live != nil || liveTurn != nil else { return item }
            var copy = item
            if let live { copy.center = live.center; copy.scale = live.scale; copy.rotation = live.rotation }
            if let liveTurn { copy.orientation = liveTurn }
            return copy
        }
        let inProgress: [RakugakiDocument.Item] = stroke.count > 1 && pen != .eraser
            ? [.init(id: strokeID, author: controller.me.id, content: .stroke(pen: pen, colour: colour, width: width, points: stroke),
                     center: .center, scale: 1, rotation: 0, z: .max, faceAnchor: nil)]
            : []
        // Friends' strokes while they draw them (boards 7.4a step 2).
        let friends: [RakugakiDocument.Item] = controller.presence.strokes(on: shot).map { live in
            RakugakiDocument.Item(id: live.id, author: live.author, content: .stroke(pen: live.pen, colour: live.colour, width: live.width, points: live.points),
                  center: .center, scale: 1, rotation: 0, z: Int.max - 1, faceAnchor: nil)
        }
        return GeometryReader { box in
            ShotCanvas(photo: controller.photo(shot), items: items + friends + inProgress, images: controller.images,
                       selected: tool == .select ? selected : nil, names: controller.names, live: true)
                .frame(width: box.size.width, height: box.size.height)
                .contentShape(Rectangle())
                .gesture(drawGesture(box.size), including: tool == .pen ? .all : .none)
                .overlay(PencilForceReader(reading: pencil).allowsHitTesting(false))
                .gesture(moveGesture(box.size), including: tool == .select ? .all : .none)
                .simultaneousGesture(pinchRotate, including: tool == .select ? .all : .none)
                .onTapGesture { location in if tool == .select { select(at: location, in: box.size) } }
                .overlay { if controller.isTogether { FriendMarkers(controller: controller, shot: shot) } }
                .clipShape(RoundedRectangle(cornerRadius: PKRadius.m))
                .overlay(RoundedRectangle(cornerRadius: PKRadius.m).strokeBorder(.white, lineWidth: 3))
                .accessibilityLabel(Text("pk.canvas \(shot + 1)"))
                .overlay {
                    ThreeDControls(controller: controller, shot: shot, selected: tool == .select ? items.first(where: { $0.id == selected }) : nil,
                                   size: box.size, turning: $liveTurn)
                }
        }
        .aspectRatio(ShotCanvas.aspect, contentMode: .fit)
        .overlay(alignment: .bottom) {
            // The postcard greeting sits on the frame while you decorate; tap it to change it.
            if isPostcard {
                GeometryReader { box in
                    let greeting = controller.postcardGreeting ?? PostcardGreetings.options(theme: theme).first ?? ""
                    LetteringView(text: greeting, style: "outline", size: box.size.width * 0.09, theme: theme)
                        .frame(width: box.size.width * 0.9, height: box.size.height * 0.14)
                        .position(x: box.size.width / 2, y: box.size.height * 0.88)
                        .onTapGesture { showGreeting = true }
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: greeting))
                        .accessibilityHint(Text("pk.greet.title"))
                        .accessibilityAddTraits(.isButton)
                }
                .allowsHitTesting(tool != .pen)
            }
        }
        .overlay(alignment: .bottom) { if tool == .select, let selected { objectBar(selected) } }
        .overlay {
            if let working = controller.aiWorking {
                VStack(spacing: PKSpace.xs) { ProgressView(); Text(working).pkFont(.bodyStrong) }
                    .padding(PKSpace.m).pkGlass(PKRadius.l)
            }
        }
    }

    /// The pens panel (boards 7.4a "Pick a pen"): "✏︎ Pens" with undo and redo, the five labelled pens, the width
    /// slider, then the colours.
    /// The selected 3D sticker, when the move tool has one (boards threeD2).
    private var selected3D: RakugakiDocument.Item? {
        guard tool == .select, let selected else { return nil }
        return controller.items(on: shot).first { $0.id == selected && $0.is3D }
    }

    /// Board decorate panel: the 3D sticker's options while one is selected, else the pens.
    @ViewBuilder private var bottomPanel: some View {
        if let item = selected3D { ThreeDPanel(controller: controller, shot: shot, item: item) } else { penRow }
    }

    private var penRow: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            HStack(spacing: PKSpace.xs) {
                Label("pk.tool.pens", glyph: "✏︎").pkFont(.sectionTitle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: PKSpace.xs)
                undoRedo
            }
            HStack(alignment: .top, spacing: PKSpace.xs) {
                // Labelled swatches that draw each pen's own look.
                ForEach([RakugakiDocument.Pen.neon, .glitter, .outline, .highlighter, .eraser], id: \.self) { kind in
                    let on = pen == kind && tool == .pen
                    Button { pen = kind; tool = .pen } label: {
                        VStack(spacing: PKSpace.xxs) {
                            ZStack {
                                Circle().fill(theme.chipSoft)
                                if kind == .eraser { Image(systemName: "eraser").pkFont(.label).foregroundStyle(theme.ink) } else {
                                    StrokeView(pen: kind, colour: Color(hex: colour), width: 7,
                                               points: [Point(x: 0.1, y: 0.7), Point(x: 0.4, y: 0.3), Point(x: 0.65, y: 0.65), Point(x: 0.9, y: 0.3)],
                                               size: CGSize(width: 26, height: 14))
                                        .frame(width: 26, height: 14)
                                }
                            }
                            .frame(width: 38, height: 38)
                            .overlay {
                                if on {
                                    Circle().strokeBorder(.white, lineWidth: 2).padding(-2)
                                    Circle().strokeBorder(theme.pop, lineWidth: 2).padding(-4)
                                }
                            }
                            Text(LocalizedStringKey("pk.pen." + String(describing: kind.rawValue)))
                                .pkFont(.micro).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(LocalizedStringKey("pk.pen." + String(describing: kind.rawValue))))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.top, PKSpace.xxs)
            HStack(spacing: PKSpace.xs) {
                Text("pk.pen.width").pkFont(.caption).pkSecondaryInk().lineLimit(1)
                Slider(value: $width, in: 3...22) { Text("pk.pen.width") }
            }
            HStack(spacing: PKSpace.xs) {
                ForEach(Self.colours, id: \.self) { c in
                    Button { colour = c; tool = .pen } label: {
                        RoundedRectangle(cornerRadius: PKRadius.xs, style: .continuous).fill(Color(hex: c))
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .overlay(RoundedRectangle(cornerRadius: PKRadius.xs, style: .continuous)
                                .strokeBorder(theme.ink, lineWidth: colour == c ? 2 : 0))
                    }
                    .accessibilityLabel(Text("pk.colour"))
                    .accessibilityAddTraits(colour == c ? .isSelected : [])
                }
            }
        }
        .buttonStyle(.plain)
        .padding(PKSpace.s)
        .pkGlass(PKRadius.l)
    }

    /// The slim tool tray (boards 7.4): ✏︎ Pens, ♡ Stickers, Aa Text, 🪄 AI in the board's order, the app's extra
    /// tools, then ••• More, a divider and the favourites. Labelled tools, scrolling if they don't all fit.
    private var toolBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PKSpace.xxs) {
                toolButtons
                Divider().frame(height: 22)
                favouriteButtons
            }
            .padding(.horizontal, PKSpace.xs).padding(.vertical, PKSpace.xs)
        }
        .pkGlass(PKRadius.l)
    }

    /// iPad: the same tools as a slim rail down the left (boards 7.4 iPad).
    private var toolRail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: PKSpace.xxs) { toolButtons }
                .padding(PKSpace.xs)
        }
        .frame(width: 84)
        .pkGlass(PKRadius.l)
    }

    /// iPad: "★" and the favourites in a pill under the canvas (boards 7.4 iPad).
    private var favouritesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PKSpace.s) {
                PKGlyph("★").pkFont(.label)
                favouriteButtons
            }
            .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xxs)
        }
        .fixedSize(horizontal: false, vertical: true)
        .pkGlass(PKRadius.pill)
    }

    @ViewBuilder private var toolButtons: some View {
        toolButton(glyph: "✏︎", "pk.tool.pens", on: tool == .pen) { tool = .pen }
        toolButton(glyph: "♡", "pk.tool.stickers", short: "pk.toolShort.stickers") { showStickers = true }
        toolButton(glyph: "Aa", "pk.tool.text") { showText = true }
        toolButton(glyph: "🪄", "pk.ai", short: "pk.toolShort.ai") { showAI = true }
        toolButton(glyph: "✋", "pk.tool.move", short: "pk.toolShort.move", on: tool == .select) { tool = .select }
        toolButton(symbol: "camera.filters", "filters.title") { showFilters = true }
        if isPostcard { toolButton(glyph: "✉︎", "pk.greet.tool", short: "pk.toolShort.greeting", on: showGreeting) { showGreeting = true } }
        toolButton(glyph: "•••", "pk.tool.more", short: "pk.toolShort.more") { showMore = true }
    }

    private var favouriteButtons: some View {
        ForEach(favourites, id: \.self) { glyph in
            Button { let item = controller.decorate(.sticker(glyph), on: shot, motion: StickerMotion.bounce.rawValue); selected = item.id; tool = .select; remember(glyph) } label: {
                Text(verbatim: glyph).pkFont(.headline).frame(minWidth: 36, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("pk.favourite \(glyph)"))
        }
    }

    private func toolButton(glyph: String? = nil, symbol: String = "", _ label: LocalizedStringKey, short: LocalizedStringKey? = nil, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Board tool tray glyphs (✏︎ ♡ Aa 🪄 •••); Filters has no board glyph and keeps its symbol.
            Label { Text(short ?? label) } icon: {
                if let glyph { PKGlyph(glyph) } else { Image(systemName: symbol) }
            }
        }
        .buttonStyle(PKToolTileStyle(selected: on))
        .accessibilityLabel(Text(label))
    }

    /// The shots along the bottom (boards `.thumbs`: 5 px gaps, white edge, the current one in pop).
    private var thumbnails: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) { thumbnailButtons(height: 62) }
                .padding(4)
        }
    }

    @ViewBuilder private func thumbnailButtons(height: CGFloat) -> some View {
        ForEach(controller.shotIndices, id: \.self) { index in
            Button { go(to: index) } label: {
                ShotCanvas(photo: controller.photo(index), items: controller.items(on: index), images: controller.images)
                    .frame(height: height)
                    .overlay(alignment: .topTrailing) { if controller.isTogether { FriendDots(controller: controller, shot: index) } }
                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                    .overlay(RoundedRectangle(cornerRadius: PKRadius.xs).strokeBorder(index == shot ? theme.pop : .white.opacity(0.8), lineWidth: 2))
                    .overlay { if index == shot { RoundedRectangle(cornerRadius: PKRadius.xs + 2).strokeBorder(theme.pop, lineWidth: 2).padding(-2) } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("pk.shotNumber \(index + 1)"))
            .accessibilityAddTraits(index == shot ? .isSelected : [])
        }
    }

    /// Moves to another shot, and tells friends (their dots and pill follow).
    private func go(to index: Int) {
        commitStroke()
        shot = index
        selected = nil
        controller.movePresence(shot: index, point: nil)
    }

    private func objectBar(_ id: UUID) -> some View {
        HStack(spacing: PKSpace.m) {
            Button("pk.front") { controller.edit { $0.bringToFront(id, on: shot, by: $1) } }
            Button("pk.back") { controller.edit { $0.sendToBack(id, on: shot, by: $1) } }
            Button("pk.copy") {
                var copied: UUID?
                controller.edit { doc, me in
                    guard let item = doc.items(on: shot).first(where: { $0.id == id }) else { return }
                    let center = Point(x: min(0.95, item.center.x + 0.06), y: min(0.95, item.center.y + 0.06))
                    let new = doc.add(item.content, to: shot, at: center, by: me, scale: item.scale, motion: item.motion, art: item.art)
                    _ = doc.transform(new.id, on: shot, center: center, scale: item.scale, rotation: item.rotation, by: me)
                    if let turned = item.orientation { _ = doc.orient(new.id, on: shot, to: turned, by: me) }
                    if item.matchesLight == true { doc.setMatchesLight(true, for: new.id, on: shot, by: me) }
                    copied = new.id
                }
                if let copied { selected = copied }
            }
            Button("pk.allShots") { controller.edit { $0.copyToAllShots(id, from: shot, shotCount: controller.shotIndices.count, by: $1) } }
            Button("pk.delete", role: .destructive) { controller.edit { $0.delete(id, on: shot, by: $1) }; selected = nil }
        }
        .pkFont(.label)
        .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs)
        .pkGlass(PKRadius.pill)
        .padding(PKSpace.xs)
    }

    private func warning(_ left: Double) -> some View {
        ZStack {
            theme.scrim.ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: PKSpace.xs) {
                Text("pk.pensDown").pkFont(.sectionTitle).padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
                Text(verbatim: "\(Int(left.rounded(.up)))").popLettering(96)
                if !controller.session.extended, controller.canExtend {
                    Button("pk.extend", action: controller.extendRakugaki).buttonStyle(.pkPrimary)
                }
            }
        }
        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
    }

    /// Time's up (boards 7.4+ "Time's up"): the locked canvas stays in view with 0:00 in the timer pill, and a glass
    /// panel along the bottom says "Pens down!" with the button on to the sheets.
    private var timesUpScreen: some View {
        VStack {
            // The canvas is locked: this clear layer keeps fingers off it.
            Color.clear.contentShape(Rectangle()).frame(maxHeight: .infinity)
            VStack(spacing: PKSpace.s) {
                HStack(spacing: PKSpace.xs) {
                    Pino(pose: .peace, size: 56)
                    Text("pk.timesUp").popLettering(34).lineLimit(1).minimumScaleFactor(0.6)
                }
                Button { controller.finishRakugaki() } label: { Text("pk.chooseSheet").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
            }
            .frame(maxWidth: .infinity)
            .pkPanel(padding: PKSpace.m)
            .padding(.horizontal, PKSpace.s).padding(.bottom, PKSpace.s)
        }
        .transition(.opacity)
    }

    // MARK: Gestures

    private func normalised(_ p: CGPoint, _ size: CGSize) -> Point {
        Point(x: min(1, max(0, p.x / size.width)), y: min(1, max(0, p.y / size.height)))
    }

    private func drawGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let point = normalised(value.location, size)
                controller.movePresence(shot: shot, point: point)
                if pen == .eraser { controller.erase(near: point, on: shot); return }
                if stroke.count < 600 { stroke.append(point) }
                controller.streamStroke(strokeID, points: stroke, on: shot, pen: pen, colour: colour, width: pencilWidth)
            }
            .onEnded { _ in commitStroke(); controller.movePresence(shot: shot, point: nil) }
    }

    private func commitStroke() {
        defer { stroke = []; strokeID = UUID() }
        guard stroke.count > 1, pen != .eraser else { return }
        controller.finishStroke(strokeID, points: stroke, on: shot, pen: pen, colour: colour, width: pencilWidth)
        pencil.reset()
    }

    /// With Apple Pencil, pressing harder draws a thicker line and laying the tip on its side widens a highlighter
    /// (boards 7.4a step 3); a finger keeps the chosen width.
    private var pencilWidth: Double {
        guard pencil.isPencil else { return width }
        let pressure = 0.45 + 0.9 * min(1, pencil.averageForce)
        let side = pen == .highlighter ? 1 + 0.8 * (1 - min(1, pencil.altitude / (.pi / 2))) : 1
        return width * pressure * side
    }

    private func moveGesture(_ size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                controller.movePresence(shot: shot, point: normalised(value.location, size))
                guard let id = selected, let item = controller.items(on: shot).first(where: { $0.id == id }), !item.isStroke else { return }
                guard controller.grab(id) else { return }
                let base = live ?? (item.center, item.scale, item.rotation)
                live = (normalised(value.location, size), base.scale, base.rotation)
            }
            .onEnded { _ in settle(); controller.movePresence(shot: shot, point: nil) }
    }

    private var pinchRotate: some Gesture {
        SimultaneousGesture(MagnifyGesture(), RotateGesture())
            .onChanged { value in
                guard let id = selected, let item = controller.items(on: shot).first(where: { $0.id == id }), !item.isStroke else { return }
                guard controller.grab(id) else { return }
                let base = live ?? (item.center, item.scale, item.rotation)
                live = (base.center, item.scale * (value.first?.magnification ?? 1), item.rotation + (value.second?.rotation.degrees ?? 0))
            }
            .onEnded { _ in settle() }
    }

    private func settle() {
        guard let id = selected, let live else { return }
        controller.edit { $0.transform(id, on: shot, center: live.center, scale: live.scale, rotation: live.rotation, by: $1) }
        controller.release(id)
        self.live = nil
    }

    private func select(at location: CGPoint, in size: CGSize) {
        let point = normalised(location, size)
        selected = controller.items(on: shot).reversed().first { item in
            !item.isStroke && abs(item.center.x - point.x) < 0.12 * item.scale && abs(item.center.y - point.y) < 0.09 * item.scale
        }?.id
    }

    /// Counts a placed emoji sticker, so the most-used ones join the favourites bar after the pinned ones.
    private func remember(_ glyph: String) {
        var counts = StickerUsage.parse(usageRaw)
        counts[glyph, default: 0] += 1
        usageRaw = StickerUsage.format(counts)
    }
}

/// Typed text in purikura lettering, English or Japanese.
private struct TextComposer: View {
    let add: (String, String) -> Void
    var addImage: ((Data) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var text = ""
    @State private var style = "outline"
    @State private var handwriting = false
    @State private var drawing = PKDrawing()
    @State private var finish: StickerEffect = .outline

    var body: some View {
        NavigationStack { Group {
            Form {
                // Type or Handwrite (boards 7.4a "Text").
                Picker("pk.text.mode", selection: $handwriting) {
                    Text("pk.text.type").tag(false)
                    Text("pk.handwrite").tag(true)
                }
                .adaptiveSegmented()
                if handwriting {
                    // Boards "Handwritten text": a dashed writing box, then the lettering finishes as chips.
                    PencilCanvas(drawing: $drawing)
                        .frame(height: 200)
                        .background(theme.field, in: RoundedRectangle(cornerRadius: PKRadius.s))
                        .overlay(RoundedRectangle(cornerRadius: PKRadius.s).strokeBorder(theme.chipSoft, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).allowsHitTesting(false))
                    chips([StickerEffect.none, .outline, .shiny, .comic, .puffy], selection: $finish) { LocalizedStringKey("stickers.effect." + $0.rawValue) }
                        .accessibilityLabel(Text("pk.text.style"))
                } else {
                    // Boards 7.4b: the text field, then the purikura lettering styles as chips.
                    TextField("pk.text.placeholder", text: $text)
                    chips(["plain", "bubble", "outline", "neon", "stamp"], selection: $style) { LocalizedStringKey("pk.text." + String(describing: $0)) }
                        .accessibilityLabel(Text("pk.text.style"))
                    LetteringView(text: text.isEmpty ? "BFF" : text, style: style, size: 30, theme: theme)
                        .frame(maxWidth: .infinity, minHeight: 70)
                }
            }
            .purikuraForm()
            .navigationTitle("pk.tool.text").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("pk.place") {
                        if handwriting {
                            let bounds = drawing.bounds.insetBy(dx: -8, dy: -8)
                            if let image = Optional(drawing.image(from: bounds, scale: 3)),
                               let png = StickerEffects.render(image, effect: finish).pngData() { addImage?(png) }
                        } else {
                            add(text, style)
                        }
                        dismiss()
                    }
                    .disabled(handwriting ? drawing.strokes.isEmpty : text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }.pkBackdrop() }
    }

    /// A wrapping-free row of chips (board `.pill`s, the chosen one in pop), scrolling if they don't fit.
    private func chips<Value: Hashable>(_ values: [Value], selection: Binding<Value>, title: @escaping (Value) -> LocalizedStringKey) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PKSpace.xxs) {
                ForEach(values, id: \.self) { value in
                    Button { selection.wrappedValue = value } label: { Text(title(value)) }
                        .buttonStyle(PKChipStyle(selected: selection.wrappedValue == value))
                        .accessibilityAddTraits(selection.wrappedValue == value ? .isSelected : [])
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Everything else: date stamp, backgrounds per shot; the AI, scan, 3D and name-tag tools land here as they're built.
private struct MoreTools: View {
    @Environment(\.themePack) private var theme
    let controller: SessionController
    let shot: Int
    let picked: (RakugakiDocument.Item?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showAI = false
    @State private var showScan = false
    @State private var show3D = false
    @State private var showHandwrite = false

    var body: some View {
        NavigationStack { Group {
            ScrollView {
                // All tools (boards 7.4 "All tools"): five to a row, each a glass tile with its board glyph and the
                // word under it.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.xs), count: 5), alignment: .center, spacing: PKSpace.s) {
                    tile("pk.ai", glyph: "🪄") { showAI = true }
                    tile("pk.scan", glyph: "⌗") { showScan = true }
                    tile("pk.threeD", glyph: "⬡") { show3D = true }
                    tile("pk.handwrite", glyph: "✍︎") { showHandwrite = true }
                    tile("pk.nameTags", glyph: "🏷") { controller.addNameTags(on: shot); dismiss() }
                    tile("pk.dateStamp", glyph: "📅") {
                        picked(controller.decorate(.text(Date.now.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)), style: "stamp"), on: shot, motion: StickerMotion.float.rawValue)); dismiss()
                    }
                    tile("pk.background.original", glyph: "▦") { controller.edit { $0.setBackground(nil, on: shot, by: $1) }; dismiss() }
                }
                .padding(.horizontal)
                .padding(.top, PKSpace.xs)
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    // Boards 7.4f "Background swap": "▦ Background · shot 2 only", then four to a row.
                    HStack(alignment: .firstTextBaseline, spacing: PKSpace.xs) {
                        Label("pk.tool.background", glyph: "▦").pkFont(.sectionTitle)
                        Text("pk.background.thisShot \(shot + 1)").pkFont(.caption).pkSecondaryInk()
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.xs), count: 4), spacing: PKSpace.xs) {
                        ForEach(ThemePack.allCases) { pack in
                            swatch(Text(pack.title)) { ZStack { pack.background; ThemeDecor(pack: pack, opacity: 0.8) } } action: {
                                controller.edit { $0.setBackground(pack.rawValue, on: shot, by: $1) }; dismiss()
                            }
                        }
                        ForEach(WorldScene.allCases.filter { $0 != .doodles }) { world in
                            swatch(Text(world.title)) {
                                if let image = world.render(size: CGSize(width: 90, height: 120)) { Image(uiImage: image).resizable().scaledToFill() } else { Color.gray }
                            } action: {
                                controller.edit { $0.setBackground("world.\(world.rawValue)", on: shot, by: $1) }; dismiss()
                            }
                        }
                    }
                }
                .padding()
            }
            .sheet(isPresented: $showAI) { Group { AIToolSheet(controller: controller, shot: shot) }.pkSheet(theme) }
            .sheet(isPresented: $showScan) { Group {
                PurikuraStickerSheet(controller: controller, shot: shot, startOn: .make) { item, _ in picked(item) }
                    .presentationDetents([.medium, .large])
            }.pkSheet(theme) }
            .sheet(isPresented: $show3D) { Group {
                PurikuraStickerSheet(controller: controller, shot: shot, startOn: .threeD) { item, _ in picked(item) }
                    .presentationDetents([.medium, .large])
            }.pkSheet(theme) }
            .sheet(isPresented: $showHandwrite) { Group { HandwriteSheet { png in picked(controller.decorate(image: png, on: shot, motion: StickerMotion.wiggle.rawValue)); dismiss() } }.pkSheet(theme) }
            .navigationTitle("pk.tool.more").navigationBarTitleDisplayMode(.inline)
        }.pkBackdrop() }
    }

    private func tile(_ title: LocalizedStringKey, glyph: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: PKSpace.xxs) {
                PKGlyph(glyph).font(.system(size: 24))
                    .frame(width: 54, height: 54)
                    .pkGlass(PKRadius.s)
                Text(title).pkFont(.micro).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundStyle(theme.ink)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private func swatch<Art: View>(_ title: Text, @ViewBuilder art: () -> Art, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: PKSpace.xxs) {
                Color.clear.aspectRatio(3 / 4, contentMode: .fit)
                    .overlay { art() }
                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.s))
                    .overlay(RoundedRectangle(cornerRadius: PKRadius.s).strokeBorder(.white.opacity(0.7), lineWidth: 2))
                title.pkFont(.caption).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Sticker use counts for the automatic favourites, kept as "glyph:count" pairs separated by commas.
enum StickerUsage {
    static func parse(_ raw: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for pair in raw.split(separator: ",") {
            guard let colon = pair.lastIndex(of: ":"), let count = Int(pair[pair.index(after: colon)...]) else { continue }
            let glyph = String(pair[..<colon])
            if !glyph.isEmpty { out[glyph] = count }
        }
        return out
    }

    /// Keeps the 24 most used, so the stored list stays small.
    static func format(_ counts: [String: Int]) -> String {
        counts.sorted { $0.value > $1.value }.prefix(24).map { "\($0.key):\($0.value)" }.joined(separator: ",")
    }
}
