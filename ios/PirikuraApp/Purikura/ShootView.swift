import PirikuraCore
import SwiftUI

/// The guided shoot (boards §7.3): Piri acts out the pose, a dashed outline shows where to stand, a spoken and visual
/// 3-2-1, a white flash (a soft fade under Reduce Motion), then a two-second look with the shots so far along the
/// bottom, any of which can be redone. Camera and effect controls stay behind one ⚙︎ button.
struct ShootView: View {
    let controller: SessionController
    @Environment(\.themePack) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showCameraOptions = false
    @State private var showCameraBar = false

    var body: some View {
        ZStack {
            preview
            switch controller.phase {
            case .shooting(let shot): shooting(shot)
            case .reviewing(let shot): reviewing(shot)
            default: EmptyView()
            }
            if controller.flashing {
                // The flash never blocks the buttons underneath it.
                Color.white.ignoresSafeArea()
                    .opacity(reduceMotion ? 0.35 : 0.95)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                Text("pk.sayCheese").popLettering(52).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.4 : 0.12), value: controller.flashing)
        .modifier(PhysicalShutter { controller.hardwareShutter() })
        .modifier(ScreenFlash(camera: controller.camera))
        .sheet(isPresented: $showCameraOptions) { Group {
            EffectsSheet(camera: controller.camera, beauty: Bindable(controller).beauty, faceSet: Bindable(controller).faceSet,
                         colours: Bindable(controller).faceColours,
                         look: Bindable(controller).liveLook)
                .presentationDetents([.medium, .large])
        }.pkSheet(theme) }
        // Preview and photos follow the window when it turns sideways (spatial photos need the phone sideways).
        .background(GeometryReader { proxy in
            Color.clear.onChange(of: proxy.size.width > proxy.size.height) { controller.camera.matchInterface() }
        })
        // The camera runs only while shooting (owner decision: not on the menu).
        .task { await controller.camera.start() }
        .onAppear {
            controller.camera.matchInterface()
            controller.camera.beauty = controller.beauty
            controller.camera.faceSet = controller.faceSet
            controller.camera.faceColours = controller.faceColours
            if case .lobby = controller.phase { controller.start() }
        }
    }

    @ViewBuilder private var preview: some View {
        if controller.camera.previewRenderer.isAvailable {
            CameraPreview(renderer: controller.camera.previewRenderer).ignoresSafeArea()
        } else {
            theme.background.ignoresSafeArea()
        }
    }

    private func shooting(_ shot: Int) -> some View {
        let pose = controller.pose(for: shot)
        return ZStack {
            // Board shootPrompt: the dashed outline is 56 % of the width, its feet 10 % above the bottom edge.
            GeometryReader { box in
                let width = box.size.width * 0.56
                let height = min(width * 1.4, box.size.height * 0.7)
                PoseOutline(close: pose.close)
                    .frame(width: width, height: height)
                    .position(x: box.size.width / 2, y: box.size.height * 0.9 - height / 2)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            shootingPanels(shot, pose)
        }
    }

    private func shootingPanels(_ shot: Int, _ pose: SessionController.Pose) -> some View {
        VStack(spacing: PKSpace.s) {
            // Board shootPrompt: the pose card across the top (Pino, "Pose 2 of 6", the pose, "Copy Pino!").
            HStack(spacing: PKSpace.s) {
                Pino(pose: pose.piri, size: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text("pk.poseOf \(shot + 1) \(controller.settings.shotCount)").pkFont(.caption).pkSecondaryInk()
                    Text(pose.title).pkFont(.headline)
                    Text("pk.copyPiri").pkFont(.caption).pkSecondaryInk()
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
            .pkGlass(PKRadius.l)
            if showCameraBar {
                // Board cameraBar: the chip bar and its panels sit at the top, under the pose.
                CameraBar(controller: controller)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if controller.camera.dualOn {
                Label("pk.camera.dualOn", systemImage: "rectangle.inset.bottomright.filled")
                    .pkFont(.label)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, 7)
                    .pkGlass(PKRadius.pill)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Board: "⬚ Fit the outline" pill on the left under the card.
            HStack(spacing: PKSpace.xs) {
                (Text("pk.fitOutline") + Text(verbatim: " · ") + Text(pose.framing))
                    .pkFont(.label)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, 7)
                    .pkGlass(PKRadius.pill)
                Spacer(minLength: 6)
                SoloSettingsChip(controller: controller)
                AutoEnhancePill(controller: controller)
            }
            Spacer()
            if controller.waitingForCue {
                Text(LocalizedStringKey(controller.settings.shutter == .pose ? "pk.cue.peace" : "pk.cue.smile"))
                    .popLettering(34).multilineTextAlignment(.center)
            }
            if controller.camera.recordingMotion {
                Label("pk.camera.slowMoRecording", systemImage: "slowmo")
                    .pkFont(.bodyStrong)
                    .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.xs)
                    .pkGlass(PKRadius.pill)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let count = controller.countdown {
                Text(verbatim: "\(count)").popLettering(160)
                    .accessibilityLabel(Text("pk.countdown \(count)"))
                    .contentTransition(.numericText(countsDown: true))
            }
            Spacer()
            // Board shootPrompt: ⚙︎ at the bottom right; Filters one tap away beside it (owner).
            HStack(spacing: PKSpace.xs) {
                Spacer(minLength: 0)
                Button { showCameraOptions = true } label: { Label("filters.title", systemImage: "camera.filters") }
                    .buttonStyle(.pkSecondary)
                    .accessibilityIdentifier("shoot.filters")
                // Camera features stay behind ⚙︎ (boards "Less on screen").
                Button { withAnimation(.snappy) { showCameraBar.toggle() } } label: {
                    Label("pk.toolShort.camera", glyph: "⚙︎")
                }
                .buttonStyle(PKButtonStyle(showCameraBar ? .primary : .secondary))
                .accessibilityLabel(Text("pk.cameraOptions"))
                .accessibilityIdentifier("shoot.cameraBar")
            }
            .controlSize(.small)
            // Board cameraBar: lenses just above the bottom row.
            LensRow(camera: controller.camera)
            // Board cameraBar: ⇆ flip · shutter · ✨ effects, spread evenly across the bottom.
            HStack(spacing: 0) {
                Button { Task { await controller.camera.toggle() } } label: {
                    Label("pk.camera.flip", glyph: "⇆")
                }
                .buttonStyle(.pkSecondary)
                .controlSize(.small)
                .accessibilityLabel(Text("pk.camera.flip"))
                .accessibilityIdentifier("shoot.flip")
                .disabled(controller.camera.dualOn)
                .frame(maxWidth: .infinity)
                Group {
                    if controller.settings.shutter == .tap, controller.countdown == nil {
                        Button(action: controller.shutterTapped) {
                            Circle().fill(.white).frame(width: 80, height: 80)
                                .overlay(Circle().strokeBorder(theme.pop, lineWidth: 5).padding(PKSpace.xxs))
                        }
                        .accessibilityLabel(Text("pk.takePhoto"))
                        .accessibilityIdentifier("shoot.shutter")
                    } else {
                        Color.clear.frame(width: 80, height: 1)
                    }
                }
                .frame(maxWidth: .infinity)
                Button { showCameraOptions = true } label: { Label("pk.toolShort.effects", glyph: "✨") }
                    .buttonStyle(.pkSecondary)
                    .controlSize(.small)
                    .accessibilityLabel(Text("pk.camera.effects"))
                    .accessibilityIdentifier("shoot.effects")
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, PKSpace.m)
        .padding(.vertical, PKSpace.s)
    }

    private func reviewing(_ shot: Int) -> some View {
        VStack(spacing: PKSpace.s) {
            // Board review: "✓ 2 / 6" pill at the top left.
            Label {
                Text(verbatim: "\(controller.photos.count) / \(controller.settings.shotCount)")
            } icon: { PKGlyph("✓") }
                .labelStyle(PKLabelStyle())
                .pkFont(.label)
                .padding(.horizontal, PKSpace.s).padding(.vertical, 7).pkGlass(PKRadius.pill)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Board: "Cute!" sits about a quarter of the way down, above the middle.
            Spacer()
            Text("pk.nice").popLettering(48)
            Spacer()
            Spacer()
            if controller.extraPeople.contains(shot) {
                VStack(spacing: PKSpace.xs) {
                    Text("pk.extraPerson").pkFont(.bodyStrong)
                    HStack {
                        Button("pk.hideThem") { controller.hideOthers(in: shot) }.buttonStyle(.pkSecondary)
                        Button("pk.withMe") { controller.keepOthers(in: shot) }.buttonStyle(.pkPrimary)
                    }
                    Text("pk.extraPersonPrivate").pkFont(.caption)
                }
                .padding(PKSpace.s).pkGlass(PKRadius.m)
            }
            if let frames = controller.bursts[shot] { BurstPicker(controller: controller, shot: shot, frames: frames) }
            // Board: the hint on the left in white over the photo, the strip, then Redo : Next at 1 : 1.4.
            Text("pk.tapToRedo").pkFont(.caption).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            ShotStrip(controller: controller, current: shot)
            PKSplitRow(weights: [1, 1.4]) {
                Button { controller.redo(shot) } label: { Label("pk.redo", glyph: "↺").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                Button(action: controller.continueShoot) { (Text("pk.next") + Text(verbatim: " ›")).frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityLabel(Text("pk.next"))
                    .accessibilityIdentifier("shoot.next")
            }
        }
        .padding(.horizontal, PKSpace.m)
        .padding(.vertical, PKSpace.s)
        .background {
            if let data = controller.photos[shot], let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill().ignoresSafeArea()
            }
        }
    }
}

/// Burst: the frames of this shot side by side; tap the best one to use it.
struct BurstPicker: View {
    let controller: SessionController
    let shot: Int
    /// The frames' JPEG files.
    let frames: [URL]
    @Environment(\.themePack) private var theme
    @State private var thumbnails: [UIImage] = []

    var body: some View {
        VStack(spacing: PKSpace.xs) {
            Text("pk.burst.pick").pkFont(.label)
            HStack(spacing: PKSpace.xs) {
                ForEach(thumbnails.indices, id: \.self) { index in
                    let picked = (controller.burstPicks[shot] ?? 0) == index
                    Button { controller.pickBurst(index, for: shot) } label: {
                        Image(uiImage: thumbnails[index]).resizable().scaledToFill()
                            .frame(maxWidth: .infinity).frame(height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                            .overlay(RoundedRectangle(cornerRadius: PKRadius.xs).strokeBorder(picked ? theme.pop : .white.opacity(0.7),
                                                                                   lineWidth: picked ? 3 : 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("pk.burst.frame \(index + 1) \(frames.count)"))
                    .accessibilityAddTraits(picked ? .isSelected : [])
                }
            }
        }
        .padding(PKSpace.xs)
        .pkGlass(PKRadius.m)
        .task(id: frames.count) {
            let frames = frames
            thumbnails = await Task.detached(priority: .userInitiated) {
                frames.compactMap { file in
                    guard let image = UIImage(contentsOfFile: file.path), image.size.width > 0 else { return nil }
                    let scale = 240 / image.size.width
                    return image.preparingThumbnail(of: CGSize(width: 240, height: image.size.height * scale))
                }
            }.value
        }
    }
}

/// The shots so far, with empty slots for the ones still to come. Tap a taken shot to redo it.
struct ShotStrip: View {
    let controller: SessionController
    let current: Int
    @Environment(\.themePack) private var theme

    var body: some View {
        // Board review `.thumbs`: 5 px gaps in a glass tray of radius 14.
        HStack(spacing: 7) {
            ForEach(0..<controller.settings.shotCount, id: \.self) { index in
                let image = controller.photos[index].flatMap(UIImage.init(data:))
                Button { if image != nil { controller.redo(index) } } label: {
                    ZStack(alignment: .bottomLeading) {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // Board review: a small ↺ on each taken shot says it can be redone.
                            PKGlyph("↺").pkFont(.micro).foregroundStyle(theme.ink)
                                .padding(.horizontal, PKSpace.xxs)
                                .background(.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .padding(3)
                        } else {
                            Text(verbatim: "\(index + 1)").pkFont(.label)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(theme.chipSoft)
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                    .overlay(RoundedRectangle(cornerRadius: PKRadius.xs).strokeBorder(index == current ? theme.pop : .white.opacity(0.8), lineWidth: 2))
                }
                .buttonStyle(.plain)
                .disabled(image == nil)
                .accessibilityLabel(Text("pk.shotRedo \(index + 1)"))
            }
        }
        .padding(PKSpace.xs)
        .pkGlass(PKRadius.s)
    }
}
