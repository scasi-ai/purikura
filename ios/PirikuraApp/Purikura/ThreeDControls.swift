import PirikuraCore
import SwiftUI

/// Boards 7.4e "Turn, size and snap", over the rakugaki canvas: three rotation rings around the selected 3D sticker
/// (drag a ring to turn it on that axis; pinch still resizes), "Snap to a face", "Match the photo's light", and the
/// "3D · snapped to <name>" note on snapped stickers (boards 7.4c). Lives in the editor only; exports never show it.
struct ThreeDControls: View {
    let controller: SessionController
    let shot: Int
    /// The selected item as drawn right now (live drags included), or nil.
    let selected: RakugakiDocument.Item?
    let size: CGSize
    /// The orientation while a ring is being dragged; RakugakiView draws it until the drag ends.
    @Binding var turning: RakugakiDocument.Orientation3D?
    @Environment(\.themePack) private var theme

    var body: some View {
        // Board threeD2: the three rings sit on the sticker; its options live in the bottom panel (ThreeDPanel).
        ZStack {
            ForEach(controller.items(on: shot).filter { $0.faceAnchor != nil && $0.is3D }) { item in
                snappedNote(item)
            }
            if let item = selected, item.is3D { rings(item) }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: Rings

    private static let pitchColour = Color(hex: 0xFFD23F)
    private static let yawColour = Color(hex: 0x2EF2FF)
    private static let rollColour = Color(hex: 0xFF4F9A)

    private func rings(_ item: RakugakiDocument.Item) -> some View {
        let side = max(120, size.width * 0.3 * item.scale * 1.28)
        // Drags start from the saved angle, not the live one being drawn, so they don't compound.
        let start = controller.items(on: shot).first { $0.id == item.id }?.orientation ?? .standard
        return ZStack {
            // Turn left and right (around the up axis): the flat ring.
            ring(Ellipse(), inset: CGSize(width: 0, height: side * 0.33), colour: Self.yawColour, label: "pk.threeD.ring.yaw")
                .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                    turning = .init(pitch: start.pitch, yaw: start.yaw + g.translation.width * 0.6, roll: start.roll)
                }.onEnded { _ in commit(item) })
                .accessibilityAdjustableAction { direction in step(item, yaw: direction == .increment ? 15 : -15) }
            // Tilt forward and back (around the side axis): the tall ring.
            ring(Ellipse(), inset: CGSize(width: side * 0.33, height: 0), colour: Self.pitchColour, label: "pk.threeD.ring.pitch")
                .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                    turning = .init(pitch: start.pitch - g.translation.height * 0.6, yaw: start.yaw, roll: start.roll)
                }.onEnded { _ in commit(item) })
                .accessibilityAdjustableAction { direction in step(item, pitch: direction == .increment ? 15 : -15) }
            // Spin in the picture: the round ring, following the finger around.
            ring(Circle(), inset: .zero, colour: Self.rollColour, label: "pk.threeD.ring.roll")
                .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                    let c = CGPoint(x: side / 2, y: side / 2)
                    let from = atan2(g.startLocation.y - c.y, g.startLocation.x - c.x)
                    let to = atan2(g.location.y - c.y, g.location.x - c.x)
                    turning = .init(pitch: start.pitch, yaw: start.yaw, roll: start.roll + Double(to - from) * 180 / .pi)
                }.onEnded { _ in commit(item) })
                .accessibilityAdjustableAction { direction in step(item, roll: direction == .increment ? 15 : -15) }
        }
        .frame(width: side, height: side)
        .position(x: item.center.x * size.width, y: item.center.y * size.height)
    }

    private func ring<S: Shape>(_ shape: S, inset: CGSize, colour: Color, label: LocalizedStringKey) -> some View {
        shape.stroke(colour, lineWidth: 2.5)
            .shadow(color: .black.opacity(0.35), radius: 1.5)
            .padding(.horizontal, inset.width).padding(.vertical, inset.height)
            .contentShape(RingHit(shape: shape, inset: inset))
            .accessibilityElement()
            .accessibilityLabel(Text(label))
    }

    private func commit(_ item: RakugakiDocument.Item) {
        guard let turned = turning else { return }
        controller.edit { _ = $0.orient(item.id, on: shot, to: turned, by: $1) }
        turning = nil
    }

    private func step(_ item: RakugakiDocument.Item, pitch: Double = 0, yaw: Double = 0, roll: Double = 0) {
        let o = item.orientation ?? .standard
        controller.edit { _ = $0.orient(item.id, on: shot, to: .init(pitch: o.pitch + pitch, yaw: o.yaw + yaw, roll: o.roll + roll), by: $1) }
    }

    /// Faces are numbered left to right; in a group shot that's the order people stand in, so it names them.
    static func name(forFace face: Int, people: [Participant]) -> String {
        people.indices.contains(face) ? people[face].displayName : String(localized: "pk.threeD.face \(face + 1)")
    }

    private func snappedNote(_ item: RakugakiDocument.Item) -> some View {
        let name = Self.name(forFace: item.faceAnchor ?? 0, people: controller.session.participants)
        return Text("pk.threeD.snapped \(name)")
            .font(.system(size: max(9, size.width * 0.024), weight: .heavy, design: .rounded))
            .padding(.horizontal, PKSpace.xs).padding(.vertical, 2)
            .background(theme.chip, in: Capsule())
            .foregroundStyle(theme.ink)
            .fixedSize()
            .position(x: item.center.x * size.width, y: min(size.height - 10, item.center.y * size.height + size.width * 0.17 * item.scale))
            .allowsHitTesting(false)
    }
}

/// Board threeD2's bottom panel while a 3D sticker is selected: step 1 (turn and resize), Snap to a face and Match the
/// photo's light, step 2 (what snapping does). RakugakiView shows it in place of the pens panel.
struct ThreeDPanel: View {
    let controller: SessionController
    let shot: Int
    let item: RakugakiDocument.Item
    @State private var finding = false
    @State private var note: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            PKStep(1, "pk.layout.threeDTurn")
            HStack(spacing: PKSpace.xs) {
                pill(item.faceAnchor != nil, "☺︎", "pk.threeD.snap") { snap(item) }
                    .accessibilityIdentifier("threeD.snap")
                pill(item.matchesLight == true, "☀︎", "pk.threeD.light") {
                    controller.edit { $0.setMatchesLight(item.matchesLight != true, for: item.id, on: shot, by: $1) }
                }
                .accessibilityIdentifier("threeD.light")
                if finding { ProgressView() }
            }
            if let note { Text(note).pkFont(.label).pkSecondaryInk() }
            PKStep(2, "pk.layout.threeDSnapNote")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pkPanel(padding: PKSpace.s)
        .onChange(of: item.id) { _, _ in note = nil }
    }

    // MARK: Snap and light

    private func pill(_ on: Bool, _ glyph: String, _ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title) } icon: { PKGlyph(glyph) }.lineLimit(1).minimumScaleFactor(0.7).pkChip(selected: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Finds the faces on the shot (Vision, on the phone) and snaps to the one nearest the sticker.
    private func snap(_ item: RakugakiDocument.Item) {
        guard let data = controller.originalPhoto(shot) else { return }
        finding = true; note = nil
        Task {
            let faces = await Task.detached(priority: .userInitiated) { FaceSnap.faces(data) }.value
            finding = false
            guard !faces.isEmpty else { note = "pk.threeD.noFace"; return }
            let nearest = faces.indices.min { a, b in
                distance(faces[a], item) < distance(faces[b], item)
            } ?? 0
            let spot = FaceSnap.placement(for: faces[nearest], current: item.orientation)
            controller.edit { doc, me in
                _ = doc.snap(item.id, on: shot, toFace: nearest, center: spot.center, scale: spot.scale, rotation: spot.rotation,
                             orientation: spot.orientation, by: me)
            }
        }
    }

    private func distance(_ face: FaceSpot, _ item: RakugakiDocument.Item) -> Double {
        let dx = Double(face.rect.midX) - item.center.x, dy = Double(face.rect.midY) - item.center.y
        return dx * dx + dy * dy
    }

}

extension RakugakiDocument.Item {
    var is3D: Bool { if case .model3D = content { true } else { false } }
}

/// The touch area of a ring: a wide band along its line, so the middle of the sticker still moves it.
private struct RingHit<S: Shape>: Shape {
    let shape: S
    let inset: CGSize

    func path(in rect: CGRect) -> Path {
        shape.path(in: rect.insetBy(dx: inset.width, dy: inset.height)).strokedPath(StrokeStyle(lineWidth: 26))
    }
}
