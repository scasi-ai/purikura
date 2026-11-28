import AVFoundation
import PirikuraCore
import SwiftUI

/// The camera chip bar (boards §7.3 "Camera features"): flash, timer and the native capture features this phone has,
/// each chip hidden where the hardware or OS can't do it. Lenses sit above the shutter in `LensRow`.
struct CameraBar: View {
    let controller: SessionController
    @Environment(\.themePack) private var theme
    @State private var showStyles = false

    private var camera: CameraController { controller.camera }

    var body: some View {
        VStack(spacing: PKSpace.xs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: PKSpace.xxs) {
                    if camera.position == .front || camera.hasFlash {
                        chip(.glyph("⚡︎"), "pk.camera.chip.flash", on: camera.flashOn,
                             id: "camera.chip.flash") { camera.flashOn.toggle() }
                    }
                    if !controller.isGroup {
                        chip(.symbol("timer"), nil, verbatim: "\(controller.timerSeconds)s", on: controller.timerSeconds != controller.settings.countdown,
                             id: "camera.chip.timer") { controller.cycleTimer() }
                        .accessibilityLabel(Text("pk.camera.timer \(controller.timerSeconds)"))
                    }
                    if camera.dualAvailable {
                        chip(.symbol("rectangle.inset.bottomright.filled"), "pk.camera.chip.dual", on: camera.dualOn, id: "camera.chip.dual") {
                            Task { await camera.setDual(!camera.dualOn) }
                        }
                    }
                    if camera.spatialAvailable, !camera.dualOn {
                        chip(.glyph("⬚"), "pk.camera.chip.spatial", on: camera.spatialOn, id: "camera.chip.spatial") {
                            camera.spatialOn.toggle()
                        }
                    }
                    if camera.livePhotoAvailable, !camera.dualOn, !camera.spatialOn {
                        chip(.glyph("◎"), "pk.camera.chip.live", on: camera.livePhotoOn,
                             id: "camera.chip.live") { camera.livePhotoOn.toggle() }
                    }
                    if !camera.dualOn, !camera.spatialOn {
                        chip(.symbol("square.stack.3d.down.right"), "pk.camera.chip.burst", on: camera.burstOn, id: "camera.chip.burst") {
                            camera.burstOn.toggle()
                        }
                    }
                    if camera.slowMotionAvailable, !camera.dualOn, !camera.spatialOn {
                        chip(.symbol("slowmo"), "pk.camera.chip.motion", on: camera.motionOn, id: "camera.chip.motion") { camera.motionOn.toggle() }
                    }
                    if camera.depthAvailable, !camera.dualOn, !camera.spatialOn {
                        // Board: "ƒ2.8" over the word Portrait.
                        chip(.glyph(Self.fNumber(camera.portrait.aperture)), "pk.camera.chip.portrait", on: camera.portrait.on,
                             id: "camera.chip.portrait") { camera.portrait.on.toggle() }
                        .accessibilityLabel(Text("pk.camera.chip.portrait"))
                    }
                    if camera.smartHDRAvailable, !camera.dualOn {
                        chip(.symbol(camera.smartHDROn ? "sun.max.fill" : "sun.max"), "pk.camera.chip.hdr", on: camera.smartHDROn,
                             id: "camera.chip.hdr") { camera.smartHDROn.toggle() }
                        .accessibilityLabel(Text("pk.camera.smartHDR"))
                    }
                    chip(.glyph("◐"), "pk.camera.chip.styles", on: showStyles || camera.photoStyle != .standard,
                         id: "camera.chip.styles") { withAnimation(.snappy) { showStyles.toggle() } }
                }
                .padding(.horizontal, PKSpace.xs).padding(.vertical, PKSpace.xs)
                .frame(maxWidth: .infinity)
            }
            .pkGlass(PKRadius.pill)
            if camera.depthAvailable, camera.portrait.on, !camera.dualOn, !camera.spatialOn { portraitPanel }
            if showStyles { stylesPanel }
            if camera.spatialOn, camera.spatialAvailable, camera.spatialNeedsLandscape {
                Label("pk.camera.spatialTurn", systemImage: "rotate.right")
                    .pkFont(.label)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, 7)
                    .pkGlass(PKRadius.pill)
            }
        }
    }

    /// Photographic Styles: Standard, Rich Contrast, Vibrant, Warm, Cool.
    private var stylesPanel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PKSpace.xs) {
                ForEach(PhotoStyle.allCases) { style in
                    pill(LocalizedStringKey("pk.camera.style." + String(describing: style.rawValue)), on: camera.photoStyle == style) {
                        camera.photoStyle = style
                    }
                }
            }
        }
        .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
        .pkGlass(PKRadius.l)
    }

    private func pill(_ label: LocalizedStringKey, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .pkChip(selected: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    static func fNumber(_ aperture: Double) -> String { "ƒ" + aperture.formatted(.number.precision(.fractionLength(1))) }

    /// Depth ƒ-number and the Portrait Lighting looks (boards: "Depth ƒ2.8 · Studio Light").
    private var portraitPanel: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            HStack {
                Text("pk.camera.depth \(Self.fNumber(camera.portrait.aperture))")
                Spacer()
                Text(LocalizedStringKey("pk.camera.lighting." + String(describing: camera.portrait.lighting.rawValue)))
            }
            .pkFont(.label)
            Slider(value: Binding(get: { camera.portrait.aperture }, set: { camera.portrait.aperture = ($0 * 10).rounded() / 10 }),
                   in: PortraitSettings.apertures)
                .tint(theme.pop)
                .accessibilityLabel(Text("pk.camera.aperture"))
                .accessibilityValue(Text(verbatim: Self.fNumber(camera.portrait.aperture)))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: PKSpace.xs) {
                    ForEach(PortraitLighting.allCases) { look in
                        let on = camera.portrait.lighting == look
                        Button { camera.portrait.lighting = look } label: {
                            Text(LocalizedStringKey("pk.camera.lighting." + String(describing: look.rawValue)))
                                .pkChip(selected: on)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
        .pkGlass(PKRadius.l)
    }

    /// A chip's icon: the board's glyph where the board draws one (flash, Live, Portrait, Styles, Spatial), an SF
    /// Symbol for the features the board doesn't show.
    private enum ChipIcon {
        case glyph(String)
        case symbol(String)
    }

    /// One chip (board cameraBar): the icon over a short word, tinted with the theme's pop colour while on.
    private func chip(_ icon: ChipIcon, _ label: LocalizedStringKey?, verbatim: String? = nil, on: Bool, id: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Group {
                    switch icon {
                    case .glyph(let glyph): PKGlyph(glyph).pkFont(.bodyStrong)
                    case .symbol(let name): Image(systemName: name).font(.system(size: 15, weight: .bold)).accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 20)
                Group {
                    if let label { Text(label) } else { Text(verbatim: verbatim ?? "") }
                }
                .pkFont(.micro)
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? theme.pop : theme.ink)
            .frame(minWidth: 54, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// The lens circles above the shutter: 0.5×, 1×, 2×, 5× and so on, as this side's lenses allow.
struct LensRow: View {
    let camera: CameraController
    @Environment(\.themePack) private var theme

    var body: some View {
        if camera.zoomPresets.count > 1, !camera.dualOn {
            HStack(spacing: PKSpace.xs) {
                ForEach(camera.zoomPresets, id: \.self) { preset in
                    let selected = abs(camera.zoom - preset) < 0.05
                    Button { camera.setZoom(preset) } label: {
                        Text(verbatim: Self.label(preset, selected: selected))
                            .pkFont(.micro)
                            .foregroundStyle(selected ? theme.ink : .white)
                            .frame(width: selected ? 38 : 32, height: selected ? 38 : 32)
                            .background(Circle().fill(selected ? theme.chip : theme.scrim))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("pk.camera.lensZoom \(Double(preset).formatted(.number.precision(.fractionLength(0...1))))"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .animation(.snappy, value: camera.zoom)
        }
    }

    static func label(_ value: CGFloat, selected: Bool) -> String {
        let number = Double(value).formatted(.number.precision(.fractionLength(0...1)))
        return selected ? number + "×" : number
    }
}

/// "Auto-enhance on" (boards "AI face effects and auto-enhance"): evens light and skin tone; tap to switch it off.
struct AutoEnhancePill: View {
    let controller: SessionController
    @Environment(\.themePack) private var theme

    var body: some View {
        let on = controller.beauty.autoEnhance
        Button {
            controller.beauty.autoEnhance.toggle()
            controller.beauty.save()
            controller.camera.beauty = controller.beauty
        } label: {
            Label(on ? "pk.camera.autoEnhanceOn" : "pk.camera.autoEnhanceOff", glyph: "✨")
                .pkFont(.label)
                .foregroundStyle(on ? theme.pop : theme.ink)
                .padding(.horizontal, PKSpace.s).padding(.vertical, 7)
                .pkGlass(PKRadius.pill)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("camera.autoEnhance")
    }
}
