import CoreImage
import PencilKit
import PirikuraCore
import Security
import SwiftUI
import VisionKit

// MARK: Studio for one frame

/// Edits one of your own photos before it goes into a shared room: any native filter and adjustments,
/// plus emoji/Genmoji/scanned stickers with finishes. "Use this edit" bakes everything into a new JPEG.
struct FrameStudioView: View {
    let photo: Data
    let finished: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var recipe = LookRecipe(style: .original, intensity: 1)
    @State private var layers: [Layer] = []
    @State private var media: [MediaReference: Data] = [:]
    @State private var selected: UUID?
    @State private var showFilters = false
    @State private var showStickers = false
    @State private var rendered: UIImage?
    @State private var ink = PKDrawing()
    @State private var drawingMode = false
    @State private var canvasSize: CGSize = .zero

    private var source: UIImage? { UIImage(data: photo) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let image = rendered ?? source {
                        Image(uiImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                GeometryReader { box in
                                    if drawingMode {
                                        PencilCanvas(drawing: $ink)
                                            .onAppear { canvasSize = box.size }
                                            .onChange(of: box.size) { _, size in canvasSize = size }
                                    } else {
                                        placementArea(box.size)
                                    }
                                }
                            }
                            .accessibilityIdentifier("frameStudio.preview")
                    }
                    HStack {
                        Button { showFilters = true } label: {
                            Label { if let id = recipe.filter { Text(LocalizedStringKey("filter." + id)) } else { Text("filters.all") } }
                                icon: { Image(systemName: "camera.filters") }
                        }
                        .accessibilityIdentifier("frameStudio.filters")
                        Button { showStickers = true } label: { Label("stickers.open", systemImage: "face.smiling.inverse") }
                            .accessibilityIdentifier("frameStudio.stickers")
                        Button { drawingMode.toggle() } label: {
                            Label(LocalizedStringKey(drawingMode ? "drawing.stop" : "drawing.draw"), systemImage: "pencil.tip")
                        }
                        .accessibilityIdentifier("frameStudio.draw")
                    }
                    .buttonStyle(.pirikuraGlass)
                    if let index = layers.firstIndex(where: { $0.id == selected }) {
                        Picker("stickers.effect", selection: $layers[index].stickerEffect) {
                            ForEach(StickerEffect.allCases) { Text(LocalizedStringKey("stickers.effect." + $0.rawValue)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Slider(value: $layers[index].transform.scale, in: 0.3...4) { Text("editor.scale") }
                        Button("album.delete", role: .destructive) { layers.remove(at: index); selected = layers.last?.id }
                    }
                    Text("frameStudio.hint").font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("frameStudio.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("profile.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("frameStudio.use") { if let baked = bake() { finished(baked) }; dismiss() }
                        .accessibilityIdentifier("frameStudio.use")
                }
            }
            .sheet(isPresented: $showFilters) {
                FilterPickerView(recipe: recipe, sample: source?.cgImage) { recipe = $0 }
            }
            .sheet(isPresented: $showStickers) {
                StickerStudioSheet(reference: source, addEmoji: { value, effect in
                    var layer = Layer(category: .sticker, content: .sticker(value))
                    layer.stickerEffect = effect
                    add(layer)
                }, addImage: { data, effect in
                    let reference = MediaReference(format: .png)
                    media[reference] = data
                    var layer = Layer(category: .sticker, content: .image(reference))
                    layer.stickerEffect = effect
                    add(layer)
                })
                .presentationDetents([.medium, .large])
            }
            .task(id: RenderKey(recipe: recipe, layers: layers, ink: drawingMode ? PKDrawing() : ink)) { rendered = render(maxSide: 1100) }
        }
    }

    // While drawing, the live canvas shows the ink; the bitmap catches up when drawing mode ends.
    private struct RenderKey: Equatable { let recipe: LookRecipe; let layers: [Layer]; let ink: PKDrawing }

    /// Tap places the selected sticker (or selects the nearest one); drag moves it.
    private func placementArea(_ size: CGSize) -> some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let point = PirikuraCore.Point(x: min(1, max(0, value.location.x / size.width)), y: min(1, max(0, value.location.y / size.height)))
                if value.translation == .zero {
                    let nearest = layers.min { distance($0, point) < distance($1, point) }
                    if let nearest, distance(nearest, point) < 0.12 { selected = nearest.id }
                }
                if let index = layers.firstIndex(where: { $0.id == selected }) { layers[index].transform.position = point }
            })
    }

    private func distance(_ layer: Layer, _ point: PirikuraCore.Point) -> Double {
        hypot(layer.transform.position.x - point.x, layer.transform.position.y - point.y)
    }

    private func add(_ layer: Layer) {
        var placed = layer
        placed.transform.position = PirikuraCore.Point(x: 0.3 + Double(layers.count % 3) * 0.2, y: 0.5)
        placed.transform.scale = 2
        layers.append(placed)
        selected = placed.id
    }

    /// The filtered photo with the stickers drawn on top, at up to `maxSide` pixels.
    private func render(maxSide: CGFloat) -> UIImage? {
        guard let source, let pixels = source.cgImage else { return nil }
        let input = CIImage(cgImage: pixels)
        let scale = min(1, maxSide / max(input.extent.width, input.extent.height))
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let filtered = GPU.cgImage(NativeFilters.apply(recipe, to: small)) else { return nil }
        let size = CGSize(width: filtered.width, height: filtered.height)
        let overlay = StripRenderer.overlayArtwork(layers, media: media, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: filtered).draw(in: CGRect(origin: .zero, size: size))
            overlay?.draw(in: CGRect(origin: .zero, size: size))
            if !drawingMode || maxSide > 1100 { ink.bitmap(canvas: canvasSize, size: size)?.draw(in: CGRect(origin: .zero, size: size)) }
        }
    }

    private func bake() -> Data? { render(maxSide: 1500)?.jpegData(compressionQuality: 0.86) }
}

// MARK: Joining a friend's room

/// Room credentials for rooms this phone joined as a guest, in the Keychain.
enum GuestKeychain {
    private static let service = "Pirikura Guest Rooms"

    static func all() -> [RoomAccess] {
        var query = identity()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return [] }
        return (try? JSONDecoder().decode([RoomAccess].self, from: data)) ?? []
    }

    static func save(_ access: RoomAccess) throws { try write(all().filter { $0.roomId != access.roomId } + [access]) }
    static func remove(_ roomId: String) { try? write(all().filter { $0.roomId != roomId }) }

    private static func write(_ rooms: [RoomAccess]) throws {
        let data = try JSONEncoder().encode(rooms)
        let query = identity()
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(updated)) }
        var insert = query
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        insert[kSecValueData as String] = data
        let added = SecItemAdd(insert as CFDictionary, nil)
        if added != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
    }

    private static func identity() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "rooms"]
    }
}

/// Scan the host's invite QR (or paste the link), then join in the app where the service supports it.
/// Otherwise the invite opens in Safari, as before.
struct JoinRoomView: View {
    var initialLink = ""
    let joined: (RoomAccess) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var link = ""
    @State private var name = ""
    @State private var scanning = false
    @State private var busy = false
    @State private var notice: LocalizedStringKey?
    private let client = RoomClient(origin: PirikuraEndpoint.origin)

    private var invite: RoomInviteLink? { RoomInviteLink(link) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if DataScannerViewController.isSupported {
                        Button { scanning = true } label: { Label("guest.scan", systemImage: "qrcode.viewfinder") }
                            .accessibilityIdentifier("guest.scan")
                    }
                    TextField("guest.link", text: $link, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("guest.link")
                    if !link.isEmpty && invite == nil { Text("guest.badLink").font(.footnote).foregroundStyle(.red) }
                } footer: { Text("guest.linkHint") }
                Section {
                    TextField("guest.yourName", text: $name).accessibilityIdentifier("guest.name")
                    Button("guest.join") { join() }
                        .disabled(busy || invite == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("guest.join")
                    if busy { ProgressView() }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                } footer: { Text("guest.joinFooter") }
            }
            .onAppear { if link.isEmpty { link = initialLink } }
            .navigationTitle("guest.title")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("profile.cancel") { dismiss() } } }
            .fullScreenCover(isPresented: $scanning) {
                QRScanner { value in
                    scanning = false
                    link = value
                }
                .ignoresSafeArea()
            }
        }
    }

    private func join() {
        guard let invite else { return }
        guard invite.belongs(to: PirikuraEndpoint.origin) else { notice = "guest.foreignLink"; return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            guard await client.supportsNativeGuests() else {
                notice = "guest.browserOnly"
                openURL(invite.url)
                return
            }
            do {
                let access = try await client.joinAsGuest(invite, name: name.trimmingCharacters(in: .whitespaces))
                try GuestKeychain.save(access)
                joined(access)
                dismiss()
            } catch let failure as RoomFailure where failure.code == "room_full" {
                notice = "guest.full"
            } catch let failure as RoomFailure where failure.status == 429 {
                notice = "keepsakes.recoveryBusy"
            } catch {
                notice = "guest.unavailable"
            }
        }
    }
}

/// VisionKit's live QR scanner. Calls back once with the first QR payload.
private struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                                recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false,
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case let .barcode(code) = item, let value = code.payloadStringValue, RoomInviteLink(value) != nil {
                    done = true
                    scanner.stopScanning()
                    found(value)
                    return
                }
            }
        }
    }
}

// MARK: In the room as a guest

/// A friend's room on this phone: wait for approval, then join the co-shoot with your own photos,
/// edit them in the studio, and send them into the grid. Leave or delete your data at any time.
struct GuestRoomView: View {
    let access: RoomAccess
    @Environment(\.dismiss) private var dismiss
    @State private var status: GuestRoomStatus?
    @State private var shoot: RemoteRound?
    @State private var gone = false
    @State private var confirmLeave = false
    @State private var confirmErase = false
    private let client = RoomClient(origin: PirikuraEndpoint.origin)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    switch status?.status {
                    case "approved":
                        Label("guest.approved", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        if let round = status?.remote {
                            Button { shoot = round } label: { Label("guest.coShoot", systemImage: "camera.on.rectangle") }
                                .buttonStyle(.pirikuraGlassProminent)
                                .accessibilityIdentifier("guest.coShoot")
                        } else {
                            Text("guest.waitForShoot").foregroundStyle(.secondary)
                        }
                    case "pending":
                        Label("guest.pending", systemImage: "hourglass").accessibilityIdentifier("guest.pending")
                    default:
                        if gone { Text("guest.gone").foregroundStyle(.secondary) } else { ProgressView() }
                    }
                } footer: { Text("guest.studioHint") }
                Section {
                    Button("guest.leave") { confirmLeave = true }
                    Button("guest.eraseMine", role: .destructive) { confirmErase = true }
                }
            }
            .navigationTitle("guest.room")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() } } }
            .task {
                while !Task.isCancelled && !gone {
                    do { status = try await client.guestStatus(access) }
                    catch let failure as RoomFailure where failure.status == 404 || failure.status == 403 {
                        gone = true
                        GuestKeychain.remove(access.roomId)
                    } catch {}
                    try? await Task.sleep(for: .seconds(status?.status == "approved" ? 3 : 2))
                }
            }
            .sheet(item: Binding(get: { shoot.map(ShootItem.init) }, set: { shoot = $0?.round })) { item in
                RemoteShootView(access: access, initial: item.round)
            }
            .confirmationDialog("guest.leave", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("guest.leave", role: .destructive) { finish { try await client.leave(access) } }
            }
            .confirmationDialog("guest.eraseMine", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("guest.eraseMine", role: .destructive) { finish { try await client.eraseMyData(access) } }
            } message: { Text("guest.eraseMessage") }
        }
    }

    private struct ShootItem: Identifiable {
        let round: RemoteRound
        var id: String { round.roundId }
    }

    private func finish(_ action: @escaping () async throws -> Void) {
        Task {
            try? await action()
            GuestKeychain.remove(access.roomId)
            gone = true
            dismiss()
        }
    }
}
