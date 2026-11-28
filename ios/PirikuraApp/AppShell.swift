import PhotosUI
import ImageIO
import PirikuraCore
#if canImport(LockedCameraCapture)
import LockedCameraCapture
#endif
import SwiftUI

enum AppTab: Hashable { case booth, album, studio, together, search }
enum BoothRoute: Hashable { case camera, editor }

/// The five-tab shell from the journey canvas: Booth, Album, Studio, Together and Search.
/// Camera and editor push inside the Booth tab and hide the tab bar while open.
struct AppShell: View {
    let booth: BoothModel
    let profile: ProfileModel
    @Binding var destination: BoothRoute?
    @State private var tab: AppTab = .booth
    @State private var editingProfile = false
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                BoothHome(booth: booth, profile: profile, actions: actions)
                    .navigationDestination(item: $destination) { route in
                        Group {
                            switch route {
                            case .camera: BoothCameraView(model: booth) { destination = .editor }
                            case .editor: StripEditorView(model: booth) { destination = .camera }
                            }
                        }
                        .toolbar(.hidden, for: .tabBar)
                    }
            }
            .tabItem { Label("tab.booth", systemImage: "camera.aperture") }
            .tag(AppTab.booth)

            NavigationStack { AlbumScreen(booth: booth, actions: actions) }
                .tabItem { Label("tab.album", systemImage: "photo.stack") }
                .tag(AppTab.album)

            NavigationStack { StudioScreen(actions: actions) }
                .tabItem { Label("tab.studio", systemImage: "wand.and.stars") }
                .tag(AppTab.studio)

            NavigationStack { TogetherScreen(booth: booth, actions: actions) }
                .tabItem { Label("tab.together", systemImage: "person.2") }
                .tag(AppTab.together)

            NavigationStack { SearchScreen(booth: booth, actions: actions) }
                .tabItem { Label("tab.search", systemImage: "magnifyingglass") }
                .tag(AppTab.search)
        }
        .modifier(TabBarBehavior(resume: resumeAction))
        .onChange(of: IntentRouter.shared.pending, initial: true) { _, request in route(request) }
        .onChange(of: SharePlayCoordinator.shared.incoming) { _, invite in if invite != nil { destination = nil; tab = .together } }
        .task { SharePlayCoordinator.shared.listen() }
        .onContinueUserActivity("NSUserActivityTypeLockedCameraCapture") { _ in importLockedCaptures() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { importLockedCaptures() } }
        .sheet(isPresented: $editingProfile) {
            ProfileSetupView(model: profile, editing: true) { editingProfile = false }
        }
        .task { CirclesModel.shared.profile = profile }
        .sheet(isPresented: $showSettings) {
            SettingsView(booth: booth, profile: profile) {
                showSettings = false
                Task { try? await Task.sleep(for: .milliseconds(400)); editingProfile = true }
            }
        }
        .task { await booth.refresh() }
    }

    /// Photos taken from the Lock Screen camera control become a new strip, opened in the editor.
    private func importLockedCaptures() {
        Task {
            let photos = await LockedCaptures.collect()
            guard !photos.isEmpty, await booth.create(together: false) else { return }
            await booth.importPhotos(Array(photos.prefix(4)))
            tab = .booth
            destination = .editor
        }
    }

    /// Siri and Shortcuts requests (App Intents), routed like the Booth screen's buttons.
    private func route(_ request: IntentRouter.Request?) {
        guard let request else { return }
        IntentRouter.shared.pending = nil
        switch request {
        case .solo: actions.start(false, nil, nil)
        case .together: actions.start(true, nil, nil)
        case .album: destination = nil; tab = .album
        case .join: destination = nil; tab = .together
        }
    }

    private var actions: ShellActions {
        ShellActions(
            start: { together, theme, look in
                Task {
                    guard await booth.create(together: together) else { return }
                    if let theme { booth.edit { $0.theme = ThemeReference(theme: theme) } }
                    if let look { booth.edit { $0.look = LookRecipe(style: look) } }
                    tab = .booth
                    destination = .camera
                }
            },
            open: { id in
                Task { if await booth.open(id) { tab = .booth; destination = .editor } }
            },
            useElement: { data, sound, category in
                Task {
                    guard await booth.create(together: false) else { return }
                    await booth.insert(data, category: category, sound: sound)
                    tab = .booth
                    destination = .camera
                }
            },
            ask: { photos in
                Task {
                    guard await booth.create(together: false) else { return }
                    booth.selectedSlot = 0
                    await booth.importPhotos(photos)
                    booth.openAgentOnEdit = true
                    tab = .booth
                    destination = .editor
                }
            },
            askDraft: { id in
                Task {
                    guard await booth.open(id) else { return }
                    booth.openAgentOnEdit = true
                    tab = .booth
                    destination = .editor
                }
            },
            editProfile: { editingProfile = true },
            showSettings: { showSettings = true },
            showTab: { tab = $0 }
        )
    }

    private var resumeAction: (() -> Void)? {
        guard destination == nil, booth.project != nil else { return nil }
        return { tab = .booth; destination = .editor }
    }
}

struct ShellActions {
    let start: (_ together: Bool, _ theme: Theme?, _ look: Look?) -> Void
    let open: (UUID) -> Void
    let useElement: (Data, ElementSound?, Layer.Category) -> Void
    let ask: ([Data]) -> Void
    let askDraft: (UUID) -> Void
    let editProfile: () -> Void
    let showSettings: () -> Void
    let showTab: (AppTab) -> Void
}

/// iOS 26: the tab bar shrinks while scrolling down and shows "Resume draft" as its bottom accessory.
private struct TabBarBehavior: ViewModifier {
    let resume: (() -> Void)?

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let resume {
                content
                    .tabBarMinimizeBehavior(.onScrollDown)
                    .tabViewBottomAccessory {
                        Button(action: resume) {
                            Label("shell.resumeDraft", systemImage: "square.and.pencil")
                                .frame(maxWidth: .infinity)
                        }
                        .accessibilityIdentifier("shell.resumeDraft")
                    }
            } else {
                content.tabBarMinimizeBehavior(.onScrollDown)
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - Booth

private struct BoothHome: View {
    let booth: BoothModel
    let profile: ProfileModel
    let actions: ShellActions

    private var recent: [Project] { booth.projects.sorted { $0.modifiedAt > $1.modifiedAt } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    if let name = profile.saved?.profile.displayName, !name.isEmpty {
                        Text("home.greeting \(name)").font(.headline).foregroundStyle(.secondary)
                    }
                    Text("Pirikura").font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    Text("home.tagline").font(.title3)
                }

                VStack(spacing: 12) {
                    Button { actions.start(false, nil, nil) } label: {
                        Label("home.solo", systemImage: "camera.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pirikuraGlassProminent)
                    .controlSize(.large)
                    Button { actions.start(true, nil, nil) } label: {
                        Label("home.together", systemImage: "person.2.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pirikuraGlass)
                    .controlSize(.large)
                }

                if let last = recent.first {
                    Button { actions.open(last.id) } label: {
                        HStack(spacing: 14) {
                            DraftCover(booth: booth, project: last).frame(width: 84, height: 112)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("home.lastStrip").font(.headline)
                                Text(last.modifiedAt, format: .dateTime.month().day().hour().minute())
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Text("album.frames \(last.slots.compactMap(\.shot).count)").font(.caption)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .modifier(StudioPanel(cornerRadius: 22))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.lastStrip")
                }

                if recent.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("home.drafts").font(.headline)
                            Spacer()
                            Button("home.seeAll") { actions.showTab(.album) }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(recent.dropFirst().prefix(12)) { project in
                                    Button { actions.open(project.id) } label: {
                                        DraftCover(booth: booth, project: project).frame(width: 96, height: 128)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text(project.modifiedAt, format: .dateTime.month().day().hour().minute()))
                                }
                            }
                        }
                    }
                }

                AskAnyPhotoCard(actions: actions)

                let pack = Theme.seasonal(on: .now)
                if pack != .booth {
                    Button { actions.start(false, pack, nil) } label: {
                        HStack(spacing: 14) {
                            Circle().fill(Color(uiColor: StripRenderer.colors(pack).paper)).frame(width: 44, height: 44)
                                .overlay(Image(systemName: "sparkles").foregroundStyle(.tint))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("home.packPromo").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text(LocalizedStringKey("theme." + pack.rawValue)).font(.headline)
                            }
                            Spacer()
                            Text("home.tryPack").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                        }
                        .padding(14)
                        .modifier(StudioPanel(cornerRadius: 22))
                    }
                    .buttonStyle(.plain)
                }

                if let message = booth.message { Text(message).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { actions.start(false, nil, nil) } label: { Label("menu.newStrip", systemImage: "plus") }
                    Button { actions.start(true, nil, nil) } label: { Label("menu.startRoom", systemImage: "person.2") }
                    Menu {
                        ForEach(Theme.allCases) { theme in
                            Button(LocalizedStringKey("theme." + theme.rawValue)) { actions.start(false, theme, nil) }
                        }
                    } label: { Label("menu.themePacks", systemImage: "sparkles") }
                    Divider()
                    Button { actions.showTab(.album) } label: { Label("home.album", systemImage: "photo.stack") }
                    Button { actions.editProfile() } label: { Label("profile.title", systemImage: "person.crop.circle") }
                    Button { actions.showSettings() } label: { Label("settings.title", systemImage: "gearshape") }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(Text("menu.more"))
            }
        }
    }
}

extension Theme {
    /// The pack to suggest on the home screen: Christmas in December up to the 25th,
    /// Winter Holidays for the rest of December, New Year through mid-January.
    static func seasonal(on date: Date, calendar: Calendar = .current) -> Theme {
        let parts = calendar.dateComponents([.month, .day], from: date)
        switch (parts.month ?? 0, parts.day ?? 0) {
        case (12, ...25): return .christmas
        case (12, _): return .winter
        case (1, ...15): return .newYear
        case (11, 15...): return .christmas
        default: return .booth
        }
    }
}

/// A small cover of a draft: its first captured frame, downsampled off the main thread.
struct DraftCover: View {
    let booth: BoothModel
    let project: Project
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            shape.fill(Color(uiColor: .secondarySystemBackground))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo.on.rectangle").font(.title2).foregroundStyle(.secondary)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.quaternary))
        .task(id: project.modifiedAt) { image = await booth.cover(of: project) }
        .accessibilityHidden(true)
    }
}

// MARK: - Album

private enum AlbumFilter: String, CaseIterable, Identifiable {
    case all, solo, together, downloads
    var id: String { rawValue }
}

private struct AlbumScreen: View {
    let booth: BoothModel
    let actions: ShellActions
    @State private var filter = AlbumFilter.all
    @State private var selecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false

    private var shown: [Project] {
        booth.projects
            .filter { project in
                switch filter {
                case .all: true
                case .solo: project.madeTogether != true
                case .together: project.madeTogether == true
                case .downloads: booth.roomOutputProjects.contains(project.id)
                }
            }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private var months: [(month: Date, projects: [Project])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: shown) { calendar.dateInterval(of: .month, for: $0.modifiedAt)?.start ?? $0.modifiedAt }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("album.filter", selection: $filter) {
                    ForEach(AlbumFilter.allCases) { Text(LocalizedStringKey("album.filter." + $0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)

                if shown.isEmpty {
                    ContentUnavailableView("album.empty", systemImage: "photo.stack", description: Text("album.emptyHint"))
                        .padding(.top, 40)
                }

                ForEach(months, id: \.month) { group in
                    Text(group.month, format: .dateTime.year().month(.wide)).font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                        ForEach(group.projects) { project in cell(project) }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("album.storage").font(.headline)
                    HStack {
                        Text(booth.storageBytes, format: .byteCount(style: .file)).foregroundStyle(.secondary)
                        Spacer()
                        Button("album.clean") { Task { await booth.cleanClosedDrafts() } }
                    }
                }
                .padding(14)
                .modifier(StudioPanel(cornerRadius: 18))
            }
            .padding(16)
        }
        .navigationTitle("home.album")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "common.done" : "album.select") {
                    selecting.toggle()
                    selection.removeAll()
                }
                .disabled(booth.projects.isEmpty)
            }
            if selecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("album.duplicate") {
                        let ids = selection
                        Task { for id in ids { _ = await booth.duplicate(id) }; await booth.refresh(); selecting = false }
                    }
                    .disabled(selection.isEmpty)
                    Spacer()
                    Text("album.selected \(selection.count)").font(.footnote)
                    Spacer()
                    Button("album.delete", role: .destructive) { confirmDelete = true }.disabled(selection.isEmpty)
                }
            }
        }
        .confirmationDialog("album.deleteConfirm \(selection.count)", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("album.delete", role: .destructive) {
                let ids = selection
                Task { for id in ids { await booth.delete(id) }; selection.removeAll(); selecting = false }
            }
        } message: { Text("album.deleteMessage") }
        .refreshable { await booth.refresh() }
        .task { await booth.refresh() }
    }

    @ViewBuilder private func cell(_ project: Project) -> some View {
        let frames = project.slots.compactMap(\.shot).count
        let card = VStack(alignment: .leading, spacing: 4) {
            DraftCover(booth: booth, project: project)
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: selection.contains(project.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(.tint).padding(6)
                            .modifier(GlassChip()).padding(6)
                    } else if project.madeTogether == true {
                        Image(systemName: "person.2.fill").font(.caption2).padding(6)
                            .modifier(GlassChip()).padding(6)
                    }
                }
            Text(project.modifiedAt, format: .dateTime.month().day()).font(.caption.weight(.semibold))
            Text("album.frames \(frames)").font(.caption2).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selecting && selection.contains(project.id) ? .isSelected : [])

        if selecting {
            Button {
                if selection.contains(project.id) { selection.remove(project.id) } else { selection.insert(project.id) }
            } label: { card }
            .buttonStyle(.plain)
        } else {
            NavigationLink { AlbumDetail(booth: booth, project: project, actions: actions) } label: { card }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { actions.open(project.id) } label: { Label("album.edit", systemImage: "square.and.pencil") }
                    Button { Task { _ = await booth.duplicate(project.id); await booth.refresh() } } label: {
                        Label("album.duplicate", systemImage: "plus.square.on.square")
                    }
                    Button(role: .destructive) { Task { await booth.delete(project.id) } } label: {
                        Label("album.delete", systemImage: "trash")
                    }
                }
        }
    }
}

private struct AlbumDetail: View {
    let booth: BoothModel
    let project: Project
    let actions: ShellActions
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        List {
            Section {
                DraftCover(booth: booth, project: project)
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .frame(maxWidth: 320)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            Section {
                LabeledContent("album.created") { Text(project.createdAt, format: .dateTime.year().month().day().hour().minute()) }
                LabeledContent("album.framesLabel") { Text("\(project.slots.compactMap(\.shot).count) / \(project.slots.count)") }
                LabeledContent("editor.theme") { Text(LocalizedStringKey("theme." + project.design.theme.theme.rawValue)) }
                LabeledContent("album.layout") { Text(LocalizedStringKey("layout." + project.design.layout.rawValue)) }
                if project.madeTogether == true { Label("album.madeTogether", systemImage: "person.2") }
            }
            Section {
                Button { actions.open(project.id) } label: { Label("album.edit", systemImage: "square.and.pencil") }
                Button { actions.askDraft(project.id) } label: {
                    Label { AgentIdentity.shared.title } icon: { Image(systemName: "sparkles") }
                }
                Button {
                    Task { if await booth.duplicate(project.id) { await booth.refresh(); dismiss() } }
                } label: { Label("album.duplicate", systemImage: "plus.square.on.square") }
                if booth.roomOutputProjects.contains(project.id) {
                    NavigationLink {
                        RoomDownloadsView(model: booth, projectID: project.id, access: nil)
                    } label: { Label("room.savedDownloads", systemImage: "arrow.down.circle") }
                }
            }
            Section {
                Button("album.delete", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(Text(project.modifiedAt, format: .dateTime.month().day()))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("album.deleteConfirm \(1)", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("album.delete", role: .destructive) { Task { await booth.delete(project.id); dismiss() } }
        } message: { Text("album.deleteMessage") }
    }
}

// MARK: - Studio

private struct ScanRequest: Identifiable {
    let id = UUID()
    let category: Layer.Category
}

private struct StudioScreen: View {
    let actions: ShellActions
    @State private var scan: ScanRequest?

    var body: some View {
        List {
            Section {
                ForEach([Layer.Category.sticker, .object, .background], id: \.self) { category in
                    Button { scan = ScanRequest(category: category) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(LocalizedStringKey("studio.make." + category.rawValue))
                                Text(LocalizedStringKey("studio.make." + category.rawValue + ".hint"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: category == .sticker ? "star.bubble" : category == .object ? "cube" : "photo.artframe")
                        }
                    }
                }
            } header: { Text("studio.make") } footer: { Text("studio.makeFooter") }

            Section { AskAnyPhotoCard(actions: actions, compact: true) }

            StudioObjectsSection(actions: actions)

            Section("studio.packs") {
                ForEach(Theme.allCases) { theme in
                    Button { actions.start(false, theme, nil) } label: {
                        HStack(spacing: 12) {
                            Circle().fill(Color(uiColor: StripRenderer.colors(theme).paper)).frame(width: 30, height: 30)
                                .overlay(Circle().strokeBorder(.quaternary))
                            Text(LocalizedStringKey("theme." + theme.rawValue)).foregroundStyle(.primary)
                            Spacer()
                            Text("studio.installed").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("studio.looks") {
                ForEach(Look.allCases) { look in
                    Button { actions.start(false, nil, look) } label: {
                        Text(LocalizedStringKey("look." + look.rawValue)).foregroundStyle(.primary)
                    }
                }
            }
        }
        .navigationTitle("tab.studio")
        .sheet(item: $scan) { request in
            ScanStudioView(category: request.category) { data, sound in
                actions.useElement(data, sound, request.category)
            }
        }
    }
}

// MARK: - Together

private struct TogetherScreen: View {
    let booth: BoothModel
    let actions: ShellActions
    @State private var live = Set<UUID>()

    private var together: [Project] {
        booth.projects.filter { $0.madeTogether == true }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("together.lead").font(.title3.weight(.semibold))
                    Text("together.capacity").font(.subheadline).foregroundStyle(.secondary)
                    Button { actions.start(true, nil, nil) } label: {
                        Label("together.startRoom", systemImage: "person.2.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pirikuraGlassProminent)
                    .controlSize(.large)
                }
                .padding(.vertical, 6)
            }

            Section("together.live") {
                let rooms = together.filter { live.contains($0.id) }
                if rooms.isEmpty {
                    Text("together.noRooms").foregroundStyle(.secondary)
                }
                ForEach(rooms) { project in
                    Button { actions.open(project.id) } label: { row(project, live: true) }
                }
            }

            let earlier = together.filter { !live.contains($0.id) }
            if !earlier.isEmpty {
                Section("together.earlier") {
                    ForEach(earlier) { project in
                        Button { actions.open(project.id) } label: { row(project, live: false) }
                    }
                }
            }

            CirclesSection(editProfile: actions.editProfile)

            KeepsakesSection(booth: booth)

            GuestRoomsSection()

            Section {
                Label("together.joinHint", systemImage: "qrcode")
                Label("together.keepsakesHint", systemImage: "lock.rectangle.stack")
            } footer: { Text("together.privacy") }
        }
        .navigationTitle("tab.together")
        .task(id: booth.projects.map(\.id)) {
            let now = Int(Date.now.timeIntervalSince1970)
            live = Set(together.filter { RoomKeychain.load($0.id).map { $0.expires > now } ?? false }.map(\.id))
        }
    }

    private func row(_ project: Project, live: Bool) -> some View {
        HStack(spacing: 12) {
            DraftCover(booth: booth, project: project).frame(width: 48, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.modifiedAt, format: .dateTime.month().day().hour().minute()).foregroundStyle(.primary)
                Text(live ? "together.roomOpen" : "together.roomClosed").font(.caption).foregroundStyle(live ? .green : .secondary)
            }
        }
    }
}

// MARK: - Search

private struct SearchScreen: View {
    let booth: BoothModel
    let actions: ShellActions
    @State private var query = ""

    private func words(_ key: String) -> String { String(localized: String.LocalizationValue(key)) }

    private func matches(_ text: String) -> Bool {
        text.localizedStandardContains(query.trimmingCharacters(in: .whitespaces))
    }

    private var strips: [Project] {
        booth.projects.filter { project in
            var fields = [
                words("theme." + project.design.theme.theme.rawValue),
                words("layout." + project.design.layout.rawValue),
                words("look." + project.design.look.style.rawValue),
                project.modifiedAt.formatted(.dateTime.year().month(.wide).day()),
            ]
            if project.madeTogether == true { fields.append(words("tab.together")) }
            for layer in project.design.layers {
                if case let .text(text) = layer.content { fields.append(text) }
            }
            return fields.contains(where: matches)
        }
        .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private var packs: [Theme] { Theme.allCases.filter { matches(words("theme." + $0.rawValue)) } }
    private var looks: [Look] { Look.allCases.filter { matches(words("look." + $0.rawValue)) } }

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section("search.suggestions") {
                    ForEach(Theme.allCases.filter { $0 != .booth }) { theme in
                        Button { query = words("theme." + theme.rawValue) } label: {
                            Label(LocalizedStringKey("theme." + theme.rawValue), systemImage: "sparkles")
                        }
                    }
                    ForEach(Look.allCases.filter { $0 != .original }) { look in
                        Button { query = words("look." + look.rawValue) } label: {
                            Label(LocalizedStringKey("look." + look.rawValue), systemImage: "camera.filters")
                        }
                    }
                }
            } else {
                if !strips.isEmpty {
                    Section("search.strips") {
                        ForEach(strips) { project in
                            Button { actions.open(project.id) } label: {
                                HStack(spacing: 12) {
                                    DraftCover(booth: booth, project: project).frame(width: 40, height: 54)
                                    VStack(alignment: .leading) {
                                        Text(project.modifiedAt, format: .dateTime.month().day().hour().minute()).foregroundStyle(.primary)
                                        Text(LocalizedStringKey("theme." + project.design.theme.theme.rawValue))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !packs.isEmpty {
                    Section("search.packs") {
                        ForEach(packs) { theme in
                            Button { actions.start(false, theme, nil) } label: {
                                Label(LocalizedStringKey("theme." + theme.rawValue), systemImage: "sparkles")
                            }
                        }
                    }
                }
                if !looks.isEmpty {
                    Section("search.looks") {
                        ForEach(looks) { look in
                            Button { actions.start(false, nil, look) } label: {
                                Label(LocalizedStringKey("look." + look.rawValue), systemImage: "camera.filters")
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if !query.trimmingCharacters(in: .whitespaces).isEmpty, strips.isEmpty, packs.isEmpty, looks.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .navigationTitle("tab.search")
        .searchable(text: $query, prompt: Text("search.prompt"))
    }
}

/// "Edit any photo with Ask Pirikura": pick up to four photos and open them with the agent.
private struct AskAnyPhotoCard: View {
    let actions: ShellActions
    var compact = false
    @State private var items: [PhotosPickerItem] = []
    @State private var identity = AgentIdentity.shared

    var body: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 4, matching: .images) {
            HStack(spacing: 14) {
                Text(verbatim: identity.avatar).font(.title2)
                    .frame(width: 44, height: 44).modifier(StudioPanel(cornerRadius: 999))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    identity.title.font(.headline).foregroundStyle(.primary)
                    Text("ask.anyPhoto").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "photo.on.rectangle.angled").foregroundStyle(.tint)
            }
            .padding(compact ? 0 : 14)
            .modifier(OptionalPanel(enabled: !compact))
        }
        .buttonStyle(.plain)
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            Task {
                var photos: [Data] = []
                for item in picked.prefix(4) {
                    if let data = try? await item.loadTransferable(type: Data.self) { photos.append(data) }
                }
                items = []
                if !photos.isEmpty { actions.ask(photos) }
            }
        }
    }
}

private struct OptionalPanel: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.modifier(StudioPanel(cornerRadius: 22)) } else { content }
    }
}

/// "My objects": scanned props kept on this phone, each with its own detail page.
private struct StudioObjectsSection: View {
    let actions: ShellActions
    @State private var objects: [ScannedElement] = []
    @State private var thumbnails: [UUID: UIImage] = [:]
    static let library = ScannedElements(root: URL.applicationSupportDirectory.appendingPathComponent("Pirikura-Objects", isDirectory: true))

    var body: some View {
        Section {
            if objects.isEmpty {
                Text("studio.noObjects").foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(objects) { object in
                            NavigationLink {
                                StudioObjectDetail(object: object, actions: actions) { Task { await load() } }
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemBackground))
                                    if let image = thumbnails[object.id] { Image(uiImage: image).resizable().scaledToFit().padding(8) }
                                }
                                .frame(width: 84, height: 84)
                            }
                            .accessibilityLabel(Text(object.dates, format: .dateTime.month().day().hour().minute()))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: { Text("studio.myObjects") } footer: { Text("studio.myObjectsFooter") }
        .task { await load() }
    }

    private func load() async {
        objects = (try? await Self.library.list()) ?? []
        for object in objects where thumbnails[object.id] == nil {
            if let style = object.styles.first, let data = try? await Self.library.artwork(object.id, style: style) {
                thumbnails[object.id] = UIImage(data: data)
            }
        }
    }
}

private struct StudioObjectDetail: View {
    let object: ScannedElement
    let actions: ShellActions
    let changed: () -> Void
    @State private var style: ObjectStyle
    @State private var image: UIImage?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    init(object: ScannedElement, actions: ShellActions, changed: @escaping () -> Void) {
        self.object = object
        self.actions = actions
        self.changed = changed
        _style = State(initialValue: object.styles.first ?? .original)
    }

    var body: some View {
        List {
            Section {
                ZStack {
                    RoundedRectangle(cornerRadius: 20).fill(Color(uiColor: .secondarySystemBackground))
                    if let image { Image(uiImage: image).resizable().scaledToFit().padding(20) }
                }
                .frame(height: 260)
                .listRowBackground(Color.clear)
                Picker("studio.style", selection: $style) {
                    ForEach(object.styles) { Text(LocalizedStringKey("style." + $0.rawValue)).tag($0) }
                }
                if let sound = object.sound {
                    Label { Text(verbatim: sound.caption) } icon: { Image(systemName: "speaker.wave.2") }
                }
                LabeledContent("album.created") { Text(object.dates, format: .dateTime.year().month().day()) }
            }
            Section("studio.useAs") {
                Button { use(.sticker) } label: { Label("studio.useSticker", systemImage: "star.bubble") }
                Button { use(.object) } label: { Label("studio.useProp", systemImage: "cube") }
                Button { use(.background) } label: { Label("studio.useBackdrop", systemImage: "photo.artframe") }
            }
            Section {
                Button("album.delete", role: .destructive) { confirmDelete = true }
            } footer: { Text("studio.deleteFooter") }
        }
        .navigationTitle("studio.objectTitle")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: style) {
            image = (try? await StudioObjectsSection.library.artwork(object.id, style: style)).flatMap(UIImage.init(data:))
        }
        .confirmationDialog("album.delete", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("album.delete", role: .destructive) {
                Task {
                    try? await StudioObjectsSection.library.delete(object.id)
                    changed()
                    dismiss()
                }
            }
        }
    }

    private func use(_ category: Layer.Category) {
        Task {
            guard let selection = try? await StudioObjectsSection.library.selection(object.id, style: style, includeSound: false) else { return }
            actions.useElement(selection.artwork, nil, category)
        }
    }
}

/// Every private keepsake this phone is hosting (playback links, Echo, Pass the Prop, Two-Halves,
/// capsules) in one list, with when each one ends and a way to delete it now. Capsules can also be
/// set up for owner recovery here, and a capsule from another phone can be recovered.
private struct KeepsakesSection: View {
    let booth: BoothModel
    @State private var items: [Item] = []
    @State private var deleting: Item?
    @State private var recoveryEnabled: [String: Bool] = [:]
    @State private var replacingCode: Item?
    @State private var issued: IssuedRecovery?
    @State private var recovering = false
    @State private var recoveryNotice: LocalizedStringKey?
    private static let kinds = ["groupPlayback", "playback", "echo", "passProp", "pair", "capsule"]

    struct Item: Identifiable {
        /// Nil for a capsule recovered from another phone.
        let project: Project?
        let kind: String
        let access: HostedAccess
        var title: String? = nil
        var id: String { access.id }
    }

    struct IssuedRecovery: Identifiable {
        let capsule: String
        let code: String
        var id: String { capsule }
    }

    var body: some View {
        Section {
            if items.isEmpty {
                Text("keepsakes.none").foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                HStack(spacing: 12) {
                    if let project = item.project {
                        DraftCover(booth: booth, project: project).frame(width: 40, height: 54)
                    } else {
                        Image(systemName: "lock.rectangle.stack").font(.title2).frame(width: 40, height: 54)
                            .foregroundStyle(Color.pirikuraAccent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if let title = item.title, !title.isEmpty { Text(verbatim: title) }
                        else { Text(LocalizedStringKey("keepsakes.kind." + item.kind)) }
                        Text("keepsakes.ends \(Text(Date(timeIntervalSince1970: Double(item.access.expires)), style: .relative))")
                            .font(.caption).foregroundStyle(.secondary)
                        if item.kind == "capsule", let enabled = recoveryEnabled[item.id] {
                            Text(LocalizedStringKey(enabled ? "keepsakes.recoveryOn" : "keepsakes.recoveryOff"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if item.kind == "capsule" {
                        Menu {
                            Button(LocalizedStringKey(recoveryEnabled[item.id] == true ? "keepsakes.recoveryNewCode" : "keepsakes.recoverySetUp")) {
                                if recoveryEnabled[item.id] == true { replacingCode = item } else { issueRecovery(item) }
                            }
                            if recoveryEnabled[item.id] == true {
                                Button("keepsakes.recoveryTurnOff", role: .destructive) { disableRecovery(item) }
                            }
                        } label: { Image(systemName: "key") }
                        .accessibilityLabel(Text("keepsakes.recoveryLabel"))
                        .accessibilityIdentifier("keepsakes.recovery.\(item.id)")
                    } else {
                        Menu {
                            ForEach([7, 30], id: \.self) { days in
                                Button("keepsakes.extend \(days)") { extend(item, days: days) }
                            }
                        } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel(Text("keepsakes.extendLabel"))
                    }
                    Button(role: .destructive) { deleting = item } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("album.delete"))
                }
            }
            // Presentation lives on this one row: modifiers on a List Section are applied to every row,
            // which left several rows competing to present the same sheet and it never appeared.
            Button("keepsakes.recoverCapsule") { recovering = true }
                .accessibilityIdentifier("keepsakes.recoverCapsule")
                .task(id: booth.projects.map(\.id)) {
                    load()
                    await OwnerRecoveryFlow.resumePending()
                    load()
                    await loadRecoveryState()
                }
                .confirmationDialog("keepsakes.deleteTitle", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                    titleVisibility: .visible) {
                    Button("album.delete", role: .destructive) {
                        guard let item = deleting else { return }
                        Task {
                            try? await HostedKeepsake().delete(item.access)
                            HostedKeychain.deleteRecipients(for: item.access)
                            if let project = item.project { HostedKeychain.delete(project.id, kind: item.kind) }
                            else { HostedKeychain.deleteRecovered(item.id) }
                            load()
                        }
                    }
                } message: { Text("keepsakes.deleteMessage") }
                .confirmationDialog("keepsakes.recoveryNewCode", isPresented: Binding(get: { replacingCode != nil }, set: { if !$0 { replacingCode = nil } }),
                                    titleVisibility: .visible) {
                    Button("keepsakes.recoveryNewCode") { if let item = replacingCode { issueRecovery(item) } }
                } message: { Text("keepsakes.recoveryReplaces") }
                .sheet(item: $issued) { RecoveryCodeSheet(issued: $0) }
                .sheet(isPresented: $recovering) {
                    RecoverCapsuleSheet { recovered in
                        load()
                        recoveryEnabled[recovered.id] = false
                    }
                }
            if let recoveryNotice { Text(recoveryNotice).font(.footnote).foregroundStyle(.red) }
        } header: {
            Text("keepsakes.title \(items.count)")
        } footer: { Text("keepsakes.footer") }
    }

    private func extend(_ item: Item, days: Int) {
        guard let project = item.project else { return }
        Task {
            guard let updated = try? await HostedKeepsake().extend(item.access, days: days) else { return }
            try? HostedKeychain.store(updated, project: project.id, kind: item.kind)
            load()
        }
    }

    private func issueRecovery(_ item: Item) {
        recoveryNotice = nil
        Task {
            do {
                let code = try await HostedKeepsake().issueRecovery(item.access)
                recoveryEnabled[item.id] = true
                issued = IssuedRecovery(capsule: item.id, code: code)
            } catch { recoveryNotice = "keepsakes.recoveryUnavailable" }
        }
    }

    private func disableRecovery(_ item: Item) {
        recoveryNotice = nil
        Task {
            do {
                try await HostedKeepsake().disableRecovery(item.access)
                recoveryEnabled[item.id] = false
            } catch { recoveryNotice = "keepsakes.recoveryUnavailable" }
        }
    }

    private func loadRecoveryState() async {
        for item in items where item.kind == "capsule" {
            if let snapshot = try? await HostedKeepsake().snapshot(item.access) {
                recoveryEnabled[item.id] = snapshot.ownerRecoveryEnabled ?? false
            }
        }
    }

    private func load() {
        let now = Int(Date.now.timeIntervalSince1970)
        let recovered = HostedKeychain.recoveredCapsules().filter { $0.access.expires > now }
        let recoveredIDs = Set(recovered.map(\.id))
        let local = booth.projects.flatMap { project in
            Self.kinds.compactMap { kind in
                HostedKeychain.load(project.id, kind: kind).flatMap { $0.expires > now ? Item(project: project, kind: kind, access: $0) : nil }
            }
        }
        // A capsule recovered onto this phone replaces the local copy's owner token, which then stops working.
        items = (local.filter { !recoveredIDs.contains($0.id) }
                 + recovered.map { Item(project: nil, kind: "capsule", access: $0.access, title: $0.title) })
            .sorted { $0.access.expires < $1.access.expires }
    }
}

/// Shows a capsule's ID and new recovery code once, to save together somewhere private.
private struct RecoveryCodeSheet: View {
    let issued: KeepsakesSection.IssuedRecovery
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var saved: String {
        String(localized: "keepsakes.recoveryExport \(issued.capsule) \(issued.code)")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("keepsakes.recoverySaveHint").font(.footnote)
                }
                Section("keepsakes.recoveryCapsuleID") {
                    Text(verbatim: issued.capsule).font(.body.monospaced()).textSelection(.enabled)
                        .accessibilityIdentifier("keepsakes.recoveryCapsuleID")
                }
                Section("keepsakes.recoveryCode") {
                    Text(verbatim: issued.code).font(.body.monospaced()).textSelection(.enabled)
                        .accessibilityIdentifier("keepsakes.recoveryCode")
                }
                Section {
                    ShareLink(item: saved) { Label("keepsakes.recoverySave", systemImage: "square.and.arrow.up") }
                    Button {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": saved]],
                                                      options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
                        copied = true
                    } label: { Label(LocalizedStringKey(copied ? "keepsakes.recoveryCopied" : "keepsakes.recoveryCopy"), systemImage: "doc.on.doc") }
                }
            }
            .navigationTitle("keepsakes.recoverySetUp")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() } } }
        }
    }
}

/// On a replacement phone: enter the saved capsule ID and recovery code to become the owner.
private struct RecoverCapsuleSheet: View {
    let recovered: (RecoveredCapsule) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var capsule = ""
    @State private var code = ""
    @State private var busy = false
    @State private var notice: LocalizedStringKey?
    @State private var done: RecoveredCapsule?

    var body: some View {
        NavigationStack {
            Form {
                if let done {
                    Section {
                        Label("keepsakes.recovered", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        if let unlock = done.unlockAt {
                            Text("keepsakes.recoveredUnlock \(Text(Date(timeIntervalSince1970: Double(unlock)), style: .date))")
                        }
                        Text("keepsakes.recoveredHint").font(.footnote)
                    }
                } else {
                    Section {
                        Text("keepsakes.recoverHint").font(.footnote)
                        TextField("keepsakes.recoveryCapsuleID", text: $capsule)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced())
                            .accessibilityIdentifier("keepsakes.recoverID")
                        TextField("keepsakes.recoveryCode", text: $code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced())
                            .textContentType(.password)
                            .accessibilityIdentifier("keepsakes.recoverCode")
                    } footer: { Text("keepsakes.recoverCaseSensitive") }
                    Section {
                        Button("keepsakes.recoverCapsule") { recover() }
                            .disabled(busy || capsule.trimmingCharacters(in: .whitespaces).isEmpty || code.trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier("keepsakes.recoverSubmit")
                        if busy { ProgressView() }
                        if let notice { Text(notice).foregroundStyle(.red) }
                    }
                }
            }
            .navigationTitle("keepsakes.recoverCapsule")
            .toolbar {
                ToolbarItem(placement: done == nil ? .cancellationAction : .confirmationAction) {
                    Button(LocalizedStringKey(done == nil ? "profile.cancel" : "common.done")) { dismiss() }
                }
            }
        }
    }

    private func recover() {
        busy = true
        notice = nil
        let id = capsule.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = code.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { busy = false }
            do {
                let result = try await OwnerRecoveryFlow.recover(capsule: id, code: secret)
                done = result
                recovered(result)
            } catch let failure as RoomFailure where failure.status == 404 {
                notice = "keepsakes.recoveryFailed"
            } catch let failure as RoomFailure where failure.status == 429 {
                notice = "keepsakes.recoveryBusy"
            } catch {
                // The transfer may be prepared but unconfirmed; the list retries it with the saved token.
                notice = LocalizedStringKey(HostedKeychain.pendingRecoveries().contains { $0.id == id } ? "keepsakes.recoveryPending" : "keepsakes.recoveryUnavailable")
            }
        }
    }
}

/// Rooms this phone joined as a guest, and a way to join a friend's room in the app.
private struct GuestRoomsSection: View {
    @State private var rooms: [RoomAccess] = []
    @State private var joining = false
    @State private var open: OpenRoom?
    @State private var sharePlayLink = ""

    struct OpenRoom: Identifiable {
        let access: RoomAccess
        var id: String { access.roomId }
    }

    var body: some View {
        Section {
            ForEach(rooms, id: \.roomId) { access in
                Button { open = OpenRoom(access: access) } label: { Label("guest.openRoom", systemImage: "person.2.wave.2") }
            }
            // Presentation hangs off this one row: modifiers on a List Section apply to every row.
            Button { joining = true } label: { Label("guest.joinRoom", systemImage: "qrcode.viewfinder") }
                .accessibilityIdentifier("guest.joinRoom")
                .task { rooms = GuestKeychain.all() }
                .onChange(of: SharePlayCoordinator.shared.incoming, initial: true) { _, invite in
                    if let invite { sharePlayLink = invite.absoluteString; joining = true; SharePlayCoordinator.shared.incoming = nil }
                }
                .sheet(isPresented: $joining, onDismiss: { sharePlayLink = "" }) {
                    JoinRoomView(initialLink: sharePlayLink) { access in
                        rooms = GuestKeychain.all()
                        open = OpenRoom(access: access)
                    }
                }
                .sheet(item: $open, onDismiss: { rooms = GuestKeychain.all() }) { GuestRoomView(access: $0.access) }
        } header: { Text("guest.section") }
    }
}
