import AVFoundation
import SwiftUI

/// The first screen (boards §7.1): the live camera behind three equal glass buttons, a smaller Postcard button, and
/// Album and My stickers in the corner.
struct HomeView: View {
    enum Choice { case solo, startBooth, joinBooth, postcard, album, myStickers, settings, themes, circles }

    let camera: CameraController
    let choose: (Choice) -> Void
    @Environment(\.themePack) private var theme
    @AppStorage("pk.musicOn") private var musicOn = true
    /// The camera starts once the welcome has explained it (or on any later launch), so iOS never asks out of the blue.
    @AppStorage("pk.welcomed") private var welcomed = false
    @State private var together = false

    private var cameraDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }

    var body: some View {
        ZStack {
            // The camera stays off on the menu (owner decision): it burns battery and warms the phone.
            theme.background.ignoresSafeArea()
            ThemeDecor(pack: theme, opacity: 0.55).ignoresSafeArea()
            VStack(spacing: PKSpace.m) {
                // Boards §7.1: the music chip top-left; Album and My stickers, labelled, top-right. Theme, circles
                // and settings sit behind one ⋯ so the camera stays the hero.
                HStack(spacing: PKSpace.xs) {
                    Button { musicOn.toggle(); BoothMusic.shared.update() } label: {
                        Label(LocalizedStringKey(musicOn ? "pk.music.on" : "pk.music.off"), glyph: musicOn ? "♪" : "🔇")
                    }
                    .buttonStyle(.pkSecondary)
                    Spacer()
                    Button { choose(.album) } label: { Label("pk.album", glyph: "🖼") }
                        .buttonStyle(.pkSecondary)
                    Button { choose(.myStickers) } label: { Label("pk.myStickers", glyph: "🧸") }
                        .buttonStyle(.pkSecondary)
                    Menu {
                        // Symbols, not board glyphs: a menu never draws a glyph icon, and its hidden text hides the row from VoiceOver.
                        Button { choose(.themes) } label: { Label("pk.theme", systemImage: "paintpalette") }
                        Button { choose(.circles) } label: { Label("pk.circles", systemImage: "person.3") }
                        Button { choose(.settings) } label: { Label("pk.settings", systemImage: "gearshape") }
                    } label: { Label("pk.more", glyph: "•••") }
                    .buttonStyle(.pkSecondary)
                    .accessibilityLabel(Text("pk.more"))
                    .accessibilityIdentifier("home.more")
                }
                // Board `.gl.pill`: compact labelled pills along the top.
                .controlSize(.small)
                HStack(spacing: PKSpace.xs) {
                    if Pino3DView.isAvailable { Pino3DView(pose: .wave, size: 80) } else { Pino(pose: .wave, size: 64) }
                    Text(verbatim: "ピリクラ").popLettering(44)
                        .accessibilityLabel(Text("pk.appName"))
                }
                Spacer()
                if cameraDenied {
                    VStack(spacing: PKSpace.xs) {
                        Text("pk.cameraDenied").pkFont(.sectionTitle).multilineTextAlignment(.center)
                        Button("pk.openSettings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                            .buttonStyle(.pkPrimary)
                        Text("pk.cameraDenied.still").pkFont(.caption)
                    }
                    .pkPanel()
                }
                // Three equal choices (owner): Solo, Shoot Together and Postcard, the same size and weight.
                VStack(spacing: PKSpace.s) {
                    big("pk.solo", "pk.solo.sub", glyph: "🙋") { choose(.solo) }
                        .accessibilityIdentifier("home.solo")
                    big("pk.together", "pk.together.sub", glyph: "✨") { together = true }
                        .accessibilityIdentifier("home.together")
                        .confirmationDialog("pk.together", isPresented: $together, titleVisibility: .visible) {
                            // Wait for the dialog to close before presenting the next screen, or iOS drops it.
                            Button("pk.startBooth") { after { choose(.startBooth) } }.accessibilityIdentifier("home.start")
                            Button("pk.joinBooth") { after { choose(.joinBooth) } }.accessibilityIdentifier("home.join")
                        }
                    big("pk.postcard", "pk.postcard.sub", glyph: "✉︎") { choose(.postcard) }
                        .accessibilityIdentifier("home.postcard")
                }
                .frame(maxWidth: 520)
                .disabled(cameraDenied)
                .opacity(cameraDenied ? 0.45 : 1)
            }
            .padding(PKSpace.m)
        }
        .onAppear { camera.stop() }
        .onAppear { BoothMusic.shared.update() }
    }

    private func after(_ go: @escaping () -> Void) {
        Task { try? await Task.sleep(for: .milliseconds(400)); go() }
    }

    private func big(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, glyph: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Board mode button: icon, display-face title, `.mini` sub-line, on a 22 px-radius glass card.
            VStack(spacing: PKSpace.xxs) {
                PKGlyph(glyph).pkFont(.headline)
                Text(title).pkFont(.title)
                Text(subtitle).pkFont(.caption).pkSecondaryInk()
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .padding(.vertical, PKSpace.xs)
        }
        .buttonStyle(PKButtonStyle(.secondary, radius: PKRadius.l))
    }
}
