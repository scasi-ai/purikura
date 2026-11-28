import PencilKit
import PirikuraCore
import SwiftUI

/// PencilKit canvas with Apple's tool picker: pen, pencil, marker, crayon, fountain pen, watercolor and monoline,
/// eraser, lasso and ruler, any color, and Apple Pencil pressure and tilt. Fingers draw too.
struct PencilCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing

    func makeCoordinator() -> Coordinator { Coordinator(drawing: $drawing) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawingPolicy = .anyInput
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.accessibilityIdentifier = "pencil.canvas"
        canvas.tool = PKInkingTool(.pen, color: UIColor(red: 0.47, green: 0.26, blue: 0.39, alpha: 1), width: 8)
        let picker = PKToolPicker()
        picker.setVisible(true, forFirstResponder: canvas)
        picker.addObserver(canvas)
        context.coordinator.picker = picker
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        if canvas.drawing != drawing { canvas.drawing = drawing }
    }

    static func dismantleUIView(_ canvas: PKCanvasView, coordinator: Coordinator) {
        coordinator.picker?.setVisible(false, forFirstResponder: canvas)
        coordinator.picker?.removeObserver(canvas)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        @Binding var drawing: PKDrawing
        var picker: PKToolPicker?
        init(drawing: Binding<PKDrawing>) { _drawing = drawing }
        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) { drawing = canvas.drawing }
    }
}

extension PKDrawing {
    /// The drawing as a transparent bitmap of `size`, from a canvas that was `canvas` points large.
    func bitmap(canvas: CGSize, size: CGSize) -> UIImage? {
        guard !strokes.isEmpty, canvas.width > 0, canvas.height > 0 else { return nil }
        let scale = size.width / canvas.width
        let rendered = image(from: CGRect(origin: .zero, size: canvas), scale: scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            rendered.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// Draw over the whole strip with PencilKit. Done adds the drawing as one full-canvas layer above the photos,
/// which rooms share like any other image layer.
struct StripDrawingSheet: View {
    let backdrop: UIImage
    let finished: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var drawing = PKDrawing()
    @State private var canvasSize: CGSize = .zero

    var body: some View {
        NavigationStack {
            GeometryReader { box in
                let fit = fitted(backdrop.size, in: box.size)
                ZStack {
                    Image(uiImage: backdrop).resizable().scaledToFit().frame(width: fit.width, height: fit.height)
                    PencilCanvas(drawing: $drawing).frame(width: fit.width, height: fit.height)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { canvasSize = fit }
                .onChange(of: box.size) { _, size in canvasSize = fitted(backdrop.size, in: size) }
            }
            .padding(.bottom, 90) // room for the tool picker
            .navigationTitle("drawing.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("profile.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("drawing.add") {
                        let output = CGSize(width: 1080, height: 1080 * backdrop.size.height / max(1, backdrop.size.width))
                        if let png = drawing.bitmap(canvas: canvasSize, size: output)?.pngData() { finished(png) }
                        dismiss()
                    }
                    .disabled(drawing.strokes.isEmpty)
                    .accessibilityIdentifier("drawing.add")
                }
            }
        }
    }

    private func fitted(_ content: CGSize, in space: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0 else { return space }
        let scale = min(space.width / content.width, space.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }
}
