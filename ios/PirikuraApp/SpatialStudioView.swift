import Metal
import PirikuraCore
import SceneKit
import SwiftUI
import UniformTypeIdentifiers

struct SpatialStudioView: View {
    let category: Layer.Category
    let theme: Theme
    var initial: SpatialPresets? = nil
    var existingModel: URL? = nil
    let insert: (SpatialPresets, Data, Data?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var themePack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pitch = -15.0
    @State private var yaw = 25.0
    @State private var cameraDistance = 4.2
    @State private var stage: GeometryStage?
    @State private var source: Data?
    @State private var importing = false
    @State private var error = false
    @State private var shadow = true
    @State private var capturing = false

    var body: some View {
        NavigationStack { Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    // Purikura look (parity audit): Pino, the model on a panel, controls on a panel, theme backdrop.
                    PinoHeader(pose: .peace, title: "pk.make3d.title", subtitle: "pk.make3d.studioSubtitle")
                    if let stage {
                        SceneView(scene: stage.scene, pointOfView: stage.camera, options: reduceMotion ? [] : [.rendersContinuously])
                            .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: PKRadius.m))
                            .padding(PKSpace.xs).pkGlass(PKRadius.l)
                            .accessibilityLabel(Text("studio.modelPreview"))
                    }
                    VStack(alignment: .leading, spacing: 15) {
                    labeledSlider("studio.pitch", value: $pitch, range: -80...80)
                    labeledSlider("studio.yaw", value: $yaw, range: -180...180)
                    labeledSlider("studio.distance", value: $cameraDistance, range: 2.4...8)
                    if category != .background {
                        Toggle("studio.dropShadow", isOn: $shadow)
                            .onChange(of: shadow) { _, on in stage?.setShadow(on) }
                            .task(id: stage.map(ObjectIdentifier.init)) { stage?.setShadow(shadow) }
                    }
                    if ObjectCaptureModel.isSupported {
                        Button { capturing = true } label: {
                            Label("capture3d.open", glyph: "⬡").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("studio.capture3d")
                    }
                    studioActions
                    if error { Text("studio.modelError").pkSecondaryInk() }
                    }
                    .padding(PKSpace.m).pkGlass(PKRadius.l)
                }.padding()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ThemeBackdrop() }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle("studio.model3d")
            .toolbar { Button("common.done") { dismiss() } }
            .task {
                if stage == nil {
                    if let initial {
                        pitch = initial.pitch
                        yaw = initial.yaw
                        cameraDistance = initial.cameraDistance
                    }
                    if let existingModel, let imported = try? Data(contentsOf: existingModel),
                       let opened = try? GeometryStage(category: category, theme: theme, imported: imported) {
                        source = imported
                        stage = opened
                    } else if existingModel == nil {
                        stage = GeometryStage(category: category, theme: theme)
                    } else {
                        error = true
                    }
                }
                rotate()
            }
            .onChange(of: pitch) { _, _ in rotate() }
            .onChange(of: yaw) { _, _ in rotate() }
            .onChange(of: cameraDistance) { _, _ in rotate() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.usdz]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size > 0, size <= GeometryStage.modelLimit else { throw CameraFailure.invalidPhoto }
                    load(try Data(contentsOf: url))
                } catch { self.error = true }
            }
            .fullScreenCover(isPresented: $capturing) { Group {
                ObjectCaptureFlow { model in load(model) }
            }.pkSheet(themePack) }
        }.pkBackdrop() }
    }

    private var studioActions: some View {
        HStack {
            Button("studio.importModel") { importing = true }
                .buttonStyle(.pkSecondary)
            Button("editor.addToStrip", action: add)
                .buttonStyle(.pkPrimary)
                .disabled(stage == nil)
        }
    }

    private func labeledSlider(_ title: LocalizedStringKey, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) {
            Text(title)
            Slider(value: value, in: range) { Text(title) }
        }
    }

    private func load(_ data: Data) {
        do {
            let chosen = try GeometryStage(category: category, theme: theme, imported: data)
            source = data
            stage = chosen
            error = false
            rotate()
        } catch { self.error = true }
    }

    private func rotate() {
        stage?.position(pitch: pitch, yaw: yaw, distance: cameraDistance)
    }

    private func add() {
        guard let stage, let device = MTLCreateSystemDefaultDevice() else { error = true; return }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera
        let snapshot = renderer.snapshot(atTime: 0, with: CGSize(width: 720, height: 720), antialiasingMode: .multisampling4X)
        guard let pixels = snapshot.pngData() else { error = true; return }
        let id = source == nil ? theme.rawValue + "." + category.rawValue : "import.usdz"
        let preset = SpatialPresets(id: id, pitch: pitch, yaw: yaw, cameraDistance: cameraDistance, flattened: MediaReference(format: .png))
        insert(preset, pixels, source)
    }
}

@MainActor
private final class GeometryStage {
    /// Object Capture models reconstructed on the phone are usually 5-30 MB.
    static let modelLimit = 40 * 1024 * 1024
    let scene = SCNScene()
    let camera = SCNNode()
    private let prop = SCNNode()
    private var modelDirectory: URL?

    init(category: Layer.Category, theme: Theme) {
        setup(category: category, theme: theme)
        if category == .background {
            arrangedSet(theme)
        } else {
            let shape: SCNGeometry = switch (theme, category) {
            case (.newYear, .object): SCNCylinder(radius: 0.65, height: 1.4)
            case (.christmas, .object): SCNBox(width: 1.1, height: 1.1, length: 1.1, chamferRadius: 0.12)
            case (.winter, .object): SCNSphere(radius: 0.74)
            case (_, .sticker): SCNTorus(ringRadius: 0.58, pipeRadius: 0.18)
            default: SCNCapsule(capRadius: 0.48, height: 1.5)
            }
            let hero = model(shape, color: palette(theme).0)
            prop.addChildNode(hero)
            let trim = model(SCNSphere(radius: 0.23), color: palette(theme).1)
            trim.position = SCNVector3(0.45, 0.43, 0.35)
            prop.addChildNode(trim)
        }
    }

    init(category: Layer.Category, theme: Theme, imported data: Data) throws {
        setup(category: category, theme: theme)
        guard !data.isEmpty, data.count <= Self.modelLimit else { throw CameraFailure.invalidPhoto }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pirikura-Model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer {
            if modelDirectory == nil { try? FileManager.default.removeItem(at: directory) }
        }
        // SceneKit resolves USDZ as a file package and may load its textures after parsing.
        let url = directory.appendingPathComponent("Model.usdz")
        try data.write(to: url, options: .atomic)
        guard let sceneSource = SCNSceneSource(url: url, options: nil) else { throw CameraFailure.invalidPhoto }
        let imported = try sceneSource.scene(options: nil)
        var nodes = 0
        var geometries = 0
        imported.rootNode.enumerateChildNodes { node, stop in
            nodes += 1
            if node.geometry != nil { geometries += 1 }
            if nodes > 160 { stop.pointee = true }
        }
        guard (1...160).contains(nodes), geometries > 0 else { throw CameraFailure.invalidPhoto }
        let bounds = imported.rootNode.boundingBox
        let width = bounds.max.x - bounds.min.x
        let height = bounds.max.y - bounds.min.y
        let depth = bounds.max.z - bounds.min.z
        let largest = max(width, height, depth)
        guard largest.isFinite, largest > 0 else { throw CameraFailure.invalidPhoto }
        let group = SCNNode()
        let factor = 1.55 / largest
        group.scale = SCNVector3(factor, factor, factor)
        group.position = SCNVector3(
            -(bounds.max.x + bounds.min.x) * 0.5 * factor,
            -(bounds.max.y + bounds.min.y) * 0.5 * factor,
            -(bounds.max.z + bounds.min.z) * 0.5 * factor
        )
        for node in imported.rootNode.childNodes { group.addChildNode(node.clone()) }
        prop.addChildNode(group)
        modelDirectory = directory
    }

    deinit {
        if let modelDirectory { try? FileManager.default.removeItem(at: modelDirectory) }
    }

    private let shadowFloor: SCNNode = {
        let plane = SCNPlane(width: 6, height: 6)
        let material = SCNMaterial()
        material.lightingModel = .shadowOnly
        material.colorBufferWriteMask = .alpha
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.position.y = -0.75
        return node
    }()

    /// A soft drop shadow under props and stickers, carried into the flattened image.
    func setShadow(_ on: Bool) {
        if on, shadowFloor.parent == nil { scene.rootNode.addChildNode(shadowFloor) }
        if !on { shadowFloor.removeFromParentNode() }
        for node in scene.rootNode.childNodes where node.light?.type == .directional {
            node.light?.shadowMode = .deferred
            node.light?.shadowRadius = 8
            node.light?.shadowColor = UIColor.black.withAlphaComponent(0.35)
        }
    }

    func position(pitch: Double, yaw: Double, distance: Double) {
        prop.eulerAngles = SCNVector3(Float(pitch * .pi / 180), Float(yaw * .pi / 180), 0)
        camera.position = SCNVector3(0, 0, Float(distance))
    }

    private func setup(category: Layer.Category, theme: Theme) {
        scene.background.contents = category == .background ? palette(theme).1 : UIColor.clear
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 43
        scene.rootNode.addChildNode(camera)
        scene.rootNode.addChildNode(prop)
        let main = SCNNode()
        main.light = SCNLight()
        main.light?.type = .directional
        main.light?.intensity = 1250
        main.light?.castsShadow = true
        main.eulerAngles = SCNVector3(-0.62, -0.49, 0)
        scene.rootNode.addChildNode(main)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 420
        scene.rootNode.addChildNode(fill)
    }

    private func arrangedSet(_ theme: Theme) {
        let (front, back) = palette(theme)
        for index in 0..<6 {
            let plinth = model(SCNBox(width: 0.62, height: CGFloat(0.6 + 0.25 * Double(index % 3)), length: 0.52, chamferRadius: 0.06),
                               color: index.isMultiple(of: 2) ? front : back)
            plinth.position = SCNVector3(Float(index % 3 - 1) * 0.66, -0.32, Float(index / 3) * -0.72)
            prop.addChildNode(plinth)
        }
        let horizon = model(SCNPlane(width: 4, height: 4), color: back)
        horizon.eulerAngles.x = -.pi / 2
        horizon.position.y = -0.6
        prop.addChildNode(horizon)
    }

    private func model(_ geometry: SCNGeometry, color: UIColor) -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = 0.36
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    private func palette(_ theme: Theme) -> (UIColor, UIColor) {
        switch theme {
        case .booth: (StripRenderer.color("#ae5b89"), StripRenderer.color("#f9d4bd"))
        case .christmas: (StripRenderer.color("#b84b50"), StripRenderer.color("#dab66b"))
        case .winter: (StripRenderer.color("#6689be"), StripRenderer.color("#d0c4f2"))
        case .newYear: (StripRenderer.color("#ce452e"), StripRenderer.color("#fbdb91"))
        }
    }
}
