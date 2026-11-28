import PirikuraCore
import SwiftUI
import UIKit

/// The branded 78 pt shutter from the design system: a holo ring with ready, counting and busy states.
struct ShutterButton: View {
    enum Phase { case ready, counting(Int), busy, disabled }
    let phase: Phase
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(colors: [Color(red: 0.99, green: 0.62, blue: 0.75), Color(red: 0.62, green: 0.75, blue: 1),
                                                 Color(red: 0.75, green: 0.98, blue: 0.86), Color(red: 1, green: 0.86, blue: 0.55),
                                                 Color(red: 0.99, green: 0.62, blue: 0.75)], center: .center),
                        lineWidth: 6
                    )
                    .rotationEffect(.degrees(spin ? 360 : 0))
                Circle().fill(.white).padding(10).shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                switch phase {
                case let .counting(seconds):
                    Text(seconds, format: .number).font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(.tint)
                case .busy:
                    ProgressView()
                default:
                    Circle().fill(.tint.opacity(0.14)).padding(18)
                }
            }
            .frame(width: 78, height: 78)
            .opacity(isDisabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(Text("camera.shutter"))
        .accessibilityValue(accessibilityValue)
        .onChange(of: isBusy) { _, busy in
            guard !reduceMotion else { return }
            withAnimation(busy ? .linear(duration: 1.6).repeatForever(autoreverses: false) : .default) { spin = busy }
        }
    }

    private var isDisabled: Bool { if case .disabled = phase { true } else { false } }
    private var isBusy: Bool {
        switch phase { case .busy, .counting: true; default: false }
    }
    private var accessibilityValue: Text {
        switch phase {
        case let .counting(seconds): Text("camera.countdown \(seconds)")
        case .busy: Text("badge.busy")
        default: Text(verbatim: "")
        }
    }
}

/// One reusable status badge: Approved, Waiting, Recording, Not synced, 2D, Depth, 3D.
struct StatusBadge: View {
    enum Kind: String {
        case approved, waiting, recording, notSynced, flat, depth, model

        var symbol: String {
            switch self {
            case .approved: "checkmark.seal.fill"
            case .waiting: "clock"
            case .recording: "record.circle"
            case .notSynced: "icloud.slash"
            case .flat: "square"
            case .depth: "square.3.layers.3d"
            case .model: "cube"
            }
        }

        var tint: Color {
            switch self {
            case .approved: .green
            case .waiting: .orange
            case .recording: .red
            case .notSynced: .gray
            case .flat, .depth, .model: .pirikuraAccent
            }
        }
    }

    let kind: Kind

    var body: some View {
        Label(LocalizedStringKey("badge." + kind.rawValue), systemImage: kind.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(kind.tint)
            .modifier(StudioPanel(cornerRadius: 999, tint: kind.tint.opacity(0.18)))
    }
}

/// A glass capsule for controls that float over the camera or media, with the same fallbacks as `StudioPanel`.
struct GlassChip: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(StudioPanel(cornerRadius: 999))
    }
}

extension Color {
    /// "#RRGGBB" as stored on layers.
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x784363
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

/// A card on the signature-experience shelf: what it is and what happens when something isn't available.
struct ExperienceCard: View {
    let feature: MediaExperience
    let selected: Bool

    private var symbol: String {
        switch feature {
        case .livingStrip: "play.rectangle.on.rectangle"
        case .echo: "arrow.triangle.2.circlepath.camera"
        case .remix: "waveform"
        case .freeze: "camera.metering.matrix"
        case .capsule: "hourglass"
        case .drawnWorld: "scribble.variable"
        case .passProp: "hand.raised.fingers.spread"
        case .soundSticker: "speaker.wave.2.bubble"
        case .pairedPrint: "rectangle.split.2x1"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint)
            Text(LocalizedStringKey("media." + feature.rawValue)).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(LocalizedStringKey("shelf." + feature.rawValue)).font(.caption).foregroundStyle(.secondary).lineLimit(3)
        }
        .frame(width: 150, height: 128, alignment: .topLeading)
        .padding(12)
        .modifier(StudioPanel(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(selected ? Color.pirikuraAccent : .clear, lineWidth: 2.5))
    }
}

/// Brand plum, readable in both appearances. Light mode keeps the design system's #7a4263; dark mode lifts it
/// to #d08ab4 so tinted text and icons pass 4.5:1 on dark backgrounds. Increase Contrast pushes both further.
extension Color {
    static let pirikuraAccent = Color(UIColor { traits in
        let high = traits.accessibilityContrast == .high
        if traits.userInterfaceStyle == .dark {
            return high ? UIColor(red: 0.906, green: 0.702, blue: 0.824, alpha: 1) : UIColor(red: 0.816, green: 0.541, blue: 0.706, alpha: 1)
        }
        return high ? UIColor(red: 0.369, green: 0.192, blue: 0.298, alpha: 1) : UIColor(red: 0.478, green: 0.259, blue: 0.388, alpha: 1)
    })

    /// Plum for filled controls that carry white labels (prominent buttons, selected chips, letter avatars).
    /// Stays dark enough for white text in both appearances.
    static let pirikuraFill = Color(UIColor { traits in
        let high = traits.accessibilityContrast == .high
        if traits.userInterfaceStyle == .dark {
            return high ? UIColor(red: 0.478, green: 0.259, blue: 0.388, alpha: 1) : UIColor(red: 0.541, green: 0.298, blue: 0.443, alpha: 1)
        }
        return high ? UIColor(red: 0.369, green: 0.192, blue: 0.298, alpha: 1) : UIColor(red: 0.478, green: 0.259, blue: 0.388, alpha: 1)
    })
}
