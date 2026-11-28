import Photos
import SwiftUI
import UIKit

/// The session's spatial photos (boards "Animated sheet": animatedLive / Spatial): each one shown flat here (the
/// left eye), saved to Photos as a spatial photo that opens in 3D on Apple Vision Pro, or shared as its HEIC.
enum SpatialLibrary {
    /// Adds one stereo-pair HEIC to Photos. Call inside `performChanges`.
    static func addToLibrary(_ heic: Data) {
        let options = PHAssetResourceCreationOptions()
        options.uniformTypeIdentifier = "public.heic"
        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: heic, options: options)
    }

    /// Writes the HEICs to temporary files for sharing.
    static func files(_ photos: [Data]) -> [URL] {
        photos.enumerated().compactMap { index, data in
            let url = URL.temporaryDirectory.appendingPathComponent("Pirikura-spatial-\(index + 1).heic")
            return (try? data.write(to: url)) != nil ? url : nil
        }
    }
}

struct SpatialSheet: View {
    let photos: [Data]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var note: LocalizedStringKey?
    @State private var sharing: [URL]?
    @State private var askingPhotos = false

    var body: some View {
        NavigationStack { Group {
            VStack(spacing: PKSpace.s) {
                TabView {
                    ForEach(photos.indices, id: \.self) { index in
                        if let image = UIImage(data: photos[index]) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: PKRadius.m))
                                .overlay(alignment: .topLeading) {
                                    Label("pk.spatial.badge", glyph: "⬚")
                                        .pkFont(.label)
                                        .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs)
                                        .pkGlass(PKRadius.pill)
                                        .padding(PKSpace.s)
                                }
                                .padding(.horizontal, PKSpace.xxs)
                                .accessibilityLabel(Text("pk.spatial.photo \(index + 1)"))
                        }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                // Board animatedLive: the photo with its corner pill, then one bottom panel: what it is, the note,
                // and the button pair (Share : Save at 1 : 1.3).
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    HStack(spacing: PKSpace.xs) {
                        Pino(pose: .peace, size: 44)
                        Text("pk.spatial.hint").pkFont(.caption).pkSecondaryInk().fixedSize(horizontal: false, vertical: true)
                    }
                    if let note { Label(note, glyph: "ℹ︎").pkFont(.label) }
                    PKSplitRow {
                        Button { sharing = SpatialLibrary.files(photos) } label: {
                            Label("pk.share", glyph: "⇪").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkSecondary)
                        Button { if PhotosAsk.needed { askingPhotos = true } else { Task { await save() } } } label: {
                            Label("pk.spatial.save", glyph: "⤓").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("spatial.save")
                    }
                }
                .pkPanel(padding: PKSpace.s)
            }
            .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(Text("pk.spatial")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("pk.close") { dismiss() }.buttonStyle(.pkSecondary).controlSize(.small)
                }
            }
            .photosAddOnlyAsk(isPresented: $askingPhotos) { Task { await save() } }
            .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
                if let sharing { ActivitySheet(items: sharing).presentationDetents([.medium, .large]) }
            }
        }.pkBackdrop() }
    }

    private func save() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { note = "pk.saveDenied"; return }
        let photos = photos
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for heic in photos { SpatialLibrary.addToLibrary(heic) }
            }
            note = "pk.spatial.saved"
            BoothAudio.tap()
        } catch {
            note = "pk.saveFailed"
        }
    }
}
