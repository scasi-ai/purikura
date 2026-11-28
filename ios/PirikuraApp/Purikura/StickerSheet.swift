import AVFoundation
import PhotosUI
import PirikuraCore
import SwiftUI
import Vision

/// Rakugaki's sticker tool, built for the booth: packs of purikura stamps and word stickers, the emoji keyboard
/// (emoji, Genmoji, Memoji and system stickers), your saved stickers, and cut-outs made from the booth camera, a
/// photo or another shot. Every sticker can take a finish (outline, shadow, shiny, puffy, comic).
struct PurikuraStickerSheet: View {
    let controller: SessionController
    let shot: Int
    var startOn: Tab = .packs
    let placed: (RakugakiDocument.Item, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var tab: Tab = .packs
    @State private var finish: StickerEffect = .none
    /// Animated stickers: "auto" (the default; every sticker moves when placed, pack stickers with their own motion),
    /// "still" (shown as None), or one motion for any sticker.
    @State private var motionChoice = "auto"
    @State private var mine: [URL] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var scanning = false
    @State private var cutouts: [Data] = []
    @State private var working = false
    @State private var note: LocalizedStringKey?

    /// Boards 7.4c: Stickers · Emoji · Genmoji · Mine · 3D · Scan.
    enum Tab: String, CaseIterable, Identifiable { case packs, keyboard, genmoji, mine, threeD, make; var id: String { rawValue } }

    var body: some View {
        NavigationStack { Group {
            // Boards 7.4c: the tab track first, then the tab's own pills and grid, with the finish and motion
            // choices along the bottom.
            VStack(spacing: PKSpace.s) {
                PKSegmented(selection: $tab, options: Tab.allCases.map { (value: $0, title: LocalizedStringKey("pk.stickers.tab." + $0.rawValue)) })
                Group {
                    switch tab {
                    case .packs: packs
                    case .keyboard: keyboard
                    case .genmoji: genmoji
                    case .mine: mineGrid
                    case .threeD: threeD
                    case .make: make
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .layoutPriority(1)
                if working { ProgressView() }
                if let note { Text(note).pkFont(.caption).pkSecondaryInk() }
                if puffing { Text("pk.stickers.puffyHint").pkFont(.caption).pkSecondaryInk().frame(maxWidth: .infinity, alignment: .leading) }
                finishRow
                StickerMotionPicker(selection: $motionChoice)
            }
            .padding(.horizontal)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle("pk.tool.stickers").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("pk.done") { dismiss() }.accessibilityIdentifier("stickers.done") } }
            .onAppear { loadMine(); if !started { started = true; tab = startOn } }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { await cutOut(data) }
                    photoItem = nil
                }
            }
            .fullScreenCover(isPresented: $scanning) { Group {
                ScanCamera(camera: controller.camera, shotNumber: shot + 1) { data, effect in
                    scanning = false
                    if let data { placeImage(data, save: true, effect: effect) }
                }
            }.pkSheet(theme) }
        }.pkBackdrop() }
    }

    // MARK: Finish

    /// Puffed-up placing (the "3D" toggle): pack stickers, drawn stickers, emoji and Genmoji go on as 3D objects.
    @AppStorage("pk.stickers.puffy") private var puffy = false
    private var puffing: Bool { puffy && [Tab.packs, .keyboard, .genmoji].contains(tab) }

    private var finishRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PKSpace.xs) {
                if [Tab.packs, .keyboard, .genmoji].contains(tab) {
                    Button { puffy.toggle() } label: {
                        Label("pk.stickers.puffy", glyph: "🧊").pkChip(selected: puffy, accent: theme.pop2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(puffy ? .isSelected : [])
                    .accessibilityIdentifier("stickers.puffy")
                    Divider().frame(height: 18)
                }
                ForEach(StickerEffect.allCases) { effect in
                    Button { finish = effect } label: {
                        Text(LocalizedStringKey("stickers.effect." + effect.rawValue)).pkChip(selected: finish == effect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .accessibilityLabel(Text("stickers.effect"))
    }

    // MARK: Packs

    static let packs: [(title: LocalizedStringKey, items: [String])] = [
        ("pk.stickers.pack.kawaii", ["🎀", "💖", "✨", "🌸", "🦄", "🍓", "🧸", "🐰", "🐱", "🌈", "⭐️", "💫", "🫧", "🍒", "🐣", "🌷"]),
        ("pk.stickers.pack.faces", ["😍", "🥰", "😜", "🤪", "😎", "🥺", "😘", "🤩", "😝", "🙈", "😇", "🤭", "😳", "🫶", "✌️", "👑"]),
        ("pk.stickers.pack.hearts", ["❤️", "🩷", "🧡", "💛", "💚", "🩵", "💙", "💜", "🤍", "💕", "💞", "💘", "💝", "💗", "💓", "❣️"]),
        ("pk.stickers.pack.sparkle", ["✨", "⭐️", "🌟", "💫", "⚡️", "🔥", "💥", "🎉", "🎊", "🪩", "💎", "🌙", "☀️", "🌠", "🎇", "🫧"]),
        ("pk.stickers.pack.treats", ["🍰", "🧁", "🍩", "🍓", "🍑", "🍒", "🧋", "🍡", "🍭", "🍬", "🍦", "🍪", "🍫", "🍙", "🍣", "🥤"]),
        ("pk.stickers.pack.party", ["🎂", "🎈", "🎁", "🥳", "🎤", "🎧", "📸", "💌", "🎮", "🛍️", "💅", "💄", "🕶️", "👒", "🎓", "🏆"]),
    ]

    static let words = ["LOVE", "BFF", "HAPPY", "OMG", "YAY", "CUTE", "BEST DAY", "♡♡♡", "最高", "かわいい", "ずっ友", "大好き", "盛れた", "ありがとう", "사랑해", "최고"]

    /// Pack sub-pills (boards 7.4c): every pack, words, speech bubbles, full-photo frames and date stamps.
    @State private var pack = "all"

    private var packs: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: PKSpace.xs) {
                    ForEach(["all"] + StickerArt.Pack.allCases.map(\.rawValue) + ["words", "bubbles", "frames", "date"], id: \.self) { key in
                        Button { pack = key } label: {
                            Text(LocalizedStringKey("pk.stickers.sub." + key)).pkChip(selected: pack == key, accent: theme.pop2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    if let art = StickerArt.Pack(rawValue: pack) {
                        StickerArtGrid(pack: art, tap: { png, id in placeImage(png, save: false, art: id) }, tapKey: puffing ? { (key: String) in placeArt(art, key) } : nil)
                    } else {
                        switch pack {
                        case "words":
                            FlowWords(words: Self.words) { word in placed(controller.decorate(.text(word, style: "bubble"), on: shot, motion: motion(.wiggle)), nil) }
                        case "bubbles":
                            FlowWords(words: Self.bubbles) { word in placed(controller.decorate(.text(word, style: "outline"), on: shot, motion: motion(.pulse)), nil) }
                        case "frames":
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 10)], spacing: 10) {
                                ForEach(FrameArt.Kind.allCases, id: \.self) { kind in
                                    Button {
                                        if let png = FrameArt.png(kind, theme: theme) {
                                            let ref = controller.storeImage(png)
                                            // A frame covers the whole shot: an image item is 30% wide, so scale it up.
                                            let item = controller.decorate(.image(ref), on: shot, motion: motion(.shimmer))
                                            controller.edit { _ = $0.transform(item.id, on: shot, center: .center, scale: 1 / 0.3, rotation: 0, by: $1) }
                                            placed(item, nil)
                                        }
                                    } label: {
                                        if let png = FrameArt.png(kind, theme: theme, side: 120), let image = UIImage(data: png) {
                                            Image(uiImage: image).resizable().scaledToFit().frame(height: 96)
                                                .background(theme.chipSoft, in: RoundedRectangle(cornerRadius: PKRadius.xs))
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        case "date":
                            FlowWords(words: Self.dateStamps) { word in placed(controller.decorate(.text(word, style: "stamp"), on: shot, motion: motion(.float)), nil) }
                        default:
                            ForEach(Self.packs.indices, id: \.self) { k in
                                Text(Self.packs[k].title).pkFont(.label)
                                // Boards packs1: five to a row, each in its own glass cell.
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.xs), count: 5), spacing: PKSpace.xs) {
                                    ForEach(Self.packs[k].items, id: \.self) { glyph in
                                        Button { placeEmoji(glyph) } label: {
                                            Text(verbatim: glyph).font(.system(size: 28))
                                                .frame(maxWidth: .infinity, minHeight: 44)
                                                .padding(.vertical, PKSpace.xxs)
                                                .pkGlass(PKRadius.s)
                                        }
                                            .buttonStyle(.plain)
                                            .contextMenu {
                                                Button { pin(glyph) } label: {
                                                    Label(LocalizedStringKey(pinned.contains(glyph) ? "pk.stickers.unpin" : "pk.stickers.pin"), systemImage: "pin")
                                                }
                                            }
                                    }
                                }
                            }
                            // Pirikura's own drawn packs (StickerArt.swift); finishes apply like any image sticker.
                            ForEach(StickerArt.Pack.allCases) { art in
                                Text(LocalizedStringKey("pk.stickers.sub." + art.rawValue)).pkFont(.label)
                                StickerArtGrid(pack: art, tap: { png, id in placeImage(png, save: false, art: id) }, tapKey: puffing ? { (key: String) in placeArt(art, key) } : nil)
                            }
                            Text("pk.stickers.pack.words").pkFont(.label)
                            FlowWords(words: Self.words) { word in placed(controller.decorate(.text(word, style: "bubble"), on: shot, motion: motion(.wiggle)), nil) }
                        }
                    }
                }
            }
        }
    }

    @AppStorage("pk.favourites") private var favouritesRaw = "🦄,💖,✨"
    private var pinned: [String] { favouritesRaw.split(separator: ",").map(String.init) }

    /// Long-press a sticker to pin it to the rakugaki bar (up to six).
    private func pin(_ glyph: String) {
        var list = pinned
        if let k = list.firstIndex(of: glyph) { list.remove(at: k) } else { list.insert(glyph, at: 0) }
        favouritesRaw = list.prefix(6).joined(separator: ",")
    }

    static let bubbles = ["!", "!?", "♡", "えっ", "わーい", "キャー", "WOW", "LOL", "ㅋㅋ", "zzz", "♪", "…"]

    static var dateStamps: [String] {
        let now = Date.now
        return [now.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)),
                now.formatted(.dateTime.month(.abbreviated).day()),
                now.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits)).replacingOccurrences(of: "/", with: "."),
                now.formatted(.dateTime.weekday(.wide)),
                "'" + now.formatted(.dateTime.year(.twoDigits))]
    }

    // MARK: Keyboard

    private var keyboard: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            EmojiStickerField { items in
                for item in items {
                    switch item {
                    case let .emoji(value): placeEmoji(value)
                    case let .image(data, _): placeImage(data, save: true)
                    }
                }
            }
            .frame(height: 64)
            Text("pk.stickers.keyboardHint").pkFont(.caption)
            Button {
                if let image = UIPasteboard.general.image, let png = image.pngData() { placeImage(png, save: true) }
                else if let text = UIPasteboard.general.string { text.filter { !$0.isWhitespace }.forEach { placeEmoji(String($0)) } }
            } label: { Label("pk.stickers.paste", systemImage: "doc.on.clipboard") }
            .buttonStyle(.pkSecondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: Genmoji

    /// Genmoji come from the emoji keyboard (Apple's own maker); where Apple Intelligence can make images, a sticker
    /// can also be described here.
    private var genmoji: some View {
        List {
            Section {
                EmojiStickerField { items in
                    for item in items {
                        switch item {
                        case let .emoji(value): placeEmoji(value)
                        case let .image(data, _): placeImage(data, save: true)
                        }
                    }
                }
                .frame(height: 64)
            } footer: { Text("pk.stickers.genmojiHint") }
            .panelRows()
            AppleStickerMaker(reference: controller.photo(shot)?.cgImage) { data in placeImage(data, save: true) }
            if !AppleImageMaker.isAvailable { Text("pk.stickers.genmojiFallback").pkFont(.caption) }
        }
        .purikuraForm()
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: 3D

    @State private var make3DNote = false

    /// Boards 7.4e "Choose a 3D sticker": the theme pack and your own 3D scans. Making a scan takes minutes, so it
    /// happens in My stickers, outside the timer (owner decision); "Make one" says where.
    private var threeD: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                // Pino, the brand budgie, first (owner decision, 28 Nov).
                Text("pk.pino").pkFont(.label)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(Pino3D.stickerPoses) { pose in
                        let ref = ThreeDRef.pinoRef(pose)
                        Button { placed(controller.decorate(.model3D(ref), on: shot), nil) } label: {
                            ThreeDTurntable(ref: ref)
                                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                .pkGlass(PKRadius.s)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(pose.title))
                        .accessibilityIdentifier("stickers.3d.pino." + pose.rawValue)
                    }
                }
                // The music bears (owner request): singing and dancing, with notes; they move on the canvas.
                Text("pk.threeD.bears").pkFont(.label).padding(.top, PKSpace.xs)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(Bear3D.Pose.allCases) { pose in
                        let ref = ThreeDRef.bearRef(pose)
                        Button { placed(controller.decorate(.model3D(ref), on: shot), nil) } label: {
                            ThreeDTurntable(ref: ref)
                                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                .pkGlass(PKRadius.s)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(pose.title))
                        .accessibilityIdentifier("stickers.3d.bear." + pose.rawValue)
                    }
                }
                petGroup(.cat, title: "pk.threeD.cats", poses: Pet3D.catPoses, coats: Pet3D.catCoats, coat: $catCoat)
                petGroup(.dog, title: "pk.threeD.dogs", poses: Pet3D.dogPoses, coats: Pet3D.dogCoats, coat: $dogCoat)
                petGroup(.bunny, title: "pk.threeD.bunnies", poses: Pet3D.bunnyPoses, coats: Pet3D.bunnyCoats, coat: $bunnyCoat)
                petGroup(.panda, title: "pk.threeD.pandas", poses: Pet3D.pandaPoses, coats: Pet3D.pandaCoats, coat: $pandaCoat)
                Text("pk.threeD.pack").pkFont(.label).padding(.top, PKSpace.xs)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(ThreeDPack.allCases) { shape in
                        let ref = shape.ref(theme)
                        Button { placed(controller.decorate(.model3D(ref), on: shot), nil) } label: {
                            ThreeDTurntable(ref: ref)
                                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                .pkGlass(PKRadius.s)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(shape.title))
                        .accessibilityIdentifier("stickers.3d." + shape.rawValue)
                    }
                }
                // Every drawn sticker, puffed up, grouped by pack.
                ForEach(StickerArt.Pack.allCases) { art in
                    Text(LocalizedStringKey("pk.stickers.sub." + art.rawValue)).pkFont(.label).padding(.top, PKSpace.xs)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(art.keys, id: \.self) { key in
                            let ref = ThreeDRef.artRef(art, key, theme: theme)
                            Button { placed(controller.decorate(.model3D(ref), on: shot), nil) } label: {
                                ThreeDTurntable(ref: ref)
                                    .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                    .pkGlass(PKRadius.s)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(art.title(key)))
                            .accessibilityIdentifier("stickers.3d." + art.rawValue + "." + key)
                        }
                    }
                }
                Text("pk.threeD.scans").pkFont(.label).padding(.top, PKSpace.xs)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(mine.filter { $0.lastPathComponent.hasPrefix("3d-") }, id: \.self) { file in
                        if let image = UIImage(contentsOfFile: file.path) {
                            let name = file.deletingPathExtension().lastPathComponent
                            Button {
                                if ThreeDScans.modelURL(name) != nil {
                                    let ref = ThreeDRef.scanRef(name)
                                    placed(controller.decorate(.model3D(ref), on: shot), nil)
                                } else if let data = try? Data(contentsOf: file) {
                                    placeImage(data, save: false) // an older flat 3D picture
                                }
                            } label: {
                                Image(uiImage: image).resizable().scaledToFit().padding(PKSpace.xs)
                                    .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                    .pkGlass(PKRadius.s)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("pk.threeD"))
                        }
                    }
                    Button { make3DNote = true } label: {
                        VStack(spacing: 2) { Image(systemName: "plus").pkFont(.headline); Text("pk.threeD.makeOne").pkFont(.micro) }
                            .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                            .pkGlass(PKRadius.s)
                    }
                    .buttonStyle(.plain)
                }
                Text(make3DNote ? "pk.stickers.threeDHint" : "pk.threeD.placeHint").pkFont(.caption).padding(.top, PKSpace.xs)
            }
        }
    }

    @State private var catCoat: Pet3D.Coat = .tabby
    @State private var dogCoat: Pet3D.Coat = .shiba
    @State private var bunnyCoat: Pet3D.Coat = .snow
    @State private var pandaCoat: Pet3D.Coat = .panda

    /// Cats or dogs in 3D: a row of coats (or breeds), then every pose in the chosen one.
    private func petGroup(_ species: Pet3D.Species, title: LocalizedStringKey, poses: [Pet3D.Pose], coats: [Pet3D.Coat],
                          coat: Binding<Pet3D.Coat>) -> some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            HStack(spacing: PKSpace.xs) {
                Text(title).pkFont(.label)
                Spacer(minLength: 4)
                ForEach(coats) { option in
                    Button { coat.wrappedValue = option } label: {
                        Circle().fill(option.swatch).frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(coat.wrappedValue == option ? theme.pop : theme.ink.opacity(0.25),
                                                           lineWidth: coat.wrappedValue == option ? 3 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(option.title))
                    .accessibilityAddTraits(coat.wrappedValue == option ? .isSelected : [])
                }
            }
            .padding(.top, PKSpace.xs)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(poses) { pose in
                    let ref = ThreeDRef.petRef(species, pose, coat.wrappedValue)
                    Button { placed(controller.decorate(.model3D(ref), on: shot), nil) } label: {
                        ThreeDTurntable(ref: ref)
                            .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                            .pkGlass(PKRadius.s)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(Pet3D.title(species, pose)))
                    .accessibilityIdentifier("stickers.3d.\(species.rawValue).\(pose.rawValue)")
                }
            }
        }
    }

    // MARK: Mine

    private var mineGrid: some View {
        ScrollView {
            if mine.isEmpty { Text("pk.stickers.mineEmpty").pkFont(.caption).padding(.top, PKSpace.l) }
            // Boards mine1: four to a row, square glass cells.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.xs), count: 4), spacing: PKSpace.xs) {
                ForEach(mine.filter { !$0.lastPathComponent.hasPrefix("3d-") }, id: \.self) { file in
                    if let image = UIImage(contentsOfFile: file.path) {
                        Button { if let data = try? Data(contentsOf: file) { placeImage(data, save: false) } } label: {
                            Image(uiImage: image).resizable().scaledToFit().padding(PKSpace.xs)
                                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                .pkGlass(PKRadius.s)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func loadMine() {
        guard let folder = PirikuraAppGroup.stickers else { mine = []; return }
        mine = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    // MARK: Make (scan and cut out)

    private var make: some View {
        List {
            Section {
                Button { scanning = true } label: { Label("pk.stickers.scanCamera", glyph: "⌗") }
                    .accessibilityIdentifier("stickers.scan")
                PhotosPicker(selection: $photoItem, matching: .images) { Label("pk.stickers.fromPhoto", glyph: "🖼") }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(controller.shotIndices, id: \.self) { index in
                            Button {
                                Task { if let data = controller.originalPhoto(index) { await cutOut(data) } }
                            } label: {
                                if let image = controller.photo(index) {
                                    Image(uiImage: image).resizable().scaledToFill().frame(width: 48, height: 64).clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("pk.stickers.fromShot \(index + 1)"))
                        }
                    }
                }
            } header: { Text("pk.stickers.cutOut") } footer: { Text("pk.stickers.cutOutHint") }
            .panelRows()
            if !cutouts.isEmpty {
                Section("pk.stickers.tapToPlace") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: PKSpace.s) {
                            ForEach(cutouts.indices, id: \.self) { k in
                                Button { placeImage(cutouts[k], save: true) } label: {
                                    if let image = UIImage(data: cutouts[k]) {
                                        Image(uiImage: image).resizable().scaledToFit().frame(height: 120)
                                            .background(theme.chip.opacity(0.5), in: RoundedRectangle(cornerRadius: PKRadius.s))
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .panelRows()
            }
            AppleStickerMaker(reference: controller.photo(shot)?.cgImage) { data in placeImage(data, save: true) }
            PlaygroundSection(reference: controller.photo(shot), useReference: .constant(false), presented: $playground, working: $working) { data in
                placeImage(data, save: true)
            }
        }
        .purikuraForm()
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    @State private var playground = false
    @State private var started = false

    /// Every person or object Vision finds, each on its own, then all together.
    private func cutOut(_ data: Data) async {
        working = true; note = nil
        let found = await Task.detached(priority: .userInitiated) { StickerLift.instances(data) }.value
        working = false
        cutouts = found
        if found.isEmpty { note = "pk.stickers.nothingFound" }
    }

    // MARK: Placing

    private func placeEmoji(_ glyph: String) {
        if puffing, finish == .none {
            // The same emoji draws the same on every phone, so friends see the 3D sticker too.
            placed(controller.decorate(.model3D(ThreeDRef.glyphRef(glyph)), on: shot), nil)
        } else if finish == .none {
            placed(controller.decorate(.sticker(glyph), on: shot, motion: motion(.bounce)), glyph)
        } else if let png = StickerLift.png(emoji: glyph) {
            placeImage(png, save: false)
        }
    }

    /// `art` is a drawn pack sticker's id ("pack/key"), so its parts can move once placed.
    /// `effect` overrides the sheet's finish (the scan camera picks its own).
    private func placeImage(_ data: Data, save: Bool, art: String? = nil, effect: StickerEffect? = nil) {
        if save { StickerShelf.save(data); loadMine() }
        var out = data
        let finish = effect ?? self.finish
        if finish != .none, let image = UIImage(data: data), let png = StickerEffects.render(image, effect: finish).pngData() { out = png }
        if puffing {
            // Puffed up from the sticker's own picture (Genmoji, pasted and finished stickers).
            let ref = controller.storeImage(out)
            placed(controller.decorate(.model3D(ThreeDRef.puffRef(ref)), on: shot), nil)
        } else {
            placed(controller.decorate(image: out, on: shot, motion: StickerMotion.choose(motionChoice, art: art),
                                       art: art.map { $0 + "/" + finish.rawValue }), nil)
        }
    }

    /// A drawn sticker in 3D: by its pack and key when it has no finish (drawn the same on every phone).
    private func placeArt(_ art: StickerArt.Pack, _ key: String) {
        if finish == .none {
            placed(controller.decorate(.model3D(ThreeDRef.artRef(art, key, theme: theme)), on: shot), nil)
        } else if let png = StickerArt.png(art, key, theme: theme) {
            placeImage(png, save: false, art: art.rawValue + "/" + key)
        }
    }

    /// The chosen motion for anything that isn't a drawn pack sticker; `fallback` is what "auto" plays for it.
    private func motion(_ fallback: StickerMotion) -> String? { StickerMotion.choose(motionChoice, art: nil, fallback: fallback) }
}

/// Word stickers in a wrapping row.
private struct FlowWords: View {
    let words: [String]
    let tap: (String) -> Void
    @Environment(\.themePack) private var theme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
            ForEach(words, id: \.self) { word in
                Button { tap(word) } label: {
                    Text(verbatim: word).pkFont(.bodyStrong).lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, PKSpace.xs).padding(.vertical, PKSpace.xs).frame(maxWidth: .infinity)
                        .background(.white, in: Capsule()).overlay(Capsule().strokeBorder(theme.pop, lineWidth: 2))
                        .foregroundStyle(theme.pop)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Cut-outs and emoji images for stickers, all on the phone.
enum StickerLift {
    static func instances(_ data: Data) -> [Data] {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return [] }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: CGImagePropertyOrientation(image.imageOrientation))
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first else { return [] }
        var out: [Data] = []
        let all = observation.allInstances
        func cut(_ set: IndexSet) -> Data? {
            guard let buffer = try? observation.generateMaskedImage(ofInstances: set, from: handler, croppedToInstancesExtent: true),
                  let lifted = GPU.cgImage(CIImage(cvPixelBuffer: buffer)), let png = UIImage(cgImage: lifted).pngData() else { return nil }
            return StickerImport.png(fromGlyphImage: png, maxSide: 900)
        }
        if all.count > 1 { for index in all { if let one = cut(IndexSet(integer: index)) { out.append(one) } } }
        if let together = cut(all) { out.append(together) }
        return out
    }

    static func png(emoji: String, side: CGFloat = 320) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let text = emoji as NSString
        let font = UIFont.systemFont(ofSize: side * 0.8)
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            let bounds = text.size(withAttributes: [.font: font])
            text.draw(at: CGPoint(x: (side - bounds.width) / 2, y: (side - bounds.height) / 2), withAttributes: [.font: font])
        }
    }
}

/// Scan (boards scan1 and scan2): the booth's own running camera (a second camera session can't start while it runs),
/// switched to the back camera while open. Things the camera can lift glow live; tap one to lift just that one, then
/// pick a finish and add it to the shot, or rescan.
struct ScanCamera: View {
    let camera: CameraController
    var shotNumber = 1
    /// The lifted sticker (nil: closed without one) and the finish picked for it.
    let done: (Data?, StickerEffect) -> Void
    @Environment(\.themePack) private var theme
    @State private var model = ScanGlowModel()
    @State private var previousTap: (@Sendable (CIImage) -> Void)?
    @State private var startedOn: AVCaptureDevice.Position?
    @State private var busy = false
    @State private var lifted: Data?
    @State private var finish: StickerEffect = .none
    @State private var shown: UIImage?
    @State private var note: LocalizedStringKey?

    var body: some View {
        Group {
            if lifted != nil { result } else { looking }
        }
        .task {
            guard startedOn == nil else { return }
            // The camera is off on the menu and in rakugaki; it runs only while scanning.
            await camera.start()
            startedOn = camera.position
            previousTap = camera.frameTap
            let glow = SubjectGlow(model: model)
            camera.frameTap = { frame in glow.offer(frame) }
            if camera.position == .front { await camera.toggle() }
        }
        .onDisappear {
            camera.frameTap = previousTap
            let back = startedOn.map { camera.position != $0 } ?? false
            Task {
                if back { await camera.toggle() }
                camera.stop()
            }
        }
    }

    // MARK: Looking (scan1)

    private var looking: some View {
        ZStack {
            GeometryReader { box in
                ZStack {
                    Color.black
                    if camera.previewRenderer.isAvailable { CameraPreview(renderer: camera.previewRenderer) }
                    if let glow = model.image, model.size.width > 0, model.size.height > 0 {
                        Image(decorative: glow, scale: 1).resizable()
                            .aspectRatio(model.size.width / model.size.height, contentMode: .fill)
                            .frame(width: box.size.width, height: box.size.height)
                            .clipped()
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in lift(at: normalised(location, in: box.size)) }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(Text("pk.scan.tapHint"))
            }
            .ignoresSafeArea()
            VStack {
                HStack {
                    Button("pk.close") { done(nil, .none) }.buttonStyle(.pkSecondary)
                    Spacer()
                    Button { Task { await camera.toggle() } } label: { Label("pk.camera.flip", systemImage: "arrow.triangle.2.circlepath.camera") }
                        .buttonStyle(.pkSecondary).accessibilityLabel(Text("pk.camera.flip"))
                }
                Spacer()
                if busy { ProgressView().padding(PKSpace.s).pkGlass(PKRadius.m) }
                Text(note ?? "pk.scan.tapHint").pkFont(.bodyStrong).padding(PKSpace.s).pkGlass(PKRadius.m)
                Button { lift(at: nil) } label: {
                    Circle().fill(.white).frame(width: 76, height: 76).overlay(Circle().strokeBorder(.black.opacity(0.2), lineWidth: 4).padding(PKSpace.xxs))
                }
                .disabled(busy)
                .accessibilityLabel(Text("pk.stickers.scanShutter"))
                .accessibilityIdentifier("scan.shutter")
                .padding(.bottom, PKSpace.l)
            }
            .padding()
        }
    }

    /// A tap on the full-screen, aspect-filled preview as a point in the frame (0...1, top-left origin).
    private func normalised(_ location: CGPoint, in view: CGSize) -> CGPoint? {
        let frame = model.size
        guard frame.width > 0, frame.height > 0, view.width > 0, view.height > 0 else { return nil }
        let scale = max(view.width / frame.width, view.height / frame.height)
        let shown = CGSize(width: frame.width * scale, height: frame.height * scale)
        let x = (location.x - (view.width - shown.width) / 2) / shown.width
        let y = (location.y - (view.height - shown.height) / 2) / shown.height
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }

    /// Takes a full-resolution photo and lifts the subject under `point` (the biggest one for the shutter).
    private func lift(at point: CGPoint?) {
        guard !busy else { return }
        busy = true
        note = nil
        Task {
            let photo = try? await camera.capture()
            var picked: Data?
            if let photo {
                picked = await Task.detached(priority: .userInitiated) { ScanLift.lift(photo, at: point) }.value
            }
            busy = false
            if let picked {
                lifted = picked
                finish = .none
                refresh()
                BoothAudio.tap()
            } else {
                note = "pk.stickers.nothingFound"
            }
        }
    }

    // MARK: Finish and add (scan2)

    private var result: some View {
        VStack(spacing: PKSpace.m) {
            Text("pk.scan.lifted").pkFont(.title).foregroundStyle(theme.ink)
            Group {
                if let shown { Image(uiImage: shown).resizable().scaledToFit() } else { ProgressView() }
            }
            .padding(PKSpace.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            .pkGlass(PKRadius.l)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: PKSpace.xs) {
                    ForEach(StickerEffect.allCases) { effect in
                        Button { finish = effect; refresh() } label: {
                            Text(LocalizedStringKey("stickers.effect." + effect.rawValue)).pkChip(selected: finish == effect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(finish == effect ? .isSelected : [])
                    }
                }
            }
            HStack(spacing: PKSpace.s) {
                Button { lifted = nil; shown = nil } label: { Label("pk.scan.rescan", glyph: "↺").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                    .accessibilityIdentifier("scan.rescan")
                Button { done(lifted, finish) } label: { Text("pk.scan.addToShot \(shotNumber)").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("scan.add")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background.ignoresSafeArea())
    }

    private func refresh() {
        guard let lifted, let image = UIImage(data: lifted) else { shown = nil; return }
        shown = finish == .none ? image : StickerEffects.render(image, effect: finish)
    }
}

/// The live glow over things the scan camera can lift.
@Observable @MainActor
final class ScanGlowModel {
    var image: CGImage?
    /// The preview frame's size, to line the glow up with the aspect-filled preview.
    var size: CGSize = .zero
}

/// Runs Vision's foreground instance mask on preview frames about four times a second, on its own queue so the camera
/// never waits, and turns the mask into a soft white fill with a pink glowing edge.
final class SubjectGlow: @unchecked Sendable {
    private let queue = DispatchQueue(label: "pirikura.scan.glow", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var last: CFTimeInterval = 0
    private let model: ScanGlowModel

    init(model: ScanGlowModel) { self.model = model }

    func offer(_ frame: CIImage) {
        let now = CACurrentMediaTime()
        lock.lock()
        if busy || now - last < 0.25 { lock.unlock(); return }
        busy = true
        last = now
        lock.unlock()
        nonisolated(unsafe) let image = frame
        queue.async { [self] in
            nonisolated(unsafe) let glow = Self.glow(image)
            let size = image.extent.size
            let model = model
            Task { @MainActor in
                model.image = glow
                model.size = size
            }
            lock.lock()
            busy = false
            lock.unlock()
        }
    }

    static func glow(_ frame: CIImage) -> CGImage? {
        let longest = max(frame.extent.width, frame.extent.height)
        guard longest > 0 else { return nil }
        let scale = 384 / longest
        let small = frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let handler = VNImageRequestHandler(ciImage: small)
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first,
              !observation.allInstances.isEmpty else { return nil }
        // Instance labels (1, 2, ...) become white where anything can be lifted.
        let labels = CIImage(cvPixelBuffer: observation.instanceMask)
        let mask = labels.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 255, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 255, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 255, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ]).applyingFilter("CIColorClamp")
        let extent = labels.extent
        func tinted(_ alpha: CIImage, r: CGFloat, g: CGFloat, b: CGFloat, strength: CGFloat) -> CIImage {
            alpha.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: strength),
                "inputBiasVector": CIVector(x: r, y: g, z: b, w: 0),
            ])
        }
        let fill = tinted(mask.applyingFilter("CIMaskToAlpha"), r: 1, g: 1, b: 1, strength: 0.3)
        let edge = mask.applyingFilter("CIMorphologyGradient", parameters: [kCIInputRadiusKey: 2])
            .applyingFilter("CIMaskToAlpha")
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 3])
            .cropped(to: extent)
        let glow = tinted(edge, r: 1, g: 0.44, b: 0.71, strength: 1).composited(over: fill)
        return GPU.cgImage(glow, from: extent)
    }
}

/// Lifts one subject out of a scan photo with Vision's foreground instances.
enum ScanLift {
    /// `point` is where the person tapped (0...1, top-left origin); nil or a miss lifts the biggest subject.
    static func lift(_ data: Data, at point: CGPoint?) -> Data? {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: CGImagePropertyOrientation(image.imageOrientation))
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first else { return nil }
        let all = observation.allInstances
        guard !all.isEmpty else { return nil }
        var pick = point.map { label(in: observation.instanceMask, near: $0) } ?? 0
        if pick == 0 || !all.contains(pick) { pick = biggest(in: observation.instanceMask, among: all) }
        guard let buffer = try? observation.generateMaskedImage(ofInstances: IndexSet(integer: pick), from: handler, croppedToInstancesExtent: true),
              let lifted = GPU.cgImage(CIImage(cvPixelBuffer: buffer)), let png = UIImage(cgImage: lifted).pngData() else { return nil }
        return StickerImport.png(fromGlyphImage: png, maxSide: 900)
    }

    /// The instance most often found around `point` (a small neighbourhood, so a tap near an edge still counts).
    static func label(in buffer: CVPixelBuffer, near point: CGPoint) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        var votes: [Int: Int] = [:]
        for dy in stride(from: -0.03, through: 0.03, by: 0.015) {
            for dx in stride(from: -0.03, through: 0.03, by: 0.015) {
                let x = min(width - 1, max(0, Int((point.x + dx) * Double(width))))
                let y = min(height - 1, max(0, Int((point.y + dy) * Double(height))))
                let value = Int(base.load(fromByteOffset: y * row + x, as: UInt8.self))
                if value != 0 { votes[value, default: 0] += 1 }
            }
        }
        return votes.max { $0.value < $1.value }?.key ?? 0
    }

    static func biggest(in buffer: CVPixelBuffer, among instances: IndexSet) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return instances.first ?? 1 }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        var counts: [Int: Int] = [:]
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                let value = Int(base.load(fromByteOffset: y * row + x, as: UInt8.self))
                if value != 0 { counts[value, default: 0] += 1 }
            }
        }
        return counts.filter { instances.contains($0.key) }.max { $0.value < $1.value }?.key ?? (instances.first ?? 1)
    }
}

/// Full-photo frames, drawn on the phone in the theme's colours.
enum FrameArt {
    enum Kind: CaseIterable { case hearts, sparkles, polaroid, film, lace }

    static func png(_ kind: Kind, theme: ThemePack, side: CGFloat = 900) -> Data? {
        let size = CGSize(width: side, height: side * 4 / 3)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let pop = UIColor(theme.pop), pop2 = UIColor(theme.pop2)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            let g = context.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let border = side * 0.06
            func glyphs(_ list: [String]) {
                let font = UIFont.systemFont(ofSize: border * 1.1)
                var k = 0
                var x: CGFloat = 0
                while x < size.width { for y in [CGFloat(0), size.height - border * 1.2] { (list[k % list.count] as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font]); k += 1 }; x += border * 1.3 }
                var y: CGFloat = border * 1.3
                while y < size.height - border * 1.3 { for x2 in [CGFloat(0), size.width - border * 1.2] { (list[k % list.count] as NSString).draw(at: CGPoint(x: x2, y: y), withAttributes: [.font: font]); k += 1 }; y += border * 1.3 }
            }
            switch kind {
            case .hearts: glyphs(["💖", "💕", "🩷"])
            case .sparkles: glyphs(["✨", "⭐️", "💫"])
            case .polaroid:
                g.setFillColor(UIColor.white.cgColor)
                g.addRect(rect); g.addRect(rect.insetBy(dx: border, dy: border).offsetBy(dx: 0, dy: -border * 1.2).insetBy(dx: 0, dy: border * 0.2))
                g.fillPath(using: .evenOdd)
            case .film:
                g.setFillColor(UIColor.black.cgColor)
                g.addRect(rect); g.addRect(rect.insetBy(dx: border * 1.4, dy: border * 0.6)); g.fillPath(using: .evenOdd)
                g.setFillColor(UIColor.white.cgColor)
                var y: CGFloat = border
                while y < size.height - border { g.fill(CGRect(x: border * 0.35, y: y, width: border * 0.6, height: border * 0.5)); g.fill(CGRect(x: size.width - border * 0.95, y: y, width: border * 0.6, height: border * 0.5)); y += border * 1.1 }
            case .lace:
                g.setStrokeColor(pop.cgColor); g.setLineWidth(border * 0.35)
                g.stroke(rect.insetBy(dx: border * 0.5, dy: border * 0.5))
                g.setStrokeColor(pop2.cgColor); g.setLineWidth(border * 0.15); g.setLineDash(phase: 0, lengths: [border * 0.4, border * 0.3])
                g.stroke(rect.insetBy(dx: border * 1.0, dy: border * 1.0))
            }
        }
    }
}
