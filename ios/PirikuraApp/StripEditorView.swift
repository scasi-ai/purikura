import Vision
import PirikuraCore
import SwiftUI
#if canImport(Translation)
import Translation
#endif
import UIKit
import UniformTypeIdentifiers

struct StripEditorView: View {
    @Bindable var model: BoothModel
    let camera: () -> Void
    @State private var tab: Tab = .filters
    @State private var selected: UUID?
    @State private var compare = false
    @State private var frameOnly = false
    @State private var caption = ""
    @State private var drawing = false
    @State private var stroke: [PirikuraCore.Point]?
    @State private var file: EditorFile?
    @State private var showScan = false
    @State private var filterFrame: UUID?
    @State private var showStickers = false
    @State private var showPencil = false
    @State private var showSpatial = false
    @State private var spatialEdit: SpatialEdit?
    @State private var showRoom = false
    @State private var showOutput = false
    @State private var showTheme = false
    @State private var showMedia = false
    @State private var showAgent = false
    @State private var showNengajo = false
    @State private var textStyle = TextStyle.bubble
    @State private var stickerCategory = StickerCatalog.Category.kira
    @State private var pen = PenStyle()
    @State private var penColor = "#784363"
    @State private var erasing = false
    @State private var live: (id: UUID, transform: LayerTransform)?
    @State private var gestureBase: LayerTransform?
    private static let inks = ["#784363", "#E8457A", "#2F6FDB", "#2E9E6B", "#F2A623", "#1F1A22", "#FFFFFF"]
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @AppStorage("forcePlainStudio") private var forcePlain = false

    private enum Tab: String, CaseIterable, Identifiable {
        case filters, sticker, background, object
        var id: String { rawValue }
        var category: Layer.Category { Layer.Category(rawValue: rawValue) ?? .sticker }
    }

    var body: some View {
        ScrollViewReader { scroller in
        Group {
            if let project = model.project {
                ScrollView {
                    if horizontalSize == .regular {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 20) {
                                toolRail
                                canvas(project).frame(maxWidth: 520)
                                VStack(spacing: 16) {
                                    layersPanel(project)
                                    inspector(project)
                                }
                                .frame(minWidth: 280, maxWidth: 380)
                            }
                            HStack(alignment: .top, spacing: 20) {
                                canvas(project).frame(maxWidth: 520)
                                VStack(spacing: 16) {
                                    layersPanel(project)
                                    inspector(project)
                                }
                                .frame(minWidth: 260, maxWidth: 400)
                            }
                        }
                    } else {
                        VStack(spacing: 16) {
                            canvas(project)
                            inspector(project)
                        }
                    }
                }
                .padding(.horizontal)
                .navigationTitle("editor.title")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: model.undo) { Label("editor.undo", systemImage: "arrow.uturn.backward") }.disabled(!model.canUndo)
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: model.redo) { Label("editor.redo", systemImage: "arrow.uturn.forward") }.disabled(!model.canRedo)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showRoom = true } label: { Label("room.title", systemImage: "person.2") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            if model.together { showRoom = true } else { showOutput = true }
                        } label: { Label("output.title", systemImage: "square.and.arrow.up") }
                    }
                }
                .sheet(isPresented: Binding(get: { filterFrame != nil }, set: { if !$0 { filterFrame = nil } })) {
                    if let id = filterFrame, let slot = project.slots.first(where: { $0.id == id }) {
                        FilterPickerView(
                            recipe: frameOnly ? project.recipe(for: id).look : project.design.look,
                            sample: StripRenderer.frame(slot, in: project, media: model.media, compare: true)?.cgImage
                        ) { recipe in setLook(recipe, frame: id) }
                    }
                }
                .fullScreenCover(isPresented: $showPencil) {
                    StripDrawingSheet(backdrop: StripRenderer.render(project, media: model.media, width: 720)) { png in
                        // Full-canvas layer above the photos (background layers fill the canvas; z 1 keeps it on top).
                        Task { await model.insert(png, category: .background, z: 1) }
                    }
                }
                .sheet(isPresented: $showStickers) {
                    StickerStudioSheet(
                        reference: project.slots.indices.contains(model.selectedSlot)
                            ? StripRenderer.frame(project.slots[model.selectedSlot], in: project, media: model.media) : nil,
                        addEmoji: { value, effect in
                            var layer = Layer(category: .sticker, content: .sticker(value), color: penColor)
                            layer.stickerEffect = effect
                            add(layer)
                        },
                        addImage: { data, effect in await model.insert(data, category: .sticker, effect: effect) }
                    )
                    .presentationDetents([.medium, .large])
                }
                .sheet(isPresented: $showScan) {
                    ScanStudioView(category: tab.category) { data, sound in
                        if tab.category == .sticker { StickerShelf.save(data) }
                        Task {
                            await model.insert(data, category: tab.category, sound: sound, effect: tab.category == .sticker ? .outline : .none)
                            showScan = false
                        }
                    }
                }
                .sheet(isPresented: $showSpatial) {
                    SpatialStudioView(category: tab.category, theme: project.design.theme.theme) { preset, image, modelBytes in
                        Task {
                            await model.insertSpatial(preset: preset, flattened: image, geometry: modelBytes, category: tab.category)
                            showSpatial = false
                        }
                    }
                }
                .sheet(item: $spatialEdit) { edit in
                    SpatialStudioView(category: edit.category, theme: edit.theme, initial: edit.preset, existingModel: edit.url) {
                        preset, image, modelBytes in
                        Task {
                            await model.insertSpatial(preset: preset, flattened: image, geometry: modelBytes,
                                                      category: edit.category, replacing: edit.id)
                            spatialEdit = nil
                        }
                    }
                }
                .sheet(isPresented: $showRoom) { HostRoomView(model: model, projectID: project.id) }
                .sheet(isPresented: $showMedia) {
                    MediaStudioView(model: model) {
                        showMedia = false
                        camera()
                    }
                }
                .sheet(isPresented: $showAgent) { EditingAgentView(model: model, selectedLayer: $selected, compare: $compare) }
                .sheet(isPresented: $showOutput) { ResultView(model: model, project: project) { showOutput = false } }
                .sheet(item: $file) { item in
                    NavigationStack {
                        VStack {
                            ShareLink(item: item.url) { Label("output.files", systemImage: "folder") }
                                .buttonStyle(.pirikuraGlassProminent)
                            Button("output.print") { printPDF(item.url) }
                        }
                        .padding()
                        .navigationTitle("output.files")
                        .toolbar { Button("common.done") { file = nil } }
                    }
                    .presentationDetents([.medium])
                }
                .sheet(isPresented: $showTheme) { PackApplySheet(model: model, project: project) }
                .task {
                    if model.openAgentOnEdit {
                        model.openAgentOnEdit = false
                        try? await Task.sleep(for: .milliseconds(350))
                        showAgent = true
                    }
                }
                .sheet(isPresented: $showNengajo) { NengajoSheet(model: model, project: project) }
                .onChange(of: project.design.layers.count) { before, after in
                    // A new sticker or object lands on the selected photo; bring the strip back into view so people see it.
                    guard after > before else { return }
                    let slots = project.design.layout.slots
                    let y = slots.indices.contains(model.selectedSlot) ? slots[model.selectedSlot].y + slots[model.selectedSlot].height / 2 : 0.5
                    withAnimation(.easeInOut(duration: 0.3)) { scroller.scrollTo(Self.canvasID, anchor: UnitPoint(x: 0.5, y: y)) }
                }
            }
        }
        }
    }

    private static let canvasID = "editor.canvas"

    /// The project with an in-progress on-canvas gesture applied, so the preview follows the finger.
    private func previewing(_ project: Project) -> Project {
        guard let live, let index = project.design.layers.firstIndex(where: { $0.id == live.id }) else { return project }
        var draft = project
        draft.design.layers[index].transform = live.transform
        return draft
    }

    private func canvas(_ project: Project) -> some View {
        let thumbnail = StripRenderer.render(previewing(project), media: model.media, width: 520, compare: compare, drawing: stroke)
        let target = project.design.layers.first { $0.id == selected && !$0.locked }
        return VStack(spacing: 10) {
            Image(uiImage: thumbnail)
                .resizable().scaledToFit().frame(maxHeight: 620)
                .id(Self.canvasID)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .accessibilityLabel(Text("editor.preview"))
                .overlay {
                    if !drawing, let target {
                        GeometryReader { geometry in
                            let shown = live?.id == target.id ? live!.transform : target.transform
                            Circle()
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .foregroundStyle(.tint)
                                .frame(width: 70 * shown.scale, height: 70 * shown.scale)
                                .position(x: shown.position.x * geometry.size.width, y: shown.position.y * geometry.size.height)
                                .allowsHitTesting(false)
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(handles(for: target, in: geometry.size))
                        }
                        .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if !drawing, let target {
                        HStack(spacing: 6) {
                            StatusBadge(kind: badge(for: target))
                            Text("editor.handlesHint").font(.caption2)
                        }
                        .padding(6)
                        .modifier(GlassChip())
                        .padding(8)
                    }
                }
                .overlay {
                    if drawing {
                        GeometryReader { geometry in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                    .onChanged { value in
                                        let x = max(0, min(1, value.location.x / geometry.size.width))
                                        let y = max(0, min(1, value.location.y / geometry.size.height))
                                        var points = stroke ?? []
                                        if points.count < 512 { points.append(PirikuraCore.Point(x: x, y: y)); stroke = points }
                                    }
                                    .onEnded { _ in
                                        if let stroke, stroke.count > 1 {
                                            if erasing { erase(along: stroke) }
                                            else { add(Layer(content: .drawing(stroke), color: penColor, style: pen.raw)) }
                                        }
                                        stroke = nil
                                    })
                        }
                    }
                }
            HStack {
                Button(compare ? "editor.showEdits" : "editor.showOriginal") { compare.toggle() }.buttonStyle(.pirikuraGlass)
                Button("editor.camera", action: camera).buttonStyle(.pirikuraGlass)
            }
            .padding(.bottom, 6)
        }
    }

    private func inspector(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("editor.tools", selection: $tab) {
                ForEach(Tab.allCases) { value in Text(LocalizedStringKey("editor." + value.rawValue)).tag(value) }
            }.pickerStyle(.segmented)
            if tab == .filters { filterControls(project) }
            else { assetControls(project) }
            if let layer = project.design.layers.first(where: { $0.id == selected }) { adjust(layer) }
            if !project.design.layers.isEmpty {
                Picker("editor.layer", selection: $selected) {
                    Text("editor.noLayer").tag(UUID?.none)
                    ForEach(project.design.layers) { layer in
                        switch layer.content {
                        case let .text(value), let .sticker(value): Text(verbatim: value).tag(Optional(layer.id))
                        case .drawing: Text("editor.drawing").tag(Optional(layer.id))
                        case .image: Text("editor.image").tag(Optional(layer.id))
                        case .spatial: Text("studio.model3d").tag(Optional(layer.id))
                        }
                    }
                }
            }
            HStack {
                Button("editor.theme") { showTheme = true }.buttonStyle(.pirikuraGlass)
                if project.design.theme.theme == .newYear {
                    Button("nengajo.title") { showNengajo = true }.buttonStyle(.pirikuraGlass)
                }
            }
            Button("media.title") { showMedia = true }.buttonStyle(.pirikuraGlass)
            Button("agent.title") { showAgent = true }.buttonStyle(.pirikuraGlass)
            Toggle("editor.plain", isOn: $forcePlain)
            if let message = model.message { Text(message).foregroundStyle(.secondary) }
        }
        .padding(14)
        .modifier(StudioPanel())
    }

    private func filterControls(_ project: Project) -> some View {
        let id = project.slots[model.selectedSlot].id
        let chosen = frameOnly ? project.recipe(for: id).look : project.design.look
        return VStack(alignment: .leading, spacing: 12) {
            Picker("editor.layout", selection: Binding(get: { project.design.layout }, set: { layout in model.edit { $0.layout = layout } })) {
                ForEach(Layout.allCases) { layout in Text(LocalizedStringKey("layout." + layout.rawValue)).tag(layout) }
            }
            Toggle("editor.frameOnly", isOn: $frameOnly)
            if frameOnly {
                Picker("camera.frame", selection: $model.selectedSlot) {
                    ForEach(0..<4) { index in Text("camera.slot \(index + 1)").tag(index) }
                }
                let crop = project.recipe(for: id).crop
                Slider(value: Binding(get: { crop.width }, set: { edge in setCrop(id, edge: edge, centerX: crop.x + crop.width / 2, centerY: crop.y + crop.height / 2) }),
                       in: 0.45...1) { Text("editor.crop") }
                if crop.width < 0.999 {
                    Slider(value: Binding(get: { crop.x + crop.width / 2 }, set: { setCrop(id, edge: crop.width, centerX: $0, centerY: crop.y + crop.height / 2) }),
                           in: crop.width / 2...(1 - crop.width / 2)) { Text("editor.cropHorizontal") }
                    Slider(value: Binding(get: { crop.y + crop.height / 2 }, set: { setCrop(id, edge: crop.width, centerX: crop.x + crop.width / 2, centerY: $0) }),
                           in: crop.height / 2...(1 - crop.height / 2)) { Text("editor.cropVertical") }
                }
            }
            frameOrder(project)
            Picker("look.label", selection: Binding(get: { chosen.style }, set: { style in
                setLook(LookRecipe(style: style, intensity: chosen.intensity, adjust: chosen.adjust), frame: id)
            })) {
                ForEach(Look.allCases) { style in Text(LocalizedStringKey("look." + style.rawValue)).tag(style) }
            }
            Button {
                filterFrame = id
            } label: {
                Label {
                    if let filter = chosen.filter { Text(LocalizedStringKey("filter." + filter)) } else { Text("filters.all") }
                } icon: { Image(systemName: "camera.filters") }
            }
            .accessibilityIdentifier("editor.allFilters")
            Slider(value: Binding(get: { chosen.intensity }, set: { value in
                var recipe = chosen
                recipe.intensity = value
                setLook(recipe, frame: id)
            }), in: 0...1) { Text("look.intensity") }
            if let packLook = project.design.theme.theme.coordinatedLook {
                Button("editor.packLook") { setLook(packLook, frame: id) }
            }
            Button("editor.reset") { setLook(LookRecipe(), frame: id) }
            Toggle("editor.retouch", isOn: Binding(get: { project.design.retouch != nil },
                                                    set: { on in model.edit { $0.retouch = on ? 0.5 : nil } }))
            if let amount = project.design.retouch {
                Slider(value: Binding(get: { amount }, set: { value in model.edit { $0.retouch = value } }), in: 0.1...1) {
                    Text("editor.retouchAmount")
                }
            }
            Text("editor.retouchFooter").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func setLook(_ look: LookRecipe, frame: UUID) {
        model.edit {
            if frameOnly {
                var recipe = $0.frames[frame] ?? FrameRecipe(look: $0.look)
                recipe.look = look
                $0.frames[frame] = recipe
            } else {
                $0.look = look
                for id in $0.frames.keys { $0.frames[id]?.look = look }
            }
        }
    }

    private func assetControls(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if tab != .background {
                // New stickers, emoji, Genmoji and 3D objects land in the middle of this photo.
                Picker("editor.placeOn", selection: $model.selectedSlot) {
                    ForEach(project.slots.indices, id: \.self) { index in Text(verbatim: "\(index + 1)").tag(index) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("editor.placeOn")
                Text("editor.placeOnHint").font(.caption).foregroundStyle(.secondary)
            }
            if tab == .sticker {
                HStack {
                    TextField("editor.caption", text: $caption).textFieldStyle(.roundedBorder)
                        .modifier(WritingToolsCaption())
                    TranslateCaptionButton(caption: $caption)
                    Button("editor.add") {
                        add(Layer(content: .text(caption), color: penColor, style: textStyle.rawValue))
                        caption = ""
                    }.disabled(caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(TextStyle.allCases) { style in
                            Button { textStyle = style } label: {
                                Text(LocalizedStringKey("text.style." + style.rawValue))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .foregroundStyle(textStyle == style ? Color.white : Color.primary)
                                    .modifier(StudioPanel(cornerRadius: 999, tint: textStyle == style ? .pirikuraFill : nil, interactive: true))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(textStyle == style ? .isSelected : [])
                        }
                    }
                }
                HStack {
                    if let greeting = project.design.theme.theme.greeting(for: project.design.language) {
                        Button("editor.packGreeting") { caption = greeting }
                    }
                    Button("editor.dateStamp") {
                        add(Layer(content: .text(StickerCatalog.dateStamp(.now)), transform: LayerTransform(position: PirikuraCore.Point(x: 0.78, y: 0.94)),
                                  color: penColor, style: TextStyle.stamp.rawValue))
                    }
                }
                inkPicker
                Button { showStickers = true } label: {
                    Label("stickers.open", systemImage: "face.smiling.inverse").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pirikuraGlassProminent)
                .accessibilityIdentifier("editor.emojiStickers")
                Menu {
                    ForEach(FaceStickerSet.allCases) { set in
                        Button(LocalizedStringKey("faceStickers." + set.rawValue)) { model.addFaceStickers(set) }
                    }
                } label: {
                    Label("faceStickers.addToFaces", systemImage: "face.dashed").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pirikuraGlass)
                .accessibilityIdentifier("editor.faceStickers")
                Picker("sticker.category", selection: $stickerCategory) {
                    ForEach(StickerCatalog.Category.allCases) { Text(LocalizedStringKey("sticker.category." + $0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(StickerCatalog.stickers(stickerCategory, theme: project.design.theme.theme), id: \.self) { icon in
                        Button { add(Layer(category: .sticker, content: .sticker(icon), color: penColor)) } label: {
                            Text(verbatim: icon).font(.title2).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.pirikuraGlass)
                    }
                }
                Button { showPencil = true } label: {
                    Label("drawing.open", systemImage: "pencil.tip.crop.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pirikuraGlass)
                .accessibilityIdentifier("editor.pencil")
                Toggle("editor.drawing", isOn: $drawing)
                if drawing { penControls }
            } else {
                if tab == .background {
                    HStack(spacing: 6) {
                        StatusBadge(kind: .flat)
                        Text("backdrop.flatHint").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    ForEach(icons(project.design.theme.theme), id: \.self) { icon in
                        Button {
                            add(Layer(
                                category: tab.category, content: .sticker(icon),
                                transform: LayerTransform(scale: tab.category == .background ? 3 : 1, z: tab == .background ? -1 : 0)
                            ))
                        } label: { Text(verbatim: icon).font(.title2).frame(minWidth: 32, minHeight: 38) }
                            .buttonStyle(.pirikuraGlass)
                    }
                }
            }
            HStack(spacing: 6) {
                Button { showScan = true } label: { Label("studio.scan", systemImage: "viewfinder") }
                    .buttonStyle(.pirikuraGlassProminent)
                if tab != .sticker { StatusBadge(kind: .depth) }
            }
            HStack(spacing: 6) {
                Button { showSpatial = true } label: { Label("studio.model3d", systemImage: "cube") }
                    .buttonStyle(.pirikuraGlass)
                StatusBadge(kind: .model)
            }
        }
    }

    private var inkPicker: some View {
        HStack(spacing: 8) {
            ForEach(Self.inks, id: \.self) { ink in
                Button { penColor = ink } label: {
                    Circle().fill(Color(hex: ink)).frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(penColor == ink ? Color.primary : Color.secondary.opacity(0.3), lineWidth: penColor == ink ? 2.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: ink))
                .accessibilityAddTraits(penColor == ink ? .isSelected : [])
            }
        }
    }

    private var penControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("pen.kind", selection: Binding(get: { erasing ? "eraser" : pen.kind.rawValue }, set: { value in
                if value == "eraser" { erasing = true } else { erasing = false; pen.kind = PenStyle.Kind(rawValue: value) ?? .marker }
            })) {
                ForEach(PenStyle.Kind.allCases) { Text(LocalizedStringKey("pen." + $0.rawValue)).tag($0.rawValue) }
                Text("pen.eraser").tag("eraser")
            }
            .pickerStyle(.segmented)
            if !erasing {
                Picker("pen.size", selection: $pen.size) {
                    Text("pen.fine").tag(1); Text("pen.medium").tag(2); Text("pen.bold").tag(3)
                }
                .pickerStyle(.segmented)
            } else {
                Text("pen.eraserHint").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// iPad landscape: tools as a vertical rail beside the canvas.
    private var toolRail: some View {
        VStack(spacing: 10) {
            ForEach(Tab.allCases) { value in
                Button { tab = value } label: {
                    Image(systemName: railSymbol(value)).font(.title3)
                        .frame(width: 48, height: 48)
                        .foregroundStyle(tab == value ? Color.white : Color.primary)
                        .modifier(StudioPanel(cornerRadius: 12, tint: tab == value ? .pirikuraFill : nil, interactive: true))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey("editor." + value.rawValue)))
                .accessibilityAddTraits(tab == value ? .isSelected : [])
            }
            Divider().frame(width: 36)
            Button { showTheme = true } label: { Image(systemName: "sparkles").font(.title3).frame(width: 48, height: 48) }
                .buttonStyle(.plain).accessibilityLabel(Text("editor.theme"))
            Button { showAgent = true } label: { Image(systemName: "wand.and.stars").font(.title3).frame(width: 48, height: 48) }
                .buttonStyle(.plain).accessibilityLabel(Text("agent.title"))
        }
        .padding(8)
        .modifier(StudioPanel(cornerRadius: 20))
    }

    private func railSymbol(_ tab: Tab) -> String {
        switch tab {
        case .filters: "camera.filters"
        case .sticker: "star.bubble"
        case .background: "photo.artframe"
        case .object: "cube"
        }
    }

    /// Layers, top first: select, lock, and move forward or back.
    private func layersPanel(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("editor.layers").font(.headline)
            if project.design.layers.isEmpty {
                Text("editor.noLayers").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(project.design.layers.sorted { $0.transform.z > $1.transform.z }) { layer in
                HStack(spacing: 8) {
                    Button { selected = layer.id } label: {
                        HStack {
                            layerTitle(layer).lineLimit(1)
                            Spacer()
                            StatusBadge(kind: badge(for: layer))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { update(layer) { $0.locked.toggle() } } label: { Image(systemName: layer.locked ? "lock.fill" : "lock.open") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("editor.lock"))
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .modifier(StudioPanel(cornerRadius: 10, tint: selected == layer.id ? Color.pirikuraFill.opacity(0.3) : nil))
                .accessibilityAddTraits(selected == layer.id ? .isSelected : [])
            }
        }
        .padding(14)
        .modifier(StudioPanel())
    }

    private func layerTitle(_ layer: Layer) -> Text {
        switch layer.content {
        case let .text(value), let .sticker(value): Text(verbatim: value)
        case .drawing: Text("editor.drawing")
        case .image: Text("editor.image")
        case .spatial: Text("studio.model3d")
        }
    }

    /// Drag to move, pinch to resize and twist to rotate the selected layer. One undo step per gesture.
    private func handles(for layer: Layer, in size: CGSize) -> some Gesture {
        let drag = DragGesture(minimumDistance: 2)
        let pinch = MagnifyGesture()
        let twist = RotateGesture()
        return SimultaneousGesture(drag, SimultaneousGesture(pinch, twist))
            .onChanged { value in
                let base = gestureBase ?? layer.transform
                if gestureBase == nil { gestureBase = base }
                var next = base
                if let move = value.first {
                    next.position.x = min(1, max(0, base.position.x + move.translation.width / max(1, size.width)))
                    next.position.y = min(1, max(0, base.position.y + move.translation.height / max(1, size.height)))
                }
                if let magnify = value.second?.first { next.scale = min(5, max(0.1, base.scale * magnify.magnification)) }
                if let rotate = value.second?.second { next.rotation = base.rotation + rotate.rotation.degrees }
                live = (layer.id, next)
            }
            .onEnded { _ in
                if let live, live.id == layer.id { update(layer) { $0.transform = live.transform } }
                live = nil
                gestureBase = nil
            }
    }

    /// Places the layer just above the largest face in the selected frame and sizes it to that face.
    /// Faces are found on this phone with Vision; nothing is uploaded.
    private func pinToFace(_ layer: Layer, in project: Project) {
        let index = model.selectedSlot
        guard let image = StripRenderer.frame(project.slots[index], in: project, media: model.media)?.cgImage else { return }
        let request = VNDetectFaceRectanglesRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox else {
            model.message = "editor.noFace"
            return
        }
        // Work in strip pixels: the frame is drawn aspect-fill into its slot.
        let strip = CGSize(width: 1000, height: 1000 / project.design.layout.aspectRatio)
        let slot = project.design.layout.slots[index]
        let box = CGRect(x: slot.x * strip.width, y: slot.y * strip.height, width: slot.width * strip.width, height: slot.height * strip.height)
        let size = CGSize(width: image.width, height: image.height)
        let scale = max(box.width / size.width, box.height / size.height)
        let origin = CGPoint(x: box.midX - size.width * scale / 2, y: box.midY - size.height * scale / 2)
        let faceTop = CGPoint(x: origin.x + face.midX * size.width * scale, y: origin.y + (1 - face.maxY) * size.height * scale)
        let faceWidth = face.width * size.width * scale
        let x = min(max(faceTop.x, box.minX), box.maxX) / strip.width
        let y = min(max(faceTop.y - faceWidth * 0.18, box.minY), box.maxY) / strip.height
        update(layer) {
            $0.transform.position = PirikuraCore.Point(x: x, y: y)
            $0.transform.scale = min(5, max(0.1, faceWidth / (strip.width * 0.1) * 0.9))
            $0.transform.z = max($0.transform.z, 1)
        }
    }

    private func badge(for layer: Layer) -> StatusBadge.Kind {
        if case .spatial = layer.content { return .model }
        return .flat
    }

    /// Removes drawing layers that the eraser stroke passes over.
    private func erase(along path: [PirikuraCore.Point]) {
        model.edit { design in
            design.layers.removeAll { layer in
                guard !layer.locked, case let .drawing(points) = layer.content else { return false }
                let offsetX = layer.transform.position.x - 0.5, offsetY = layer.transform.position.y - 0.5
                return points.contains { point in
                    path.contains { hypot(point.x + offsetX - $0.x, point.y + offsetY - $0.y) < 0.03 }
                }
            }
        }
    }

    private func setCrop(_ id: UUID, edge: Double, centerX: Double, centerY: Double) {
        model.edit { design in
            var recipe = design.frames[id] ?? FrameRecipe(look: design.look)
            let x = min(max(0, centerX - edge / 2), 1 - edge), y = min(max(0, centerY - edge / 2), 1 - edge)
            recipe.crop = NormalizedRect(x: x, y: y, width: edge, height: edge)
            design.frames[id] = recipe
        }
    }

    /// Frame order as thumbnails: drag one onto another to move it there.
    private func frameOrder(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("editor.frameOrder").font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                ForEach(Array(project.slots.enumerated()), id: \.element.id) { index, slot in
                    Group {
                        if let image = StripRenderer.frame(slot, in: project, media: model.media) {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Color(uiColor: .secondarySystemBackground).overlay(Text(verbatim: "\(index + 1)").foregroundStyle(.secondary))
                        }
                    }
                    .frame(width: 54, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(model.selectedSlot == index ? Color.pirikuraAccent : .clear, lineWidth: 2))
                    .onTapGesture { model.selectedSlot = index }
                    .draggable(String(index))
                    .dropDestination(for: String.self) { items, _ in
                        guard let from = items.first.flatMap(Int.init), from != index else { return false }
                        moveFrame(from, to: index)
                        return true
                    }
                    .accessibilityLabel(Text("camera.slot \(index + 1)"))
                    .accessibilityActions {
                        if index > 0 { Button("editor.earlier") { moveFrame(index, to: index - 1) } }
                        if index < 3 { Button("editor.later") { moveFrame(index, to: index + 1) } }
                    }
                }
            }
        }
    }

    private func moveFrame(_ from: Int, to: Int) {
        var position = from
        while position != to {
            let step = to > position ? 1 : -1
            model.reorderFrame(position, by: step)
            position += step
        }
    }

    private func adjust(_ layer: Layer) -> some View {
        VStack(alignment: .leading) {
            if case .text = layer.content {
                Picker("text.style", selection: Binding(get: { layer.textStyle }, set: { style in update(layer) { $0.style = style.rawValue } })) {
                    ForEach(TextStyle.allCases) { Text(LocalizedStringKey("text.style." + $0.rawValue)).tag($0) }
                }
                .disabled(layer.locked)
            }
            if layer.category != .background, layer.takesStickerEffect {
                Picker("stickers.effect", selection: Binding(get: { layer.stickerEffect }, set: { effect in update(layer) { $0.stickerEffect = effect } })) {
                    ForEach(StickerEffect.allCases) { Text(LocalizedStringKey("stickers.effect." + $0.rawValue)).tag($0) }
                }
                .accessibilityIdentifier("editor.stickerEffect")
                .disabled(layer.locked)
            }
            Toggle("editor.lock", isOn: Binding(get: { layer.locked }, set: { value in update(layer) { $0.locked = value } }))
            Group {
                Slider(value: Binding(get: { layer.transform.position.x }, set: { amount in update(layer) { $0.transform.position.x = amount } }),
                       in: 0...1) { Text("editor.positionX") }
                Slider(value: Binding(get: { layer.transform.position.y }, set: { amount in update(layer) { $0.transform.position.y = amount } }),
                       in: 0...1) { Text("editor.positionY") }
                Slider(value: Binding(get: { layer.transform.scale }, set: { amount in update(layer) { $0.transform.scale = amount } }),
                       in: 0.1...5) { Text("editor.scale") }
                Slider(value: Binding(get: { layer.transform.rotation }, set: { amount in update(layer) { $0.transform.rotation = amount } }),
                       in: -180...180) { Text("editor.rotate") }
                HStack {
                    Button("editor.behind") { update(layer) { $0.transform.z -= 1 } }
                    Button("editor.front") { update(layer) { $0.transform.z += 1 } }
                }
            }.disabled(layer.locked)
            HStack {
                Button("album.duplicate") { add(layer.duplicate()) }
                Button("album.delete", role: .destructive) {
                    model.edit { $0.layers.removeAll { $0.id == layer.id } }
                    selected = nil
                }.disabled(layer.locked)
            }
            if case let .spatial(preset) = layer.content {
                Button("studio.flatten") { update(layer) { $0.content = .image(preset.flattened) } }
                    .disabled(layer.locked)
            }
            if layer.category != .background, let project = model.project {
                Button { pinToFace(layer, in: project) } label: { Label("editor.pinToFace \(model.selectedSlot + 1)", systemImage: "face.smiling") }
                    .disabled(layer.locked || project.slots[model.selectedSlot].shot == nil)
            }
            if case let .spatial(preset) = layer.content, let project = model.project {
                Button("studio.editModel") {
                    Task {
                        let path = if let reference = preset.model { await model.fileURL(reference, project: project.id) } else { nil as URL? }
                        let originalTheme = preset.id.split(separator: ".").first.flatMap { Theme(rawValue: String($0)) }
                        spatialEdit = SpatialEdit(id: layer.id, category: layer.category, theme: originalTheme ?? project.design.theme.theme,
                                                  preset: preset, url: path)
                    }
                }.disabled(layer.locked)
            }
        }
    }

    private func update(_ layer: Layer, using change: (inout Layer) -> Void) {
        model.edit {
            guard let index = $0.layers.firstIndex(where: { $0.id == layer.id }) else { return }
            change(&$0.layers[index])
        }
    }

    private func add(_ layer: Layer) {
        var layer = layer
        // Stickers and objects land on the selected photo, not in the gap between frames.
        if layer.category != .background, layer.transform.position == .center { layer.transform.position = model.placement() }
        model.edit { $0.layers.append(layer) }
        selected = layer.id
    }

    private func icons(_ theme: Theme) -> [String] {
        switch theme {
        case .booth: ["★", "♥", "✦", "✿"]
        case .christmas: ["🎄", "🎁", "🔔", "✦"]
        case .winter: ["❄", "✦", "🌙", "⛄"]
        case .newYear: ["🌸", "🎍", "🌅", "✦"]
        }
    }

    private func themePicker(_ project: Project) -> some View {
        NavigationStack {
            List(Theme.allCases) { theme in
                Button {
                    model.edit { $0.theme = ThemeReference(theme: theme) }
                    showTheme = false
                } label: {
                    HStack {
                        Circle().fill(Color(uiColor: StripRenderer.colors(theme).paper)).frame(width: 22, height: 22)
                        Text(LocalizedStringKey("theme." + theme.rawValue))
                        if project.design.theme.theme == theme { Spacer(); Image(systemName: "checkmark") }
                    }
                }
            }.navigationTitle("editor.theme")
        }
        .presentationDetents([.medium])
    }

    private func queueFile(_ bytes: Data, named filename: String) {
        do {
            let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(filename)
            try bytes.write(to: url, options: .atomic)
            showOutput = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                file = EditorFile(url: url)
            }
        } catch { model.message = "error.export" }
    }

    private func printPDF(_ url: URL) {
        let controller = UIPrintInteractionController.shared
        controller.printingItem = url
        controller.present(animated: true)
    }

    private struct EditorFile: Identifiable { let url: URL; var id: URL { url } }
    private struct SpatialEdit: Identifiable {
        let id: UUID
        let category: Layer.Category
        let theme: Theme
        let preset: SpatialPresets
        let url: URL?
    }
}

/// Apple Intelligence Writing Tools (rewrite, proofread, make it friendlier) on the caption field, iOS 18.
private struct WritingToolsCaption: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.writingToolsBehavior(.complete) } else { content }
    }
}

/// Translates the caption on the device with Apple's Translation framework (English, Japanese, Korean and more).
private struct TranslateCaptionButton: View {
    @Binding var caption: String
    @State private var showing = false

    var body: some View {
        #if canImport(Translation)
        if #available(iOS 17.4, *) {
            Button { showing = true } label: { Label("editor.translate", systemImage: "translate").labelStyle(.iconOnly) }
                .disabled(caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .translationPresentation(isPresented: $showing, text: caption) { translated in caption = translated }
                .accessibilityLabel(Text("editor.translate"))
                .accessibilityIdentifier("editor.translate")
        }
        #endif
    }
}
