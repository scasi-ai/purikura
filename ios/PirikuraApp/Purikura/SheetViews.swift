import Photos
import PirikuraCore
import SwiftUI

/// A finished sheet (boards §7.5): portrait 2:3, one hero, two medium, three small, and a title band with the date and
/// names. Drawn from the core template geometry, so the preview and the saved image match.
struct SheetView: View {
    let template: SheetTemplate
    let shots: [Int]          // already arranged: hero first
    let controller: SessionController
    /// Animated stickers: the moment to draw (nil = at rest), or live on screen.
    var time: Double? = nil
    var live = false
    @Environment(\.themePack) private var theme

    static func frameColours(_ theme: ThemePack) -> [Color] {
        [.white, theme.pop, theme.pop2, Color(hex: 0xFFD23F), Color(hex: 0x1C1633), Color(hex: 0xFFE4EF)]
    }

    var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            let layout = template.layout
            ZStack(alignment: .topLeading) {
                if controller.sheetFrame == 0 {
                    LinearGradient(colors: [.white, theme.backgroundStops.first ?? .white], startPoint: .top, endPoint: .bottom)
                } else {
                    Self.frameColours(theme)[min(controller.sheetFrame, 5)]
                }
                ForEach(Array(zip(layout.slots.indices, layout.slots)), id: \.0) { k, rect in
                    if k < shots.count {
                        ShotCanvas(photo: controller.photo(shots[k]), items: controller.items(on: shots[k]), images: controller.images,
                                   names: controller.names, fill: true, time: time, live: live)
                            .frame(width: rect.width * w, height: rect.height * h)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: w * 0.012))
                            .overlay(RoundedRectangle(cornerRadius: w * 0.012).strokeBorder(.white, lineWidth: w * 0.006))
                            .shadow(color: .black.opacity(0.15), radius: w * 0.006, y: w * 0.003)
                            .offset(x: rect.x * w, y: rect.y * h)
                    }
                }
                band(layout.band, w: w, h: h)
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
    }

    private func band(_ rect: NormalizedRect, w: Double, h: Double) -> some View {
        let fit = TitleBand.fit(title: controller.sheetTitle, date: Date.now.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)),
                                names: controller.session.participants.map(\.displayName), width: 34)
        return VStack(spacing: 0) {
            ForEach(fit.lines, id: \.self) { Text(verbatim: $0) }
        }
        .modifier(SheetLetteringStyle(lettering: SheetLettering(rawValue: controller.sheetLettering) ?? .pop,
                                      size: rect.height * h * (fit.lines.count == 1 ? 0.42 : 0.3) * fit.scale))
        .lineLimit(1)
        .frame(width: rect.width * w, height: rect.height * h)
        .background(LinearGradient(colors: [theme.pop, theme.pop2], startPoint: .leading, endPoint: .trailing))
        .offset(x: rect.x * w, y: rect.y * h)
    }
}

/// Choose your sheet: one of three templates and the hero shot; with 7 or 8 shots, pick six first. Choosing nothing
/// gives Spotlight with the most-decorated shot (§7.5).
struct SheetChooser: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let controller: SessionController
    @Environment(\.themePack) private var theme
    @State private var template: SheetTemplate = .spotlight
    @State private var hero: Int?
    @State private var picks: Set<Int> = []
    @State private var picking = false
    @State private var customising = false
    @State private var opened = Date.now
    /// Drag to swap (boards 7.5 customise): the shots slot by slot once you've moved any; nil is the template's order.
    @State private var order: [Int]?
    @State private var dragFrom: Int?
    @State private var addingPostcard = false

    private var available: [Int] { controller.shotIndices }
    private var chosen: [Int] { available.count > 6 ? picks.sorted() : available }
    private var arranged: [Int] {
        if let order, Set(order) == Set(chosen) { return order }
        return SheetTemplate.arrange(shots: chosen, hero: heroShot)
    }
    private func choose() {
        controller.chooseSheet(template: template, hero: arranged.first ?? heroShot, shots: chosen, order: order == nil ? nil : arranged)
    }

    var body: some View {
        VStack(spacing: PKSpace.s) {
            // Board 7.5: the title centred at the top; in group booths the auto-choose countdown sits under it
            // (board "If you don't choose").
            if !picking {
                Text("pk.chooseSheet").pkFont(.headline)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
            }
            // If you don't choose (boards 7.5+): Spotlight with the most-decorated hero after 0:20. Only in group
            // booths, where everyone waits on the sheet; Solo takes as long as it likes.
            if controller.session.isGroup, !picking, !customising {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, 20 - Int(context.date.timeIntervalSince(opened)))
                    let clock = String(format: "0:%02d", left)
                    HStack(spacing: PKSpace.xs) {
                        PKGlyph("⏱")
                        Text("pk.layout.autoChoose \(clock)").monospacedDigit()
                    }
                    .pkFont(.label)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs)
                    .pkGlass(PKRadius.m)
                    .onChange(of: left) { _, value in
                        if value == 0 { choose() }
                    }
                }
            }
            if picking {
                pickSix
            } else {
                // iPad and Stage Manager (boards §8): the sheet on the left, the choices in a side panel.
                let wide = sizeClass == .regular
                let split = wide ? AnyLayout(HStackLayout(alignment: .center, spacing: 18)) : AnyLayout(VStackLayout(spacing: PKSpace.s))
                split {
                // The sheet takes every point the controls leave free (golden rule: use the whole screen).
                SheetView(template: template, shots: arranged, controller: controller)
                    .overlay { swapLayer }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                VStack(spacing: PKSpace.s) {
                // Template cards drawn from the real shots (boards 7.5): three glass cards, the chosen one ringed.
                HStack(spacing: PKSpace.xs) {
                    ForEach(SheetTemplate.allCases, id: \.self) { option in
                        Button { template = option; order = nil } label: {
                            VStack(spacing: PKSpace.xxs) {
                                SheetView(template: option, shots: SheetTemplate.arrange(shots: chosen, hero: heroShot), controller: controller)
                                    .frame(height: 70)
                                Text(LocalizedStringKey("pk.template." + String(describing: option.rawValue)))
                                    .pkFont(template == option ? .label : .caption)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(PKSpace.xs)
                            .pkGlass(PKRadius.s)
                            .overlay(RoundedRectangle(cornerRadius: PKRadius.s, style: .continuous)
                                .strokeBorder(template == option ? theme.pop : .clear, lineWidth: 2.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(LocalizedStringKey("pk.template." + String(describing: option.rawValue))))
                        .accessibilityAddTraits(template == option ? .isSelected : [])
                    }
                }
                // Hero shot: a glass panel with its label and a row of thumbnails.
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    PKSectionLabel("pk.hero")
                    HStack(spacing: PKSpace.xs) {
                        ForEach(chosen, id: \.self) { index in
                            Button { hero = index; order = nil } label: {
                                ShotCanvas(photo: controller.photo(index), items: controller.items(on: index), images: controller.images)
                                    .frame(height: 50)
                                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                                    .overlay(RoundedRectangle(cornerRadius: PKRadius.xs).strokeBorder(index == heroShot ? theme.pop : .white, lineWidth: 2.5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("pk.heroShot \(index + 1)"))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pkPanel(padding: PKSpace.s, radius: PKRadius.m)
                FriendsChoosing(controller: controller)
                // Customise and Make a postcard too? (boards "Customise the sheet", "Add a postcard to a session")
                // as compact pills, then the board's one full-width Done.
                HStack(spacing: PKSpace.xs) {
                    Button { customising = true } label: { Label("pk.sheet.customise", glyph: "✏︎").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                    Button { addingPostcard = true } label: { Label("pk.postcard.add", glyph: "✉︎").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("sheets.addPostcard")
                }
                .controlSize(.small)
                Button { choose() } label: {
                    Text("pk.done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pkPrimary)
                .accessibilityIdentifier("sheets.done")
                }
                .frame(maxWidth: wide ? 380 : .infinity)
                }
            }
        }
        .padding(.horizontal, PKSpace.s)
        .padding(.vertical, PKSpace.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fullScreenCover(isPresented: $addingPostcard, onDismiss: { opened = .now }) { Group { AddPostcardFlow(controller: controller).themed(theme) }.pkSheet(theme) }
        .sheet(isPresented: $customising, onDismiss: { opened = .now }) { Group { SheetCustomiser(controller: controller).presentationDetents([.medium]) }.pkSheet(theme) }
        .onChange(of: template, initial: true) { _, value in controller.shareSheetChoice(value) }
        .onAppear {
            let fallback = SheetTemplate.defaultChoice(decorationCounts: controller.doc.decorationCounts, shots: available)
            hero = hero ?? fallback.hero
            if available.count > 6 { picking = true; picks = Set(available.prefix(6)) }
            opened = .now
        }
    }

    /// Hold a shot and drag it onto another to swap them; the one in the first slot becomes the hero.
    private var swapLayer: some View {
        GeometryReader { box in
            let slots = template.layout.slots
            let w = box.size.width, h = box.size.height
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                if let dragFrom, slots.indices.contains(dragFrom) {
                    let r = slots[dragFrom]
                    RoundedRectangle(cornerRadius: w * 0.012).strokeBorder(theme.pop, style: StrokeStyle(lineWidth: 3, dash: [6, 4]))
                        .frame(width: r.width * w, height: r.height * h)
                        .offset(x: r.x * w, y: r.y * h)
                }
                Label("pk.sheet.dragSwap", glyph: "✋")
                    .pkFont(.micro)
                    .padding(.horizontal, PKSpace.xs).padding(.vertical, PKSpace.xxs)
                    .pkGlass(PKRadius.pill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(PKSpace.xs)
                    .opacity(dragFrom == nil ? 0.9 : 0)
                    .allowsHitTesting(false)
            }
            .gesture(
                LongPressGesture(minimumDuration: 0.25)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { value in
                        if case .second(true, let drag?) = value, dragFrom == nil {
                            dragFrom = slot(at: drag.startLocation, in: box.size)
                            if dragFrom != nil { BoothAudio.tap() }
                        }
                    }
                    .onEnded { value in
                        defer { dragFrom = nil }
                        guard case .second(true, let drag?) = value, let from = dragFrom ?? slot(at: drag.startLocation, in: box.size),
                              let to = slot(at: drag.location, in: box.size), from != to else { return }
                        var next = arranged
                        next.swapAt(from, to)
                        withAnimation(.spring(duration: 0.3)) { order = next; hero = next.first }
                        BoothAudio.tap(.medium)
                    }
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("pk.sheet.dragSwap"))
        .accessibilityHint(Text("pk.sheet.swapHint"))
        .accessibilityAction(named: Text("pk.sheet.swapHeroNext")) {
            // VoiceOver: move the next shot into the hero slot.
            guard arranged.count > 1 else { return }
            var next = arranged
            next.append(next.removeFirst())
            order = next
            hero = next.first
        }
    }

    /// The slot under a point on the big sheet, if it holds a shot.
    private func slot(at p: CGPoint, in size: CGSize) -> Int? {
        let slots = template.layout.slots
        return slots.indices.first { k in
            let r = slots[k]
            return k < arranged.count && p.x >= r.x * size.width && p.x <= (r.x + r.width) * size.width
                && p.y >= r.y * size.height && p.y <= (r.y + r.height) * size.height
        }
    }

    private var heroShot: Int {
        if let hero, chosen.contains(hero) { return hero }
        return SheetTemplate.defaultChoice(decorationCounts: controller.doc.decorationCounts, shots: chosen).hero
    }

    /// Pick six of eight (boards 7.5+): title at the top, four across, the count and Next in a glass panel at the bottom.
    private var pickSix: some View {
        VStack(spacing: PKSpace.s) {
            Text("pk.pickSix \(picks.count)").pkFont(.headline)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(available, id: \.self) { index in
                    let on = picks.contains(index)
                    Button {
                        if on { picks.remove(index) } else if picks.count < 6 { picks.insert(index) }
                    } label: {
                        ShotCanvas(photo: controller.photo(index), items: controller.items(on: index), images: controller.images)
                            .aspectRatio(ShotCanvas.aspect, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                            .overlay(RoundedRectangle(cornerRadius: PKRadius.xs).strokeBorder(on ? theme.pop : .white, lineWidth: on ? 2.5 : 1.5))
                            .overlay(alignment: .bottomTrailing) {
                                Text(verbatim: on ? "✓" : "").pkFont(.micro).foregroundStyle(.white)
                                    .frame(width: 22, height: 22)
                                    .background(on ? theme.pop : Color.white.opacity(0.7), in: Circle())
                                    .padding(PKSpace.xxs)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .layoutPriority(1)
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Text("pk.allSaved").pkFont(.caption)
                Button { picking = false; opened = .now } label: { Text("pk.next").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .disabled(picks.count != 6)
            }
            .pkPanel(padding: PKSpace.s, radius: PKRadius.l)
        }
    }
}

/// Customise the sheet (boards 7.5): the title, the frame colour and the lettering.
struct SheetCustomiser: View {
    let controller: SessionController
    @Environment(\.themePack) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { Group {
            // Board 7.5 "Customise the sheet": Frame colour swatches, the title field, then the lettering chips, in
            // one panel under the sheet.
            ScrollView {
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    PKSectionLabel("pk.sheet.frame")
                    HStack(spacing: PKSpace.xs) {
                        ForEach(0..<6, id: \.self) { k in
                            Button { controller.sheetFrame = k } label: {
                                Group {
                                    if k == 0 { LinearGradient(colors: [.white, theme.backgroundStops.first ?? .white], startPoint: .top, endPoint: .bottom) }
                                    else { SheetView.frameColours(theme)[k] }
                                }
                                .frame(maxWidth: .infinity).frame(height: 30)
                                .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: PKRadius.xs, style: .continuous)
                                    .strokeBorder(controller.sheetFrame == k ? theme.ink : theme.chipSoft, lineWidth: controller.sheetFrame == k ? 2.5 : 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("pk.sheet.frame"))
                            .accessibilityAddTraits(controller.sheetFrame == k ? .isSelected : [])
                        }
                    }
                    PKSectionLabel("pk.sheet.title")
                    TextField("pk.sheet.title", text: Bindable(controller).sheetTitle)
                        .pkField()
                        .onChange(of: controller.sheetTitle) { _, v in if v.count > 24 { controller.sheetTitle = String(v.prefix(24)) } }
                    PKSectionLabel("pk.sheet.lettering")
                    HStack(spacing: PKSpace.xxs) {
                        ForEach(SheetLettering.allCases) { style in
                            Button { controller.sheetLettering = style.rawValue } label: {
                                Text(style.title).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(PKChipStyle(selected: controller.sheetLettering == style.rawValue))
                            .accessibilityLabel(Text(style.title))
                            .accessibilityAddTraits(controller.sheetLettering == style.rawValue ? .isSelected : [])
                        }
                    }
                    Text("pk.sheet.swapHint").pkFont(.caption).pkSecondaryInk()
                }
                .pkPanel(padding: PKSpace.m, radius: PKRadius.l)
                .padding(.horizontal, PKSpace.s)
            }
            .navigationTitle("pk.sheet.customise").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("pk.done") { dismiss() } } }
        }.pkBackdrop() }
    }
}

/// The reveal (§7.6 and decisions): a printing moment, then the sheet; quick share, Save to Photos, More (system share
/// sheet), Print, and the share sizes. The first share of a group sheet shows a one-line note once.
struct RevealView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let controller: SessionController
    var social: SocialModel? = nil
    let done: () -> Void
    @State private var posting = false
    @Environment(\.themePack) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var printed = false
    /// The toast at the top after saving (boards "Saved"), and the two save problems.
    @State private var toast: LocalizedStringKey?
    @State private var photosDenied = false
    @State private var lowSpace: Int?
    @Environment(\.openURL) private var openURL
    @State private var shareSize: ShareSize = .sheet
    @AppStorage("pk.groupShareNoted") private var groupShareNoted = false

    @State private var showActions = false
    @State private var texting = false
    @State private var sharing: UIImage?
    @State private var lineNote = false
    @State private var wrapping = false
    @State private var animating = false
    @State private var showSpatial = false
    @State private var printOptions = false
    @State private var askingPhotos = false
    @State private var addingPostcard = false
    /// The finished sheet, rendered once (rendering it on every redraw is slow).
    @State private var sheetImage: UIImage?
    private var finished: UIImage? { sheetImage ?? controller.renderSheet() }

    /// Animated stickers play on the revealed sheet: the live sheet drawn over the printed picture (still under Reduce
    /// Motion, and for postcards, which keep their printed picture).
    @ViewBuilder
    private var liveStickers: some View {
        if !reduceMotion, controller.postcardChoice == nil, let choice = controller.sheetChoice, controller.hasMotion(on: choice.shots) {
            SheetView(template: choice.template, shots: choice.arranged,
                      controller: controller, live: true)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        ZStack {
            VStack(spacing: PKSpace.s) {
                // Board 7.6 "Printing": the title at the top, then the printer slot the sheet slides out of.
                if !printed {
                    Text("pk.printing").pkFont(.title)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)
                }
                printerSlot
                    .opacity(showActions ? 0 : 1)
                if let image = finished {
                    Image(uiImage: image).resizable().scaledToFit()
                        .overlay { if printed { liveStickers } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .layoutPriority(1)
                        .mask(alignment: .top) { Rectangle() }
                        .offset(y: printed || reduceMotion ? 0 : -500)
                        .opacity(printed || reduceMotion ? 1 : 0.9)
                        .shadow(radius: 10)
                        .clipped()
                        // The big reveal tilts the sheet a little while it has the screen to itself.
                        .rotationEffect(.degrees(printed && !showActions && !reduceMotion ? -2 : 0))
                        .padding(.horizontal, printed ? 0 : PKSpace.xl)
                }
                if showActions, sizeClass != .regular { actions }
            }
            .padding(.horizontal, PKSpace.s)
            .padding(.vertical, PKSpace.xs)
            // iPad and Stage Manager (boards §8): the actions in a side panel next to the sheet.
            .safeAreaInset(edge: .trailing) {
                if showActions, sizeClass == .regular {
                    ScrollView { actions.padding() }.frame(width: 380)
                }
            }
            if wrapping { wrapScreen }
            if printed, !showActions {
                if !reduceMotion { Confetti() }
                // Board "The big reveal": Ta-da! under the sheet, near the bottom of the screen.
                Text("pk.tada").popLettering(48)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, PKSpace.xl + PKSpace.l)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fullScreenCover(isPresented: $animating) { Group {
            if let image = finished {
                AnimatedSheetSheet(sheet: image, layout: controller.layoutKey, stickerFrames: { controller.renderStickerFrames() },
                                   moments: controller.slotMoments).themed(theme)
            }
        }.pkSheet(theme) }
        .fullScreenCover(isPresented: $showSpatial) { Group { SpatialSheet(photos: controller.spatialShots).themed(theme) }.pkSheet(theme) }
        .sheet(isPresented: $printOptions) { Group {
            if let image = finished {
                PrintOptionsSheet(image: image, layout: controller.layoutKey, back: controller.renderPostcardBack()).themed(theme)
            }
        }.pkSheet(theme) }
        .fullScreenCover(isPresented: $addingPostcard) { Group { AddPostcardFlow(controller: controller).themed(theme) }.pkSheet(theme) }
        .sheet(isPresented: $posting) { Group {
            if let social, let sheet = finished {
                PostSheetToCircle(social: social, sheet: sheet, isGroup: controller.session.isGroup,
                                  people: controller.session.participants, me: controller.me.id)
            }
        }.pkSheet(theme) }
        .sheet(isPresented: $texting) {
            if let image = finished { MessageComposer(image: image) { texting = false }.ignoresSafeArea() }
        }
        .sheet(item: Binding(get: { sharing.map(ShareItem.init) }, set: { sharing = $0?.image })) { item in
            ActivitySheet(items: [item.image]).presentationDetents([.medium, .large])
        }
        .overlay(alignment: .top) {
            // Boards "Saved" and "First group share": a glass banner across the top, over the sheet.
            if let toast {
                PKBanner(toast, systemImage: "checkmark.circle.fill")
                    .padding(.horizontal, PKSpace.m).padding(.top, PKSpace.xs)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if showActions, !wrapping, controller.session.isGroup, !groupShareNoted {
                PKBanner("pk.friendsInIt", systemImage: "person.2")
                    .padding(.horizontal, PKSpace.m).padding(.top, PKSpace.xs)
                    .transition(.opacity)
            }
        }
        .photosAddOnlyAsk(isPresented: $askingPhotos) { Task { await save() } }
        .alert("pk.saveDenied.title", isPresented: $photosDenied) {
            Button("pk.share") { sharing = finished }
            Button("pk.openSettings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("pk.close", role: .cancel) {}
        } message: { Text("pk.saveDenied.body") }
        .alert("pk.lowSpace.title", isPresented: Binding(get: { lowSpace != nil }, set: { if !$0 { lowSpace = nil } })) {
            Button("pk.share") { sharing = finished }
            Button("pk.close", role: .cancel) {}
        } message: { Text("pk.lowSpace \(lowSpace ?? 0)") }
        .onAppear { if sheetImage == nil { sheetImage = controller.renderSheet() } }
        .task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(reduceMotion ? .easeIn(duration: 0.4) : .spring(duration: 0.9, bounce: 0.25)) { printed = true }
            BoothSounds.shutter()
            BoothAudio.tap(.medium)
            // The sheet has the screen to itself for a moment before the buttons come in (boards §7.6).
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.easeOut(duration: 0.35)) { showActions = true }
            // Print chosen in the postcard designer opens Print straight away.
            if controller.printWhenRevealed {
                controller.printWhenRevealed = false
                printOptions = true
            }
        }
    }

    /// The printer slot (board "Printing"): a glass bar with a dark slit the sheet comes out of.
    private var printerSlot: some View {
        Capsule().fill(Color.black.opacity(0.75)).frame(height: 8)
            .padding(.horizontal, PKSpace.s)
            .frame(maxWidth: .infinity).frame(height: 30)
            .pkGlass(PKRadius.s)
            .overlay(RoundedRectangle(cornerRadius: PKRadius.s, style: .continuous).strokeBorder(theme.pop, lineWidth: 2))
            .padding(.horizontal, PKSpace.l)
            .accessibilityHidden(true)
    }

    /// That's a wrap (boards 7.5–7.6+): Pino and the title near the top, what was kept and what's gone in a glass panel
    /// at the bottom with Done inside it.
    private var wrapScreen: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ThemeDecor(pack: theme, opacity: 0.5).ignoresSafeArea()
            VStack(spacing: PKSpace.s) {
                Spacer(minLength: 0).frame(maxHeight: 60)
                Pino(pose: .heart, size: 110)
                Text("pk.wrap.title").popLettering(44)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: PKSpace.m)
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    Label("pk.wrap.kept", glyph: "✓")
                    if !controller.session.isGroup { Label("pk.wrap.deletedRaw", glyph: "✕") }
                    if controller.session.isGroup {
                        Label("pk.wrap.voice", glyph: "🔇")
                        Label("pk.wrap.server", glyph: "🔒")
                    }
                    Button(action: done) { Text("pk.backHome").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("wrap.home")
                }
                .pkFont(.bodyStrong)
                .frame(maxWidth: 520, alignment: .leading)
                .pkPanel(padding: PKSpace.m, radius: PKRadius.l)
            }
            .padding(.horizontal, PKSpace.m)
            .padding(.bottom, PKSpace.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .transition(.opacity)
    }

    /// Board 7.6 "Reveal": a Quick share panel (Story, LINE, Messages), Save to Photos full width, then More, Print
    /// and Animated in one row; the share sizes and the rest (circles, spatial, postcard, done) follow as compact pills.
    private var actions: some View {
        VStack(spacing: PKSpace.xs) {
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Text("pk.layout.quickShare").pkFont(.label)
                HStack(spacing: PKSpace.xs) {
                    // Instagram Story is always 9:16; LINE and Messages keep the 2:3 sheet; More uses the chosen size.
                    quick("pk.share.story", "camera.circle.fill", size: .story) { image in
                        if !QuickShare.instagramStory(image) { sharing = image }
                    }
                    quick("pk.share.line", "bubble.left.fill", size: .sheet) { image in
                        if QuickShare.line(image) { lineNote = true } else { sharing = image }
                    }
                    quick("pk.share.messages", "message.fill", size: .sheet) { image in
                        if QuickShare.canText { texting = true } else { sharing = image }
                    }
                }
                .labelStyle(StackedLabelStyle())
                if lineNote { Text("pk.share.linePaste").pkFont(.caption).pkSecondaryInk() }
            }
            .pkPanel(padding: PKSpace.s, radius: PKRadius.m)
            Button { if PhotosAsk.needed { askingPhotos = true } else { Task { await save() } } } label: {
                Label("pk.save", glyph: "⤓").frame(maxWidth: .infinity)
            }
            .buttonStyle(.pkPrimary)
            .accessibilityIdentifier("reveal.save")
            HStack(spacing: PKSpace.xs) {
                quick("pk.share.more", "⇪", size: shareSize) { image in sharing = image }
                Button { printOptions = true } label: { Label("pk.print", glyph: "⎙").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                Button { animating = true } label: { Label("pk.animated", glyph: "▶︎").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                    .accessibilityIdentifier("reveal.animated")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if controller.postcardChoice != nil {
                Text("pk.postcard.ecardHint").pkFont(.caption).pkSecondaryInk()
            } else if let image = finished {
                ShareSizeCards(sheet: image, selection: $shareSize, height: 54)
            }
            HStack(spacing: PKSpace.xs) {
                if social != nil {
                    Button { posting = true } label: { Label("pk.circles.postTo", systemImage: "person.3").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                }
                if !controller.spatialShots.isEmpty {
                    Button { showSpatial = true } label: { Label("pk.spatial", glyph: "⬚").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("reveal.spatial")
                }
                if controller.postcardChoice == nil {
                    Button { addingPostcard = true } label: { Label("pk.postcard.add", glyph: "✉︎").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("reveal.addPostcard")
                }
                Button { withAnimation { wrapping = true } } label: { Label("pk.wrap", glyph: "✓").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
            }
            .controlSize(.small)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func save() async {
        switch await controller.saveToPhotos() {
        case .saved(let shots):
            BoothAudio.tap()
            show("pk.saved \(shots)")
        case .denied: photosDenied = true
        case .lowSpace(let megabytes): lowSpace = megabytes
        case .failed: show("pk.saveFailed")
        }
    }

    private func show(_ message: LocalizedStringKey) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            withAnimation { toast = nil }
        }
    }

    private func quick(_ title: LocalizedStringKey, _ symbol: String, size: ShareSize, _ go: @escaping (UIImage) -> Void) -> some View {
        Button {
            groupShareNoted = true
            if let sheet = finished { go(SessionController.renderShare(sheet, size: size, theme: controller.theme)) }
        } label: {
            // Board glyph for More (⇪); Story, LINE and Messages keep their service symbols.
            Label { Text(title) } icon: {
                if symbol.contains(".") { Image(systemName: symbol) } else { PKGlyph(symbol) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.pkSecondary)
    }
}

private struct ShareItem: Identifiable {
    let image: UIImage
    var id: ObjectIdentifier { ObjectIdentifier(image) }
}

/// Icon over a short caption, so three actions fit one row at any text size.
struct StackedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 2) {
            configuration.icon.pkFont(.headline)
            configuration.title.pkFont(.micro).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// Share sizes as cards (boards 7.6 "Share sizes"): 2:3 sheet, 4:5 feed, 9:16 story, each showing the sheet on its
/// theme background, never cropped. Instagram Story always uses 9:16; LINE, Messages, Save and Print keep 2:3.
struct ShareSizeCards: View {
    let sheet: UIImage
    @Binding var selection: ShareSize
    var height: CGFloat = 64
    @Environment(\.themePack) private var theme

    var body: some View {
        HStack(alignment: .bottom, spacing: PKSpace.xs) {
            ForEach(ShareSize.allCases, id: \.self) { size in
                Button { selection = size } label: {
                    VStack(spacing: 2) {
                        card(size).frame(height: height)
                        Text(LocalizedStringKey("pk.size." + size.rawValue)).pkFont(.micro).lineLimit(1).minimumScaleFactor(0.7)
                        Text(verbatim: "\(size.pixelSize.width)×\(size.pixelSize.height)").pkFont(.micro).opacity(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey("pk.size." + size.rawValue)))
                .accessibilityAddTraits(selection == size ? .isSelected : [])
                .accessibilityHint(Text("pk.size.storyAuto"))
            }
        }
    }

    private func card(_ size: ShareSize) -> some View {
        let w = Double(size.pixelSize.width), h = Double(size.pixelSize.height)
        let f = size.sheetFrame()
        return GeometryReader { box in
            ZStack(alignment: .topLeading) {
                if size != .sheet { theme.background }
                Image(uiImage: sheet).resizable()
                    .frame(width: box.size.width * f.width / w, height: box.size.height * f.height / h)
                    .offset(x: box.size.width * f.x / w, y: box.size.height * f.y / h)
            }
        }
        .aspectRatio(w / h, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
        .overlay(RoundedRectangle(cornerRadius: PKRadius.xs)
            .strokeBorder(selection == size ? theme.pop : Color.white.opacity(0.7), lineWidth: selection == size ? 2.5 : 1.5))
    }
}

/// Print (boards 7.6 "Print on sticker paper"): 4×6 sticker paper with a cut line around each shot, or photo paper,
/// then AirPrint. Postcards print on photo paper, front then the address back.
struct PrintOptionsSheet: View {
    let image: UIImage
    let layout: String?
    var back: UIImage? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @AppStorage("pk.print.stickerPaper") private var stickerPaper = true

    private var isPostcard: Bool { layout?.hasPrefix("postcard.") ?? false }
    private var cutting: Bool { stickerPaper && !isPostcard }

    var body: some View {
        NavigationStack { Group {
            VStack(spacing: PKSpace.s) {
                Image(uiImage: image).resizable().scaledToFit()
                    .overlay { if cutting { cutLines } }
                    .shadow(radius: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                VStack(spacing: PKSpace.xs) {
                    if !isPostcard {
                        Picker("pk.print.paper", selection: $stickerPaper) {
                            Text("pk.print.sticker").tag(true)
                            Text("pk.print.photo").tag(false)
                        }
                        .adaptiveSegmented()
                    }
                    Text(LocalizedStringKey(isPostcard ? "pk.print.postcardNote" : cutting ? "pk.print.stickerNote" : "pk.print.photoNote"))
                        .pkFont(.caption).frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        let cuts = cutting ? SheetAnimator.slots(layout) : nil
                        let front = image, reverse = back
                        dismiss()
                        Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            SessionController.presentPrint(front, back: reverse, cutLines: cuts)
                        }
                    } label: { Label("pk.print.airPrint", glyph: "⎙").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("print.airPrint")
                }
                .padding(PKSpace.s).pkGlass(PKRadius.l)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(Text("pk.print")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } } }
        }.pkBackdrop() }
    }

    /// The cut lines as red dashes on screen, around each shot window.
    private var cutLines: some View {
        GeometryReader { box in
            let slots = SheetAnimator.slots(layout)
            ForEach(slots.indices, id: \.self) { k in
                let r = slots[k]
                RoundedRectangle(cornerRadius: box.size.width * 0.02)
                    .stroke(Color(hex: 0xE0315A), style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
                    .frame(width: r.width * box.size.width + 6, height: r.height * box.size.height + 6)
                    .position(x: (r.x + r.width / 2) * box.size.width, y: (r.y + r.height / 2) * box.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Photos is asked for add-only access in plain words before iOS asks (boards 7.6 "Save to Photos"): Pirikura only
/// adds pictures and never sees the library. Shown once, while iOS hasn't asked yet.
enum PhotosAsk {
    static var needed: Bool { PHPhotoLibrary.authorizationStatus(for: .addOnly) == .notDetermined }
}

extension View {
    /// The plain-words add-only ask; Continue runs `then`, which goes on to iOS's own prompt.
    func photosAddOnlyAsk(isPresented: Binding<Bool>, then: @escaping () -> Void) -> some View {
        alert("pk.photosAsk.title", isPresented: isPresented) {
            Button("pk.photosAsk.continue", action: then)
            Button("pk.photosAsk.notNow", role: .cancel) {}
        } message: {
            Text("pk.photosAsk.body")
        }
    }
}

/// The sheet title's lettering (boards 7.5 customise): Pop, Rounded, Handwritten or Neon. Built-in fonts only;
/// Japanese and Korean fall back to the system font in the same weight.
enum SheetLettering: String, CaseIterable, Identifiable {
    case pop, rounded, handwritten, neon
    var id: String { rawValue }
    var title: LocalizedStringKey { LocalizedStringKey("pk.lettering." + String(describing: rawValue)) }
}

struct SheetLetteringStyle: ViewModifier {
    let lettering: SheetLettering
    let size: CGFloat
    @Environment(\.themePack) private var theme

    @ViewBuilder
    func body(content: Content) -> some View {
        let edge = max(1, size * 0.06)
        switch lettering {
        case .pop:
            content.font(.system(size: size, weight: .black, design: .rounded)).foregroundStyle(.white)
                .shadow(color: theme.ink.opacity(0.85), radius: 0, x: edge, y: edge)
                .shadow(color: theme.ink.opacity(0.85), radius: 0, x: -edge, y: -edge)
        case .rounded:
            content.font(.system(size: size * 0.95, weight: .bold, design: .rounded)).foregroundStyle(.white)
        case .handwritten:
            content.font(.custom("Noteworthy-Bold", size: size * 1.05, relativeTo: .title)).foregroundStyle(.white)
        case .neon:
            content.font(.system(size: size * 0.95, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                .shadow(color: .white, radius: size * 0.08)
                .shadow(color: theme.pop2, radius: size * 0.25)
                .shadow(color: theme.pop2, radius: size * 0.45)
        }
    }
}

/// "Hana: Centre stage · Mei: Spotlight" (boards 7.5, group): what friends are choosing right now.
private struct FriendsChoosing: View {
    let controller: SessionController

    var body: some View {
        let choices = controller.friendsSheetChoices
        if !choices.isEmpty {
            choices.enumerated().reduce(Text(verbatim: "")) { line, entry in
                let (k, choice) = entry
                return line + Text(verbatim: (k == 0 ? "" : " · ") + choice.name + ": ")
                    + Text(LocalizedStringKey("pk.template." + choice.template.rawValue))
            }
            .pkFont(.label)
            .lineLimit(2)
            .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs)
            .pkGlass(PKRadius.pill)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("sheets.friendsChoosing")
        }
    }
}
