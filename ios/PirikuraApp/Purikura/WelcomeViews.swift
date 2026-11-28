import AVFoundation
import SwiftUI

/// First launch (boards 3·9 "First launch"): Pino, the logo and Pino's hello centred in the upper screen over the
/// theme's decorations, and everything to read and tap on one glass panel at the bottom: first the promises in plain
/// words (including what the server keeps), then the camera explained as step 1 before iOS asks.
struct PurikuraWelcome: View {
    let next: () -> Void
    @AppStorage("pk.theme") private var themeRaw = ThemePack.kawaii.rawValue
    @AppStorage("pk.welcomed") private var welcomed = false
    @State private var cameraStep = false
    private var theme: ThemePack { ThemePack(rawValue: themeRaw) ?? .kawaii }

    var body: some View {
        VStack(spacing: PKSpace.l) {
            // Board: mascot (96 px), the pop-lettered logo and the hello line, centred, 10 px apart.
            VStack(spacing: PKSpace.s) {
                // 3D Pino where the GPU allows it (tap to make Pino hop), else the drawn Pino.
                if Pino3DView.isAvailable { Pino3DView(pose: cameraStep ? .peace : .wave, size: 170) }
                else { Pino(pose: cameraStep ? .peace : .wave, size: 134) }
                Text(verbatim: "ピリクラ").popLettering(40)
                Text("pk.welcome.hi").pkFont(.sectionTitle).multilineTextAlignment(.center)
                    .padding(.horizontal, PKSpace.l)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            // Board: one glass panel at the bottom (14 px in from the sides, 18 px up), rows 8 px apart.
            VStack(spacing: PKSpace.s) {
                if cameraStep {
                    PKStep(1, "pk.welcome.cameraBody")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        Task {
                            _ = await AVCaptureDevice.requestAccess(for: .video)
                            welcomed = true
                            next()
                        }
                    } label: { Text("pk.welcome.turnOnCamera").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("welcome.camera")
                    Button("pk.welcome.later") { welcomed = true; next() }.buttonStyle(.pkQuiet)
                } else {
                    VStack(alignment: .leading, spacing: PKSpace.s) {
                        promise("camera.fill", "pk.welcome.booth")
                        promise("lock.fill", "pk.welcome.encrypted")
                        promise("at", "pk.welcome.server")
                        promise("person.3.fill", "pk.welcome.together")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation { cameraStep = true } } label: { Text("pk.welcome.start").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("welcome.start")
                }
            }
            .pkPanel()
            .frame(maxWidth: 520)
        }
        .padding(.horizontal, PKSpace.l).padding(.top, PKSpace.l).padding(.bottom, PKSpace.l)
        .background { ThemeDecor(pack: theme).ignoresSafeArea().accessibilityHidden(true) }
        .themed(theme)
    }

    private func promise(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text).pkFont(.body) } icon: { Image(systemName: symbol).foregroundStyle(theme.pop) }
    }
}
