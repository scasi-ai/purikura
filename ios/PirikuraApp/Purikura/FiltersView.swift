import CoreImage
import PirikuraCore
import SwiftUI

/// A shot's look travels in the rakugaki document's per-shot style as `look:` + JSON, next to the AI art styles.
enum ShotLook {
    static let prefix = "look:"

    static func encode(_ recipe: LookRecipe) -> String? {
        guard !recipe.isIdentity, let data = try? JSONEncoder().encode(recipe), let json = String(data: data, encoding: .utf8) else { return nil }
        return prefix + json
    }

    static func decode(_ style: String?) -> LookRecipe? {
        guard let style, style.hasPrefix(prefix) else { return nil }
        return try? JSONDecoder().decode(LookRecipe.self, from: Data(style.dropFirst(prefix.count).utf8))
    }
}

/// Every filter the app can draw (FilterCatalog: purikura looks, Photos styles, portrait, classic, colour, comic,
/// texture, light, blur, distort) with a thumbnail of the actual photo, a strength slider, and the 13 photo-editor
/// adjustments. Used live in the shoot and per shot in rakugaki.
struct FilterPicker: View {
    let source: CGImage?
    @Binding var recipe: LookRecipe
    @Environment(\.themePack) private var theme
    @State private var tab: Tab = .group(.purikura)
    @State private var thumbs: [String: UIImage] = [:]

    enum Tab: Hashable { case group(FilterCatalog.Group), adjust }

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.s) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: PKSpace.xs) {
                    ForEach(FilterCatalog.Group.allCases) { group in
                        chip(LocalizedStringKey("filters.group." + group.rawValue), .group(group))
                    }
                    chip("filters.adjust", .adjust)
                }
            }
            switch tab {
            case .group(let group): filters(in: group)
            case .adjust: adjustments
            }
            if recipe.filter != nil, tab != .adjust {
                // The strength slider shows its word and value, like the boards' slider rows.
                PKSliderRow("pk.filters.strength", value: $recipe.intensity, in: 0...1)
            }
        }
        .task(id: source.map { ObjectIdentifier($0) }) { await renderThumbs() }
    }

    private func chip(_ title: LocalizedStringKey, _ value: Tab) -> some View {
        Button { tab = value } label: {
            Text(title).pkChip(selected: tab == value)
        }
        .buttonStyle(.plain)
    }

    private func filters(in group: FilterCatalog.Group) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PKSpace.xs) {
                cell(id: nil, title: "pk.filters.none")
                ForEach(FilterCatalog.entries(in: group)) { entry in
                    cell(id: entry.id, title: LocalizedStringKey("filter." + entry.id))
                }
            }
        }
    }

    private func cell(id: String?, title: LocalizedStringKey) -> some View {
        let on = recipe.filter == id
        return Button {
            recipe.filter = id
            if id != nil, recipe.intensity < 0.2 { recipe.intensity = 1 }
        } label: {
            VStack(spacing: PKSpace.xxs) {
                Group {
                    if let image = thumbs[id ?? ""] { Image(uiImage: image).resizable().scaledToFill() } else { theme.background }
                }
                .frame(width: 74, height: 98)
                .clipShape(RoundedRectangle(cornerRadius: PKRadius.s))
                .overlay(RoundedRectangle(cornerRadius: PKRadius.s).strokeBorder(on ? theme.pop : .clear, lineWidth: 3))
                Text(title).pkFont(on ? .label : .caption).lineLimit(1).minimumScaleFactor(0.7).frame(width: 78)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var adjustments: some View {
        let binding = Binding<LookAdjustments>(get: { recipe.adjust ?? LookAdjustments() }, set: { recipe.adjust = $0 })
        return ScrollView {
            VStack(spacing: PKSpace.xs) {
                ForEach(LookAdjustments.Key.allCases) { key in
                    PKSliderRow(LocalizedStringKey("adjust." + key.rawValue),
                                value: Binding(get: { binding.wrappedValue[key] }, set: { binding.wrappedValue[key] = $0 }), in: key.range)
                }
                Button("filters.resetAdjust") { recipe.adjust = nil }
                    .buttonStyle(.pkQuiet)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(maxHeight: 260)
    }

    /// Thumbnails of the real photo through every filter, made small on the GPU, off the main thread.
    private func renderThumbs() async {
        guard let source else { return }
        let made = await Task.detached(priority: .userInitiated) { () -> [String: UIImage] in
            let full = CIImage(cgImage: source)
            let scale = 200 / max(full.extent.width, full.extent.height)
            let small = full.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            var out: [String: UIImage] = [:]
            if let cg = GPU.cgImage(small) { out[""] = UIImage(cgImage: cg) }
            for entry in FilterCatalog.all {
                let filtered = NativeFilters.apply(LookRecipe(intensity: 1, filter: entry.id), to: small)
                if let cg = GPU.cgImage(filtered, from: small.extent) { out[entry.id] = UIImage(cgImage: cg) }
            }
            return out
        }.value
        thumbs = made
    }
}

/// Rakugaki's Filters tool: the look previews on the canvas as you pick, and is kept for this shot or every shot.
struct ShotFilterSheet: View {
    let controller: SessionController
    let shot: Int
    @Environment(\.dismiss) private var dismiss
    @State private var recipe = LookRecipe()

    var body: some View {
        NavigationStack { Group {
            VStack(spacing: PKSpace.s) {
                FilterPicker(source: controller.baseThumbnail(shot), recipe: $recipe)
                // Board row2: the secondary choice on the left, the primary one wider on the right (1 : 1.3).
                PKSplitRow {
                    Button { commit(all: true) } label: { Text("pk.allShots").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                    Button { commit(all: false) } label: { Text("pk.filters.thisShot").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary).accessibilityIdentifier("filters.thisShot")
                }
            }
            .padding()
            .navigationTitle("filters.title").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { controller.previewStyle = nil; dismiss() } } }
        }.pkBackdrop() }
        .onAppear { recipe = ShotLook.decode(controller.doc.styles[shot]) ?? LookRecipe(intensity: 1) }
        .onChange(of: recipe) { _, value in controller.previewStyle = (shot, ShotLook.encode(value)) }
        .onDisappear { controller.previewStyle = nil }
    }

    private func commit(all: Bool) {
        let style = ShotLook.encode(recipe)
        controller.edit { doc, me in
            if all { doc.setStyleOnAllShots(style, shotCount: controller.shotIndices.count, by: me) } else { doc.setStyle(style, on: shot, by: me) }
        }
        controller.previewStyle = nil
        dismiss()
    }
}
