import MetalKit
import SwiftUI

struct StudioPanel: ViewModifier {
    @Environment(\.themePack) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("forcePlainStudio") private var forcePlain = false
    var cornerRadius: CGFloat = 18
    /// A tinted surface (selected chips, prominent buttons).
    var tint: Color? = nil
    /// Liquid Glass reacts to touch (iOS 26); the fallbacks dim slightly while pressed via the button style.
    var interactive = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // Plain opaque surfaces for Reduce Transparency, Increase Contrast, the user's override and thermal pressure.
        if reduceTransparency || contrast == .increased || forcePlain || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            // Boards: Reduce Transparency is the theme's solid colour with a 1.5 pt ink2 edge; Increase Contrast a
            // 2.5 pt ink edge. A tinted surface keeps its tint.
            content
                .background(tint ?? theme.solid, in: shape)
                .overlay(shape.strokeBorder(contrast == .increased ? theme.ink : (tint ?? theme.ink2),
                                            lineWidth: contrast == .increased ? 2.5 : 1.5))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), !Self.forceMetal {
                content.glassEffect(glass, in: shape)
            } else {
                metal(content, shape: shape)
            }
            #else
            metal(content, shape: shape)
            #endif
        }
    }

    /// Debug builds only: `-PirikuraForceMetal YES` shows the pre-iOS 26 Metal panel, so tests can check the fallback.
    private static var forceMetal: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "PirikuraForceMetal")
        #else
        false
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var glass: Glass {
        let base = tint.map { Glass.regular.tint($0) } ?? Glass.regular
        return interactive ? base.interactive() : base
    }
    #endif

    /// Devices without Liquid Glass: a Metal-rendered panel (tinted fill when a tint is set).
    private func metal(_ content: Content, shape: RoundedRectangle) -> some View {
        content
            .background {
                ZStack {
                    theme.solid
                    MetalBacking()
                    // Board metal fallback: a soft top-lit sheen over the panel.
                    LinearGradient(stops: [.init(color: .white.opacity(0.34), location: 0), .init(color: .white.opacity(0.10), location: 0.45),
                                           .init(color: .white.opacity(0.18), location: 1)], startPoint: .top, endPoint: .bottom)
                    if let tint { tint.opacity(0.92) }
                }.clipShape(shape).accessibilityHidden(true)
                // Board `.gl` shadow: 0 8 22 rgba(30,0,40,.16).
                .shadow(color: Color(hex: 0x1E0028).opacity(0.16), radius: 11, y: 4)
            }
            .overlay(shape.strokeBorder(theme.glassEdge, lineWidth: 1))
    }
}

/// Buttons on Liquid Glass (iOS 26), with the Metal panel and plain fallbacks of `StudioPanel`. Kept for older
/// call sites: draws exactly the design system's secondary (or, prominent, primary) button.
struct GlassButton: ButtonStyle {
    var prominent = false
    var shape: CGFloat = PKRadius.pill

    func makeBody(configuration: Configuration) -> some View {
        PKButtonBody(configuration: configuration, kind: prominent ? .primary : .secondary, radius: shape)
    }
}

extension ButtonStyle where Self == GlassButton {
    static var pirikuraGlass: GlassButton { GlassButton() }
    static var pirikuraGlassProminent: GlassButton { GlassButton(prominent: true) }
}

/// Groups glass controls so they blend and morph together on iOS 26; a plain container elsewhere.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !UserDefaults.standard.bool(forKey: "PirikuraForceMetal") {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct MetalBacking: UIViewRepresentable {
    func makeCoordinator() -> BackingRenderer { BackingRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.isAccessibilityElement = false
        view.isUserInteractionEnabled = false
        view.isOpaque = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.colorPixelFormat = .bgra8Unorm
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) { view.setNeedsDisplay() }
}

private final class BackingRenderer: NSObject, MTKViewDelegate {
    let device = MTLCreateSystemDefaultDevice()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?

    override init() {
        super.init()
        guard let device, let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "pirikuraPanelVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "pirikuraPanelFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        if descriptor.vertexFunction != nil && descriptor.fragmentFunction != nil {
            pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        queue = device.makeCommandQueue()
    }

    private static let shader = """
        #include <metal_stdlib>
        using namespace metal;

        struct PanelVertex {
            float4 position [[position]];
            float2 location;
        };

        vertex PanelVertex pirikuraPanelVertex(uint index [[vertex_id]]) {
            const float2 positions[] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
            float2 position = positions[index];
            return { float4(position, 0, 1), (position + 1) * 0.5 };
        }

        fragment float4 pirikuraPanelFragment(PanelVertex pixel [[stage_in]], constant float &dark [[buffer(0)]]) {
            float blend = smoothstep(0.0, 1.0, (pixel.location.x * 0.52 + pixel.location.y * 0.48));
            float3 light = mix(float3(0.95, 0.89, 0.90), float3(0.99, 0.96, 0.92), blend);
            float3 night = mix(float3(0.19, 0.13, 0.20), float3(0.25, 0.17, 0.24), blend);
            return float4(mix(light, night, dark), 1);
        }
        """

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard let pipeline, let command = queue?.makeCommandBuffer(), let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor, let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        var dark: Float = view.traitCollection.userInterfaceStyle == .dark ? 1 : 0
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&dark, length: MemoryLayout<Float>.size, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }
}

/// The whole app's surface. iOS 26: system Liquid Glass (tab bar, toolbars, sheets, lists). Earlier systems:
/// list and form backgrounds are hidden so the Metal backdrop shows behind them, with the same plain fallback
/// as `StudioPanel` for Reduce Transparency, Increase Contrast, thermal pressure and the plain-controls setting.
struct AppSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("forcePlainStudio") private var forcePlain = false

    private var glassAvailable: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            #if DEBUG
            return !UserDefaults.standard.bool(forKey: "PirikuraForceMetal")
            #else
            return true
            #endif
        }
        #endif
        return false
    }

    func body(content: Content) -> some View {
        if glassAvailable || reduceTransparency || contrast == .increased || forcePlain
            || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            content
        } else {
            content
                .scrollContentBackground(.hidden)
                .background { MetalBacking().ignoresSafeArea().accessibilityHidden(true) }
        }
    }
}
