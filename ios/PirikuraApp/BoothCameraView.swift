import AVFoundation
import AVKit
import PhotosUI
import PirikuraCore
import SwiftUI

struct BoothCameraView: View {
    @Bindable var model: BoothModel
    let edit: () -> Void
    @State private var camera = CameraController()
    @State private var picked: [PhotosPickerItem] = []
    @AppStorage("mirrorFrontShots") private var mirror = false
    @AppStorage("countdownHaptics") private var haptic = false
    @AppStorage("leadingControls") private var leading = false
    @AppStorage("cameraPrimerShown") private var primerShown = false
    @State private var needsPrimer = AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
    @State private var showSetup = false
    @State private var showSettings = false
    @State private var showReview = false
    @State private var showFilters = false
    @State private var flashing = false
    @State private var savedBrightness: CGFloat?
    @State private var pinchStart: CGFloat?
    @State private var focusPoint: CGPoint?
    @State private var setupShownFor: UUID?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var look: LookRecipe { model.project?.design.look ?? LookRecipe() }
    private var pose: LocalizedStringKey {
        // Build the key as a plain String first: interpolating inside LocalizedStringKey makes a format key
        // ("pose.%@.%lld") that matches no string, so the raw key showed on screen.
        let key = "pose.\(model.together ? "group" : "solo").\(min(3, max(0, model.activeShot ?? model.selectedSlot)))"
        return LocalizedStringKey(key)
    }

    var body: some View {
        ScrollView {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    viewfinder.frame(maxWidth: 520)
                    controls.frame(minWidth: 280, idealWidth: 320)
                }
                VStack(spacing: 16) { viewfinder; controls }
            }
            .frame(maxWidth: 900)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(model.together ? "home.together" : "home.solo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showSetup = true } label: { Label("camera.setup", systemImage: "square.grid.2x2") }
                    .disabled(model.capturing)
                Button { showSettings = true } label: { Label("camera.settings", systemImage: "gearshape") }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("camera.edit", action: edit).disabled(model.capturing)
            }
        }
        .task {
            #if DEBUG
            // UI tests on the simulator (no camera) fill the four frames with colorful test cards.
            if UserDefaults.standard.bool(forKey: "PirikuraFixtureShots"), model.capturedCount == 0 {
                setupShownFor = model.project?.id
                await model.importPhotos(FixtureShots.make())
                return
            }
            #endif
            if model.project.map({ $0.slots.allSatisfy { $0.shot == nil } }) == true, setupShownFor != model.project?.id {
                setupShownFor = model.project?.id
                showSetup = true
            }
            guard !needsPrimer || primerShown else { return }
            await startCamera()
        }
        .onChange(of: look) { _, recipe in camera.look(recipe) }
        .modifier(HardwareShutter(action: shootFromHardware))
        .onAppear {
            camera.screenFlash = { on in
                if on {
                    savedBrightness = UIScreen.main.brightness
                    UIScreen.main.brightness = 1
                } else if let savedBrightness {
                    UIScreen.main.brightness = savedBrightness
                }
                flashing = on
            }
            camera.faceSet = model.faceSet
            camera.filterChoices = [(nil, String(localized: "look.original"))] + CameraFilterChoices.ids.map {
                ($0, String(localized: String.LocalizationValue("filter." + $0)))
            }
            camera.filterPicked = { id in model.edit { $0.look = LookRecipe(style: .original, intensity: 1, filter: id) } }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                if !needsPrimer || primerShown { Task { await startCamera() } }
            } else { model.stopCapture(); camera.stop() }
        }
        .onChange(of: model.capturing) { wasCapturing, capturing in
            if wasCapturing, !capturing, model.capturedCount == 4 { showReview = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            // The window finishes rotating shortly after the device reports a new orientation.
            Task { try? await Task.sleep(for: .milliseconds(400)); camera.matchInterface() }
        }
        .onDisappear { model.stopCapture(); camera.stop() }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var photos: [Data] = []
                for item in items.prefix(4) {
                    if let bytes = try? await item.loadTransferable(type: Data.self) { photos.append(bytes) }
                }
                if photos.isEmpty { model.message = "error.import" } else { await model.importPhotos(photos) }
                picked = []
                if model.capturedCount == 4 { showReview = true }
            }
        }
        .sheet(isPresented: $showSetup) { ShootSetupSheet(model: model) }
        .sheet(isPresented: $showFilters) {
            FilterPickerView(recipe: look, sample: camera.preview) { recipe in model.edit { $0.look = recipe } }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSettings) {
            CaptureSettingsSheet(model: model, mirror: $mirror, haptic: $haptic, leading: $leading)
        }
        .sheet(isPresented: $showReview) {
            ReviewFourSheet(model: model) { slot in
                model.selectedSlot = slot
                showReview = false
            } edit: {
                showReview = false
                edit()
            }
        }
    }

    private func startCamera() async {
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        await camera.start()
        needsPrimer = false
        camera.look(look)
        camera.matchInterface()
    }

    @ViewBuilder
    private var posePrompt: some View {
        let index = model.activeShot ?? model.selectedSlot
        if let project = model.project, project.capsuleSource != nil, let cue = project.mediaPlan?.captions[project.slots[index].id],
           !cue.isEmpty {
            Text(verbatim: cue)
        } else {
            Text(pose)
        }
    }

    private var viewfinder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.black)
            #if DEBUG
            Text(verbatim: camera.diagnostics).font(.system(size: 1)).opacity(0.01)
                .accessibilityIdentifier("camera.diagnostics").accessibilityLabel(Text(verbatim: camera.diagnostics))
            #endif
            if camera.isReady || camera.preview != nil {
                GeometryReader { area in
                    Group {
                        if camera.previewRenderer.isAvailable {
                            CameraPreview(renderer: camera.previewRenderer)
                        } else if let image = camera.preview {
                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                        }
                    }
                    .frame(width: area.size.width, height: area.size.height).clipped()
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let point = CGPoint(x: location.x / max(1, area.size.width), y: location.y / max(1, area.size.height))
                        camera.focus(at: point)
                        focusPoint = location
                        Task { try? await Task.sleep(for: .seconds(1)); focusPoint = nil }
                    }
                    .gesture(MagnifyGesture()
                        .onChanged { value in
                            let start = pinchStart ?? camera.zoom
                            pinchStart = start
                            let limit = camera.zoomPresets.last.map { max($0 * 2, 5) } ?? 5
                            camera.setZoom(min(limit, max(camera.zoomPresets.first ?? 1, start * value.magnification)))
                        }
                        .onEnded { _ in pinchStart = nil })
                    .overlay {
                        if let focusPoint {
                            RoundedRectangle(cornerRadius: 6).stroke(.yellow, lineWidth: 1.5).frame(width: 70, height: 70)
                                .position(focusPoint).allowsHitTesting(false)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .accessibilityIdentifier("camera.viewfinder")
            }
            if needsPrimer && !primerShown {
                primer
            } else if camera.isDenied {
                denied
            } else if let countdown = model.countdown {
                Text(countdown, format: .number).font(.system(size: 96, weight: .black, design: .rounded))
                    .foregroundStyle(.white).shadow(radius: 6)
                    .accessibilityLabel(Text("camera.countdown \(countdown)"))
                    .contentTransition(reduceMotion ? .identity : .numericText())
            }
            VStack {
                HStack {
                    frameDots
                    Spacer()
                    if model.prompts && camera.isReady {
                        posePrompt.font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .modifier(GlassChip())
                    }
                }
                Spacer()
                if camera.isReady { lensBar }
                lookCarousel
            }
            .padding(12)
        }
        .aspectRatio(4.0 / 5.0, contentMode: .fit)
        .overlay {
            // Front "flash": a full-brightness white screen lights the face for the shot.
            if flashing { Color.white.ignoresSafeArea().allowsHitTesting(false) }
        }
    }

    /// Zoom presets, flash or screen flash, Center Stage and face stickers, over the bottom of the preview.
    private var lensBar: some View {
        GlassGroup { HStack(spacing: 8) {
            if camera.zoomPresets.count > 1 {
                ForEach(camera.zoomPresets, id: \.self) { preset in
                    let selected = abs(camera.zoom - preset) < 0.05
                    Button { camera.setZoom(preset) } label: {
                        Text(zoomLabel(preset, selected: selected ? camera.zoom : nil))
                            .font(.caption.weight(.bold)).monospacedDigit()
                            .frame(minWidth: 34, minHeight: 34)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .modifier(StudioPanel(cornerRadius: 999, tint: selected ? .pirikuraFill : nil, interactive: true))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("camera.zoom \(zoomLabel(preset, selected: nil))"))
                    .accessibilityIdentifier("camera.zoom.\(zoomLabel(preset, selected: nil))")
                }
            }
            Spacer()
            if camera.hasFlash || camera.position == .front {
                Button { camera.flashOn.toggle() } label: {
                    Image(systemName: camera.flashOn ? "bolt.fill" : "bolt.slash")
                        .frame(width: 34, height: 34).foregroundStyle(camera.flashOn ? Color.white : Color.primary)
                        .modifier(StudioPanel(cornerRadius: 999, tint: camera.flashOn ? .pirikuraFill : nil, interactive: true))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(camera.position == .front ? "camera.screenFlash" : "camera.flash"))
                .accessibilityIdentifier("camera.flash")
            }
            if camera.centerStageAvailable {
                Button { camera.centerStage.toggle() } label: {
                    Image(systemName: "person.crop.square.badge.camera")
                        .frame(width: 34, height: 34).foregroundStyle(camera.centerStage ? Color.white : Color.primary)
                        .modifier(StudioPanel(cornerRadius: 999, tint: camera.centerStage ? .pirikuraFill : nil, interactive: true))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("camera.centerStage"))
            }
            Menu {
                Button("faceStickers.none") { setFaceSet(nil) }
                ForEach(FaceStickerSet.allCases) { set in
                    Button(LocalizedStringKey("faceStickers." + set.rawValue)) { setFaceSet(set) }
                }
            } label: {
                Image(systemName: "face.dashed")
                    .frame(width: 34, height: 34).foregroundStyle(model.faceSet != nil ? Color.white : Color.primary)
                    .modifier(StudioPanel(cornerRadius: 999, tint: model.faceSet != nil ? .pirikuraFill : nil, interactive: true))
            }
            .accessibilityLabel(Text("faceStickers.title"))
            .accessibilityIdentifier("camera.faceStickers")
        } }
    }

    private func setFaceSet(_ set: FaceStickerSet?) {
        model.faceSet = set
        camera.faceSet = set
    }

    private func zoomLabel(_ preset: CGFloat, selected: CGFloat?) -> String {
        let value = selected ?? preset
        let text = value < 1 ? String(format: ".%d", Int((value * 10).rounded())) : String(format: value == value.rounded() ? "%.0f" : "%.1f", value)
        return text + (selected != nil ? "×" : "")
    }

    private func shootFromHardware() {
        guard camera.isReady, !model.capturing else { return }
        model.capture(using: camera, sequence: model.capturedCount == 0, mirror: mirror && camera.position == .front,
                      haptic: haptic, delay: model.capturedCount == 0)
    }

    private var frameDots: some View {
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { index in
                let done = model.project?.slots[index].shot != nil
                Circle()
                    .fill(done ? Color.primary : Color.primary.opacity(0.35))
                    .overlay(Circle().strokeBorder(Color.primary, lineWidth: index == (model.activeShot ?? model.selectedSlot) ? 2 : 0).padding(-3))
                    .frame(width: 8, height: 8)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .modifier(GlassChip())
        .accessibilityElement()
        .accessibilityLabel(Text("camera.progress \(model.capturedCount)"))
    }

    /// Looks as glass chips over the preview, dimmed behind so labels stay readable on bright frames.
    private var lookCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { showFilters = true } label: {
                    Label {
                        if let id = look.filter { Text(LocalizedStringKey("filter." + id)) } else { Text("filters.all") }
                    } icon: { Image(systemName: "camera.filters") }
                    .font(.footnote.weight(look.filter != nil ? .bold : .medium))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .foregroundStyle(look.filter != nil ? Color.white : Color.primary)
                    .background { if look.filter != nil { Capsule().fill(Color.pirikuraFill) } }
                    .modifier(GlassChip())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("camera.allFilters")
                ForEach(Look.allCases) { style in
                    let selected = look.style == style && look.filter == nil
                    Button { model.edit { $0.look.style = style; $0.look.filter = nil } } label: {
                        Text(LocalizedStringKey("look." + style.rawValue))
                            .font(.footnote.weight(selected ? .bold : .medium))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background { if selected { Capsule().fill(Color.pirikuraFill) } }
                            .modifier(GlassChip())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(6)
        }
        .disabled(model.capturing)
    }

    private var primer: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.aperture").font(.system(size: 44)).foregroundStyle(.white)
            Text("camera.primerTitle").font(.title3.weight(.bold)).foregroundStyle(.white)
            Text("camera.primerBody").font(.subheadline).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
            Button {
                primerShown = true
                Task { await startCamera() }
            } label: { Text("camera.primerContinue").frame(maxWidth: 220) }
                .buttonStyle(.pirikuraGlassProminent)
            PhotosPicker(selection: $picked, maxSelectionCount: 4, matching: .images) {
                Text("camera.importInstead").foregroundStyle(.white)
            }
        }
        .padding(24)
    }

    private var denied: some View {
        VStack(spacing: 12) {
            Image(systemName: "video.slash").font(.system(size: 40)).foregroundStyle(.white)
            Text("camera.denied").foregroundStyle(.white).multilineTextAlignment(.center)
            Button("camera.openSettings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.pirikuraGlassProminent)
            PhotosPicker(selection: $picked, maxSelectionCount: 4, matching: .images) {
                Text("camera.importUpTo4").foregroundStyle(.white)
            }
        }
        .padding(24)
    }

    private var shutterPhase: ShutterButton.Phase {
        if let countdown = model.countdown { return .counting(countdown) }
        if model.capturing { return .busy }
        return camera.isReady ? .ready : .disabled
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                PhotosPicker(selection: $picked, maxSelectionCount: 4, matching: .images) {
                    Label("camera.import", systemImage: "photo.on.rectangle").labelStyle(.iconOnly).font(.title2)
                        .frame(width: 52, height: 52).modifier(GlassChip())
                }
                .disabled(model.capturing)
                Spacer()
                if model.capturing {
                    ShutterButton(phase: shutterPhase) { model.stopCapture() }
                        .accessibilityHint(Text("camera.stop"))
                } else {
                    ShutterButton(phase: shutterPhase) {
                        model.capture(using: camera, sequence: false, mirror: mirror && camera.position == .front,
                                      haptic: haptic, delay: false)
                    }
                }
                Spacer()
                Button { Task { await camera.toggle(); camera.matchInterface() } } label: {
                    Label("camera.flip", systemImage: "arrow.trianglehead.2.clockwise.rotate.90.camera").labelStyle(.iconOnly).font(.title2)
                        .frame(width: 52, height: 52).modifier(GlassChip())
                }
                .buttonStyle(.plain)
                .disabled(camera.isDenied || model.capturing)
            }
            .environment(\.layoutDirection, leading ? .rightToLeft : .leftToRight)

            if model.capturing {
                Button("camera.stop", action: model.stopCapture).buttonStyle(.pirikuraGlass).frame(maxWidth: .infinity)
            } else {
                Button {
                    model.capture(using: camera, sequence: true, mirror: mirror && camera.position == .front, haptic: haptic)
                } label: {
                    Label("camera.burstTimed \(model.countdownSeconds)", systemImage: "timer").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pirikuraGlassProminent)
                .controlSize(.large)
                .disabled(!camera.isReady)
            }

            Picker("camera.frame", selection: $model.selectedSlot) {
                ForEach(0..<4) { index in
                    let done = model.project?.slots[index].shot != nil
                    Text(done ? "camera.captured \(index + 1)" : "camera.slot \(index + 1)").tag(index)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.capturing)

            HStack {
                Button { showReview = true } label: { Label("camera.review", systemImage: "square.grid.2x2") }
                    .disabled(model.capturedCount == 0 || model.capturing)
                Spacer()
                Slider(value: Binding(get: { look.intensity }, set: { amount in model.edit { $0.look.intensity = amount } }),
                       in: 0...1) { Text("look.intensity") }
                    .frame(maxWidth: 160)
                    .disabled(look.style == .original && look.filter == nil)
            }
            if let message = model.message { Text(message).foregroundStyle(.secondary) }
            if model.together, let id = model.project?.id { RoomPanel(projectID: id) }
        }
    }
}

/// "Before shooting": layout, pack and look in one sheet.
private struct ShootSetupSheet: View {
    @Bindable var model: BoothModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("album.layout") {
                    Picker("album.layout", selection: Binding(
                        get: { model.project?.design.layout ?? .strip },
                        set: { layout in model.edit { $0.layout = layout } }
                    )) {
                        ForEach(Layout.allCases) { Text(LocalizedStringKey("layout." + $0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("studio.packs") {
                    ForEach(Theme.allCases) { theme in
                        Button {
                            model.edit {
                                $0.theme = ThemeReference(theme: theme)
                                if let coordinated = theme.coordinatedLook { $0.look = coordinated }
                            }
                        } label: {
                            HStack {
                                Circle().fill(Color(uiColor: StripRenderer.colors(theme).paper)).frame(width: 26, height: 26)
                                    .overlay(Circle().strokeBorder(.quaternary))
                                Text(LocalizedStringKey("theme." + theme.rawValue)).foregroundStyle(.primary)
                                Spacer()
                                if model.project?.design.theme.theme == theme { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                }
                Section("look.label") {
                    Picker("look.label", selection: Binding(
                        get: { model.project?.design.look.style ?? .original },
                        set: { style in model.edit { $0.look.style = style; $0.look.filter = nil } }
                    )) {
                        ForEach(Look.allCases) { Text(LocalizedStringKey("look." + $0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("camera.setupTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("camera.startShooting") { dismiss() }.buttonStyle(.pirikuraGlassProminent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct CaptureSettingsSheet: View {
    @Bindable var model: BoothModel
    @Binding var mirror: Bool
    @Binding var haptic: Bool
    @Binding var leading: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("camera.timer", selection: $model.countdownSeconds) {
                        ForEach([3, 5, 10], id: \.self) { Text("camera.seconds \($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: { Text("camera.timer") } footer: { Text("camera.timerFooter") }
                Section {
                    Toggle("camera.quiet", isOn: $model.quiet)
                    Toggle("camera.haptics", isOn: $haptic)
                    Toggle("camera.prompts", isOn: $model.prompts)
                    Toggle("camera.mirror", isOn: $mirror)
                    Toggle("camera.leading", isOn: $leading)
                }
            }
            .navigationTitle("camera.settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("common.done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// "Your four": every frame with its own retake, and hold to see the original.
private struct ReviewFourSheet: View {
    let model: BoothModel
    let retake: (Int) -> Void
    let edit: () -> Void
    @State private var original: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    if let project = model.project {
                        ForEach(Array(project.slots.enumerated()), id: \.element.id) { index, slot in
                            VStack(spacing: 8) {
                                frame(slot, in: project, index: index)
                                    .aspectRatio(4.0 / 5.0, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .onLongPressGesture(minimumDuration: 0.15, pressing: { original = $0 ? index : nil }, perform: {})
                                    .accessibilityLabel(Text("camera.slot \(index + 1)"))
                                    .accessibilityHint(Text("camera.holdOriginal"))
                                if slot.shot != nil, let warning = model.frameWarnings[index] {
                                    Label(LocalizedStringKey("review.warning." + warning.rawValue), systemImage: "eye.trianglebadge.exclamationmark")
                                        .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                        .padding(.horizontal, 10).padding(.vertical, 5).modifier(GlassChip())
                                        .accessibilityIdentifier("review.warning.\(index)")
                                }
                                Button(slot.shot == nil ? "camera.shootThis" : "camera.retake") { retake(index) }
                                    .buttonStyle(.pirikuraGlass)
                            }
                        }
                    }
                }
                .padding()
                Text("camera.holdOriginal").font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("camera.reviewTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("camera.edit", action: edit).buttonStyle(.pirikuraGlassProminent)
                }
            }
        }
    }

    @ViewBuilder
    private func frame(_ slot: ShotSlot, in project: Project, index: Int) -> some View {
        if let shot = slot.shot {
            let image = original == index
                ? model.media[shot.image].flatMap(UIImage.init(data:))
                : StripRenderer.frame(slot, in: project, media: model.media)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .overlay(alignment: .topLeading) {
                        if original == index {
                            Text("editor.original").font(.caption2.weight(.bold)).padding(6)
                                .modifier(GlassChip()).padding(6)
                        }
                    }
            } else {
                Color(uiColor: .secondarySystemBackground)
            }
        } else {
            ZStack {
                Color(uiColor: .secondarySystemBackground)
                Text("camera.slot \(index + 1)").foregroundStyle(.secondary)
            }
        }
    }
}

#if DEBUG
/// Four real portraits (Pexels, see ios/TEST-FIXTURES.md; debug builds only) so tests show filters and
/// stickers on real people. Falls back to synthetic colored cards if the files aren't in the bundle.
enum FixtureShots {
    static func make() -> [Data] {
        let portraits = (1...4).compactMap { index in
            Bundle.main.url(forResource: "Fixture-Portrait-\(index)", withExtension: "jpg").flatMap { try? Data(contentsOf: $0) }
        }
        return portraits.count == 4 ? portraits : synthetic()
    }

    private static func synthetic() -> [Data] {
        let palettes: [[UIColor]] = [
            [.systemPink, .systemOrange], [.systemTeal, .systemIndigo], [.systemGreen, .systemYellow], [.systemPurple, .systemRed],
        ]
        let size = CGSize(width: 1200, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return palettes.enumerated().compactMap { index, colors in
            UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { canvas in
                let context = canvas.cgContext
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: [0, 1])!
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
                for ring in 0..<6 {
                    UIColor(white: 1, alpha: 0.55).setFill()
                    let radius = CGFloat(40 + ring * 18)
                    let center = CGPoint(x: CGFloat(150 + ring * 170), y: CGFloat(200 + (ring % 2) * 400 + index * 30))
                    context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                }
                let label = NSAttributedString(string: "Pirikura \(index + 1)", attributes: [
                    .font: UIFont.systemFont(ofSize: 110, weight: .heavy), .foregroundColor: UIColor.white,
                ])
                label.draw(at: CGPoint(x: 80, y: size.height - 200))
            }
        }
    }
}
#endif

/// The volume buttons and the iPhone Camera Control take the shot while the camera is on screen (iOS 18).
private struct HardwareShutter: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onCameraCaptureEvent { event in
                if event.phase == .ended { action() }
            }
        } else {
            content
        }
    }
}

/// Filters offered on the Camera Control button's overlay: the most photo-booth-friendly ones.
enum CameraFilterChoices {
    static let ids = ["photos.vivid", "photos.dramatic", "photos.mono", "photos.noir", "portrait.blur", "portrait.colorPop",
                      "classic.instant", "classic.chrome", "comic.comic", "light.glow", "blur.dream", "texture.pixellate"]
}
