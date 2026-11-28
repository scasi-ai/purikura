import PirikuraCore
import SwiftUI

/// Past sessions live on each phone (§7.7): the finished sheet and its decorated shots, never the raw shots (§9).
struct AlbumEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let names: [String]
    let theme: String
    let output: String
    let shotCount: Int
    var favourite: Bool
    /// The sheet template or "postcard.<size>", for the animated version; nil for sessions saved before it existed.
    var layout: String? = nil
}

@Observable @MainActor
final class AlbumStore {
    private(set) var entries: [AlbumEntry] = []
    private let root = URL.applicationSupportDirectory.appendingPathComponent("Purikura-Album", isDirectory: true)

    init() { reload() }

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        entries = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("entry.json")) else { return nil }
            return try? JSONDecoder().decode(AlbumEntry.self, from: data)
        }
        .sorted { $0.date > $1.date }
    }

    func folder(_ entry: AlbumEntry) -> URL { root.appendingPathComponent(entry.id.uuidString, isDirectory: true) }
    func sheet(_ entry: AlbumEntry) -> UIImage? { UIImage(contentsOfFile: folder(entry).appendingPathComponent("sheet.jpg").path) }
    func shot(_ entry: AlbumEntry, _ index: Int) -> UIImage? {
        UIImage(contentsOfFile: folder(entry).appendingPathComponent("shot-\(index).jpg").path)
    }

    /// The session's spatial photos (stereo-pair HEICs), kept with it.
    func spatial(_ entry: AlbumEntry) -> [Data] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(entry), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("spatial-") && $0.pathExtension == "heic" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { try? Data(contentsOf: $0) }
    }

    /// Each sheet window's Live Photo moment, in window order (nil where there's none), for the animated sheet.
    func moments(_ entry: AlbumEntry) -> [URL?] {
        let dir = folder(entry)
        return SheetAnimator.slots(entry.layout).indices.map { k in
            let url = dir.appendingPathComponent("live-\(k).mov")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    /// `moments` are the Live Photo movies in sheet-window order (see `SessionController.slotMoments`); they're
    /// copied in, as the camera's originals sit in the temporary folder.
    func save(sheet: UIImage, shots: [UIImage], names: [String], theme: ThemePack, output: String, layout: String? = nil,
              spatial: [Data] = [], moments: [URL?] = []) {
        let entry = AlbumEntry(id: UUID(), date: .now, names: names, theme: theme.rawValue, output: output, shotCount: shots.count,
                               favourite: false, layout: layout)
        let dir = folder(entry)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try sheet.jpegData(compressionQuality: 0.92)?.write(to: dir.appendingPathComponent("sheet.jpg"), options: .completeFileProtection)
            for (k, shot) in shots.enumerated() {
                try shot.jpegData(compressionQuality: 0.9)?.write(to: dir.appendingPathComponent("shot-\(k).jpg"), options: .completeFileProtection)
            }
            for (k, movie) in moments.enumerated() {
                guard let movie, FileManager.default.fileExists(atPath: movie.path) else { continue }
                let copy = dir.appendingPathComponent("live-\(k).mov")
                // A movie that can't be copied only loses its moment, not the session.
                guard (try? FileManager.default.copyItem(at: movie, to: copy)) != nil else { continue }
                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: copy.path)
            }
            for (k, heic) in spatial.enumerated() {
                try heic.write(to: dir.appendingPathComponent("spatial-\(k).heic"), options: .completeFileProtection)
            }
            try JSONEncoder().encode(entry).write(to: dir.appendingPathComponent("entry.json"))
        } catch {
            try? FileManager.default.removeItem(at: dir)
        }
        reload()
    }

    func toggleFavourite(_ entry: AlbumEntry) {
        var copy = entry
        copy.favourite.toggle()
        try? JSONEncoder().encode(copy).write(to: folder(entry).appendingPathComponent("entry.json"))
        reload()
    }

    func delete(_ entry: AlbumEntry) {
        try? FileManager.default.removeItem(at: folder(entry))
        reload()
    }
}

/// The album (boards §7.7 and round 2): by date, friend or theme, favourites, search, and a slideshow; reopen, share,
/// print, delete with a confirmation. Decorations aren't editable afterwards.
struct AlbumView: View {
    let store: AlbumStore
    var shoot: (() -> Void)? = nil
    /// Opens My stickers (cut-outs made from album shots live there).
    var myStickers: (() -> Void)? = nil
    let close: () -> Void
    @State private var grouping = 0
    @State private var search = ""
    @State private var open: AlbumEntry?
    @State private var slideshow = false
    /// The sheet the bottom bar acts on (boards 7.7: Reopen, Share, Print, Delete); tap once to pick, again to open.
    @State private var selectedID: UUID?
    @State private var sharing: AlbumEntry?
    @State private var printing: AlbumEntry?
    @State private var deleting: AlbumEntry?
    @Environment(\.themePack) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Board: three sheets a row on iPhone, five on iPad, 10 px apart.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: sizeClass == .regular ? 5 : 3)
    }

    private var selected: AlbumEntry? { store.entries.first { $0.id == selectedID } ?? filtered.first }

    private var filtered: [AlbumEntry] {
        let list = grouping == 3 ? store.entries.filter(\.favourite) : store.entries
        guard !search.isEmpty else { return list }
        return list.filter { entry in
            // The theme as the person sees it ("さくら", "Sakura"), not its stored key.
            entry.names.contains { $0.localizedCaseInsensitiveContains(search) } || Self.themeName(entry.theme).localizedCaseInsensitiveContains(search)
                || entry.date.formatted(date: .numeric, time: .omitted).contains(search)
        }
    }

    static func themeName(_ raw: String) -> String {
        guard let pack = ThemePack(rawValue: raw) else { return raw }
        return String(localized: pack.titleResource)
    }

    private var sections: [(String, [AlbumEntry])] {
        switch grouping {
        case 1:
            let names = Set(filtered.flatMap(\.names)).sorted()
            return names.map { name in (name, filtered.filter { $0.names.contains(name) }) }
        case 2:
            return Dictionary(grouping: filtered, by: \.theme).sorted { $0.key < $1.key }
                .map { (Self.themeName($0.key), $0.value) }
        default:
            return Dictionary(grouping: filtered) { $0.date.formatted(.dateTime.year().month()) }
                .sorted { ($0.value.first?.date ?? .distantPast) > ($1.value.first?.date ?? .distantPast) }
                .map { ($0.key, $0.value) }
        }
    }

    var body: some View {
        NavigationStack { Group {
            Group {
                if store.entries.isEmpty {
                    // Board "Empty album": Pino (70 px), the line and the primary button, centred, 10 px apart.
                    VStack(spacing: PKSpace.s) {
                        Pino(pose: .wave, size: 98)
                        Text("pk.album.empty").pkFont(.sectionTitle)
                        Button("pk.album.first", action: shoot ?? close).buttonStyle(.pkPrimary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        // Board "Album": search (in the bar) and the grouping pills, then each group's dot and count over
                        // a grid of sheets with their dates.
                        VStack(alignment: .leading, spacing: PKSpace.m) {
                            Picker("pk.album.group", selection: $grouping) {
                                Text("pk.album.byDate").tag(0)
                                Text("pk.album.byFriend").tag(1)
                                Text("pk.album.byTheme").tag(2)
                                Image(systemName: "star.fill").tag(3)
                            }
                            .adaptiveSegmented()
                            ForEach(sections, id: \.0) { title, entries in
                                VStack(alignment: .leading, spacing: PKSpace.xs) {
                                    HStack(spacing: PKSpace.xs) {
                                        if grouping == 1 { Circle().fill(theme.pop).frame(width: 12, height: 12) }
                                        Text(verbatim: "\(title) · \(entries.count)").pkFont(.bodyStrong)
                                    }
                                    LazyVGrid(columns: columns, spacing: 14) {
                                        ForEach(entries) { entry in
                                            Button { if selected?.id == entry.id { open = entry } else { selectedID = entry.id } } label: {
                                                VStack(alignment: .leading, spacing: PKSpace.xxs) {
                                                    ZStack(alignment: .topTrailing) {
                                                        if let image = store.sheet(entry) {
                                                            Image(uiImage: image).resizable().aspectRatio(2.0 / 3.0, contentMode: .fit)
                                                                .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                                                        }
                                                        if entry.favourite { PKGlyph("★").pkFont(.bodyStrong).padding(PKSpace.xxs) }
                                                    }
                                                    .overlay(RoundedRectangle(cornerRadius: PKRadius.xs)
                                                        .strokeBorder(theme.pop, lineWidth: selected?.id == entry.id ? 3 : 0))
                                                    Text(entry.date, format: .dateTime.month(.defaultDigits).day())
                                                        .pkFont(.caption).pkSecondaryInk()
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityAddTraits(selected?.id == entry.id ? .isSelected : [])
                                            .accessibilityHint(Text("pk.album.tapHint"))
                                            .accessibilityAction(named: Text("pk.album.reopen")) { open = entry }
                                            .accessibilityLabel(Text(entry.date, style: .date))
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.m)
                    }
                    .searchable(text: $search, prompt: Text("pk.album.search"))
                    .safeAreaInset(edge: .bottom) { bottomBar }
                }
            }
            .navigationTitle("pk.album")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("pk.close", action: close) }
                if let myStickers {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: myStickers) { Label("pk.myStickers", glyph: "🧸") }
                            .accessibilityIdentifier("album.myStickers")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { slideshow = true } label: { Label("pk.album.slideshow", glyph: "▶︎") }
                        .disabled(filtered.isEmpty)
                }
            }
            .sheet(item: $open) { entry in Group { AlbumDetail(store: store, entry: entry) }.pkSheet(theme) }
            .sheet(item: $sharing) { entry in Group {
                if let sheet = store.sheet(entry) { AlbumShareSheet(sheet: sheet, theme: theme).themed(theme) }
            }.pkSheet(theme) }
            .sheet(item: $printing) { entry in Group {
                if let sheet = store.sheet(entry) { PrintOptionsSheet(image: sheet, layout: entry.layout).themed(theme) }
            }.pkSheet(theme) }
            .confirmationDialog("pk.album.deleteTitle", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { entry in
                Button("pk.delete", role: .destructive) { store.delete(entry); selectedID = nil }
            } message: { _ in
                Text("pk.album.deleteBody")
            }
            .fullScreenCover(isPresented: $slideshow) { Group { Slideshow(images: filtered.compactMap(store.sheet)) }.pkSheet(theme) }
        }.pkBackdrop() }
    }
}


extension AlbumView {
    /// Reopen, Share, Print, Delete for the picked sheet (boards 7.7).
    /// Board: one glass bar 12 px in from the sides, its four words spread evenly (space-around), Delete in red.
    var bottomBar: some View {
        HStack(spacing: PKSpace.xxs) {
            Button { open = selected } label: { Label("pk.album.reopen", systemImage: "arrow.up.left.and.arrow.down.right").frame(maxWidth: .infinity) }
                .accessibilityIdentifier("album.reopen")
            Button { sharing = selected } label: { Label("pk.share", glyph: "⇪").frame(maxWidth: .infinity) }
            Button { printing = selected } label: { Label("pk.print", glyph: "⎙").frame(maxWidth: .infinity) }
            Button(role: .destructive) { deleting = selected } label: {
                Label("pk.delete", glyph: "🗑").foregroundStyle(theme.danger).frame(maxWidth: .infinity)
            }
        }
        .labelStyle(StackedLabelStyle())
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .disabled(selected == nil)
        .padding(.vertical, PKSpace.s).padding(.horizontal, PKSpace.s)
        .pkGlass(PKRadius.l)
        .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.xs)
    }
}

/// A past session (boards 7.7 "A past session"): the sheet, its shots, then ▶︎ animated, share sizes, print, delete.
private struct AlbumDetail: View {
    let store: AlbumStore
    let entry: AlbumEntry
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var animating = false
    @State private var sharing = false
    @State private var printing = false
    @State private var spatial: [Data] = []
    @State private var showSpatial = false
    @Environment(\.themePack) private var theme

    var body: some View {
        NavigationStack { Group {
            VStack(spacing: PKSpace.s) {
                if let sheet = store.sheet(entry) {
                    Image(uiImage: sheet).resizable().scaledToFit()
                        .shadow(radius: 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                }
                // Board: the shots in one row across the full width (each an equal share, 44 px tall), white-edged.
                HStack(spacing: 7) {
                    ForEach(0..<entry.shotCount, id: \.self) { k in
                        if let image = store.shot(entry, k) {
                            Color.clear
                                .frame(maxWidth: .infinity).frame(height: 62)
                                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                                .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                                .overlay(RoundedRectangle(cornerRadius: PKRadius.xs).strokeBorder(theme.glassEdge, lineWidth: 2))
                                .accessibilityHidden(true)
                        }
                    }
                }
                // Board: one glass bar with ▶︎, Share 2:3·4:5·9:16, Print and Delete spread evenly.
                HStack(spacing: PKSpace.xxs) {
                    Button { animating = true } label: { Label("pk.animated", glyph: "▶︎").frame(maxWidth: .infinity) }
                        .accessibilityIdentifier("album.animated")
                    if !spatial.isEmpty {
                        Button { showSpatial = true } label: { Label("pk.spatial", glyph: "⬚").frame(maxWidth: .infinity) }
                            .accessibilityIdentifier("album.spatial")
                    }
                    Button { sharing = true } label: { Label("pk.album.shareSizes", glyph: "⇪").frame(maxWidth: .infinity) }
                        .accessibilityIdentifier("album.share")
                    Button { printing = true } label: { Label("pk.print", glyph: "⎙").frame(maxWidth: .infinity) }
                        .accessibilityIdentifier("album.print")
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("pk.delete", glyph: "🗑").foregroundStyle(theme.danger).frame(maxWidth: .infinity)
                    }
                }
                .labelStyle(StackedLabelStyle())
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, PKSpace.s).padding(.horizontal, PKSpace.s)
                .pkGlass(PKRadius.l)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(entry.date, format: .dateTime.year().month(.defaultDigits).day()).pkFont(.bodyStrong)
                        if !entry.names.isEmpty { Text(verbatim: entry.names.joined(separator: " · ")).pkFont(.caption).lineLimit(1) }
                    }
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { store.toggleFavourite(entry); dismiss() } label: {
                        Label("pk.album.favourite", glyph: entry.favourite ? "★" : "☆")
                    }
                    .accessibilityLabel(Text("pk.album.favourite"))
                    .accessibilityAddTraits(entry.favourite ? .isSelected : [])
                }
            }
            .fullScreenCover(isPresented: $animating) { Group {
                if let sheet = store.sheet(entry) { AnimatedSheetSheet(sheet: sheet, layout: entry.layout, moments: store.moments(entry)).themed(theme) }
            }.pkSheet(theme) }
            .fullScreenCover(isPresented: $showSpatial) { Group { SpatialSheet(photos: spatial).themed(theme) }.pkSheet(theme) }
            .onAppear { spatial = store.spatial(entry) }
            .sheet(isPresented: $sharing) { Group {
                if let sheet = store.sheet(entry) { AlbumShareSheet(sheet: sheet, theme: theme).themed(theme) }
            }.pkSheet(theme) }
            .sheet(isPresented: $printing) { Group {
                if let sheet = store.sheet(entry) { PrintOptionsSheet(image: sheet, layout: entry.layout).themed(theme) }
            }.pkSheet(theme) }
            .confirmationDialog("pk.album.deleteTitle", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("pk.delete", role: .destructive) { store.delete(entry); dismiss() }
            } message: {
                Text("pk.album.deleteBody")
            }
        }.pkBackdrop() }
    }
}

/// Re-share a past sheet at a share size (2:3 sheet, 4:5 feed, 9:16 story); Instagram Story always uses 9:16.
struct AlbumShareSheet: View {
    let sheet: UIImage
    let theme: ThemePack
    @Environment(\.dismiss) private var dismiss
    @State private var size: ShareSize = .sheet
    @State private var sharing: UIImage?

    var body: some View {
        NavigationStack { Group {
            // Board "Share sizes": the three size cards across the top, the chosen size large, then one glass panel at
            // the bottom with the note and the buttons (row2, 1 : 1.3).
            VStack(spacing: PKSpace.s) {
                ShareSizeCards(sheet: sheet, selection: $size, height: 72)
                Image(uiImage: SessionController.renderShare(sheet, size: size, theme: theme)).resizable().scaledToFit()
                    .shadow(color: PKShadow.sheet.color, radius: PKShadow.sheet.radius, y: PKShadow.sheet.y)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    Text("pk.size.storyAuto").pkFont(.bodyStrong).fixedSize(horizontal: false, vertical: true)
                    PKSplitRow {
                        Button {
                            let story = SessionController.renderShare(sheet, size: .story, theme: theme)
                            if !QuickShare.instagramStory(story) { sharing = story }
                        } label: { Label("pk.share.story", systemImage: "camera.circle.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        Button { sharing = SessionController.renderShare(sheet, size: size, theme: theme) } label: {
                            Label("pk.share", glyph: "⇪").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("albumShare.share")
                    }
                }
                .pkPanel()
            }
            .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(Text("pk.share")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } } }
            .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
                if let sharing { ActivitySheet(items: [sharing]).presentationDetents([.medium, .large]) }
            }
        }.pkBackdrop() }
    }
}

private struct Slideshow: View {
    let images: [UIImage]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    var body: some View {
        ZStack {
            // The theme behind the sheets, like the boards' reveal (not a black system backdrop).
            theme.background.ignoresSafeArea()
            ThemeDecor(pack: theme, opacity: 0.35).ignoresSafeArea()
            if images.indices.contains(index) {
                Image(uiImage: images[index]).resizable().scaledToFit().id(index)
                    .transition(reduceMotion ? .opacity : .push(from: .trailing))
            }
        }
        .onTapGesture { dismiss() }
        .task {
            while !Task.isCancelled, images.count > 1 {
                try? await Task.sleep(for: .seconds(3))
                withAnimation(.easeInOut(duration: 0.6)) { index = (index + 1) % images.count }
            }
        }
        .accessibilityAction(named: Text("pk.close")) { dismiss() }
    }
}

extension ThemePack {
    var titleResource: LocalizedStringResource {
        switch self {
        case .kawaii: "pk.theme.kawaii"
        case .neon: "pk.theme.neon"
        case .sakura: "pk.theme.sakura"
        case .winter: "pk.theme.winter"
        case .christmas: "pk.theme.christmas"
        case .newYear: "pk.theme.newYear"
        }
    }
}
