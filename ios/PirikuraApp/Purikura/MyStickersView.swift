import PirikuraCore
import SwiftUI

/// My stickers (boards "My stickers"): 2D scans and stickers made in Pirikura, and 3D stickers made with Object
/// Capture outside the rakugaki timer (owner decision). Long-press to delete. Saved stickers also appear in Messages.
struct MyStickersView: View {
    @Environment(\.themePack) private var theme
    let camera: CameraController
    let close: () -> Void
    /// Opens on every pack, so all the stickers can be browsed without shooting first.
    @State private var tab = 2
    @State private var files: [URL] = []
    @State private var scanning = false
    @State private var making3D = false

    @State private var scanning3D = false

    var body: some View {
        NavigationStack { Group {
            ScrollView {
                // Board "My stickers": "🧸 My stickers" top-left, the tabs, a 3-column grid 8 px apart, the hint under it.
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: PKSpace.xxs) {
                            Label("pk.myStickers", glyph: "🧸").pkFont(.title).lineLimit(2).minimumScaleFactor(0.6)
                                .accessibilityAddTraits(.isHeader)
                            Text("pk.myStickers.subtitle").pkFont(.caption).pkSecondaryInk()
                        }
                        Spacer(minLength: 0)
                        Pino(pose: .heart, size: 56) // Owner rule: Pino on every screen.
                    }
                    .padding(.bottom, PKSpace.xxs)
                    Picker("pk.myStickers", selection: $tab) {
                        Text("pk.myStickers.packs").tag(2)
                        Text("pk.myStickers.2d").tag(0)
                        Text("pk.myStickers.3d").tag(1)
                    }
                    .adaptiveSegmented()
                    if tab == 2 { PackBrowser() } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.s), count: 3), spacing: PKSpace.s) {
                        Button(action: make) {
                            VStack(spacing: PKSpace.xs) {
                                Image(systemName: tab == 0 ? "viewfinder" : "plus").pkFont(.headline)
                                Text(LocalizedStringKey(tab == 0 ? "pk.scan" : "pk.myStickers.make3d"))
                                    .pkFont(.micro).multilineTextAlignment(.center)
                            }
                            .padding(PKSpace.xs)
                            .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                            .pkGlass(PKRadius.m)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(tab == 0 ? "myStickers.scan" : "myStickers.make3d")
                        ForEach(files.filter { $0.lastPathComponent.hasPrefix(tab == 1 ? "3d-" : "") && (tab == 1 || !$0.lastPathComponent.hasPrefix("3d-")) }, id: \.self) { file in
                            if let image = UIImage(contentsOfFile: file.path) {
                                Image(uiImage: image).resizable().scaledToFit().padding(PKSpace.s)
                                    .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                    .pkGlass(PKRadius.m)
                                    .contextMenu {
                                        Button("pk.delete", role: .destructive) { ThreeDScans.delete(file); load() }
                                    }
                            }
                        }
                    }
                    Text(LocalizedStringKey(tab == 1 && !ObjectCaptureSupport.isSupported ? "pk.myStickers.noLidar" : "pk.myStickers.deleteHint"))
                        .pkFont(.caption).pkSecondaryInk()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.l)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ThemeBackdrop() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close", action: close) } }
            .onAppear(perform: load)
            .fullScreenCover(isPresented: $scanning, onDismiss: load) {
                // The booth camera is already running; cut out with it rather than a second camera session.
                ScanCamera(camera: camera) { data, finish in
                    scanning = false
                    // The scan camera hands back the lifted sticker with the finish picked for it.
                    guard let data else { return }
                    var png = data
                    if finish != .none, let image = UIImage(data: data), let done = StickerEffects.render(image, effect: finish).pngData() { png = done }
                    StickerShelf.save(png)
                    load()
                }
                .pkSheet(theme)
            }
            // LiDAR phones scan straight away (boards make3d1/make3d2); the model and its picture are kept.
            .fullScreenCover(isPresented: $scanning3D, onDismiss: load) { Group {
                ObjectCaptureFlow { model in ThreeDScans.save(model: model) }
            }.pkSheet(theme) }
            .sheet(isPresented: $making3D, onDismiss: load) { Group {
                // Other phones: the studio (theme pack shapes, or import a .usdz). Keeps the model when there is one.
                SpatialStudioView(category: .sticker, theme: .booth) { _, flattened, model in
                    ThreeDScans.save(png: flattened, model: model); making3D = false
                }
            }.pkSheet(theme) }
        }.pkBackdrop() }
    }

    private func make() {
        if tab == 0 { scanning = true } else if ObjectCaptureSupport.isSupported { scanning3D = true } else { making3D = true }
    }

    private func load() {
        guard let folder = PirikuraAppGroup.stickers else { files = []; return }
        files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "png" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}

enum ObjectCaptureSupport {
    @MainActor static var isSupported: Bool { ObjectCaptureModel.isSupported }
}

/// Every sticker pack, browsable from home (Pino, bears, cats, dogs, bunnies, pandas, vintage, kawaii, budgies).
/// Placing happens in rakugaki; this is the catalogue.
private struct PackBrowser: View {
    @Environment(\.themePack) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.m) {
            Text("pk.myStickers.packsHint").pkFont(.caption).pkSecondaryInk()
            ForEach(StickerArt.Pack.allCases) { pack in
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    Text(LocalizedStringKey("pk.stickers.sub." + pack.rawValue)).pkFont(.sectionTitle)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PKSpace.xs), count: 4), spacing: PKSpace.xs) {
                        ForEach(pack.keys, id: \.self) { key in
                            if let image = StickerArt.thumbnail(pack, key, theme: theme) {
                                Image(uiImage: image).resizable().scaledToFit().padding(PKSpace.xxs)
                                    .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                    .pkGlass(PKRadius.s)
                                    .accessibilityLabel(Text(LocalizedStringKey("pk.stickers.art." + pack.rawValue + "." + key)))
                            }
                        }
                    }
                }
            }
        }
    }
}
