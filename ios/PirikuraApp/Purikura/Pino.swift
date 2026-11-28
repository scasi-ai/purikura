import SwiftUI

/// Pino, Pirikura's brand character: a round lemon-yellow (lutino) budgie with pink blush (owner decision,
/// 28 Nov 2026). Shown on onboarding and every app screen. Drawn from the sticker art so the mascot, the Pino
/// stickers and the app icon match. Pino bobs unless Reduce Motion is on.
struct Pino: View {
    enum Pose { case wave, heart, peace, sing, sleep, peek, cheer }

    var pose: Pose = .wave
    var size: CGFloat = 60
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.themePack) private var theme
    @State private var up = false

    /// Pino's own pose art (the Pino sticker pack).
    private var key: String {
        switch pose {
        case .wave: "pinoWave"
        case .cheer: "pinoCheer"
        case .heart: "pinoHeart"
        case .peace: "pinoPeace"
        case .sing: "pinoSing"
        case .sleep: "pinoSleep"
        case .peek: "pinoPeek"
        }
    }

    var body: some View {
        Group {
            if let data = StickerArt.png(.pino, key, theme: theme, side: max(200, (size * 3).rounded())),
               let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Circle().fill(Color(hex: 0xFFE45C))
            }
        }
        .frame(width: size, height: size)
        .offset(y: up ? -size * 0.06 : 0)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { up = true }
        }
        .accessibilityHidden(true)
    }
}

/// The old mascot's name, kept so branches still in flight compile; new code uses `Pino`.
typealias Piri = Pino
