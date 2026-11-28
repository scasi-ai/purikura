import SwiftUI
import UIKit

/// The front camera's "flash" (boards §7.3 "Camera features"): when Flash is on with the front camera, the whole
/// screen turns white at full brightness for the moment of capture, then the brightness goes back to what it was.
/// Installs `CameraController.screenFlash` while the view is on screen.
struct ScreenFlash: ViewModifier {
    let camera: CameraController
    @State private var lit = false
    @State private var savedBrightness: CGFloat?

    func body(content: Content) -> some View {
        content
            .overlay {
                if lit {
                    Color.white.ignoresSafeArea().allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear { install() }
            .onDisappear {
                camera.screenFlash = nil
                restore()
            }
    }

    private func install() {
        camera.screenFlash = { on in
            if on {
                if savedBrightness == nil { savedBrightness = UIScreen.main.brightness }
                UIScreen.main.brightness = 1
                lit = true
            } else {
                lit = false
                restore()
            }
        }
    }

    private func restore() {
        if let savedBrightness { UIScreen.main.brightness = savedBrightness }
        savedBrightness = nil
    }
}
