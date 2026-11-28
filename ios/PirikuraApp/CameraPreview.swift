import CoreImage
import MetalKit
import SwiftUI

/// Draws camera frames on the GPU: the capture queue hands over a filtered CIImage, and the Metal view
/// renders it aspect-filled at the display's pace with no bitmap copies in between.
final class PreviewRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var latest: CIImage?
    private let queue: MTLCommandQueue? = GPU.device?.makeCommandQueue()

    var isAvailable: Bool { GPU.device != nil && queue != nil }

    func submit(_ image: CIImage) {
        lock.lock()
        latest = image
        lock.unlock()
    }

    func clear() {
        lock.lock()
        latest = nil
        lock.unlock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        lock.lock()
        let image = latest
        lock.unlock()
        guard let image, let drawable = view.currentDrawable, let buffer = queue?.makeCommandBuffer() else { return }
        let target = view.drawableSize
        guard target.width > 0, target.height > 0, image.extent.width > 0, image.extent.height > 0 else { return }
        let scale = max(target.width / image.extent.width, target.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let placed = scaled.transformed(by: CGAffineTransform(
            translationX: (target.width - scaled.extent.width) / 2 - scaled.extent.minX,
            y: (target.height - scaled.extent.height) / 2 - scaled.extent.minY))
        let destination = CIRenderDestination(width: Int(target.width), height: Int(target.height),
                                              pixelFormat: view.colorPixelFormat, commandBuffer: buffer) { drawable.texture }
        destination.isFlipped = true
        _ = try? GPU.context.startTask(toClear: destination)
        _ = try? GPU.context.startTask(toRender: placed, to: destination)
        buffer.present(drawable)
        buffer.commit()
    }
}

struct CameraPreview: UIViewRepresentable {
    let renderer: PreviewRenderer

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: GPU.device)
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.delegate = renderer
        view.isOpaque = true
        view.backgroundColor = .black
        view.accessibilityIdentifier = "camera.preview"
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {}
}
