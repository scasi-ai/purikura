import CoreImage
import PirikuraCore
import SwiftUI

/// Every native filter, grouped, with live GPU thumbnails of the real photo, an intensity slider and
/// photo-editor adjustments. Changes apply as you go; Done closes.
struct FilterPickerView: View {
    let sample: CGImage?
    let apply: (LookRecipe) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var recipe: LookRecipe
    @State private var group: FilterCatalog.Group = .photos
    @State private var thumbnails: [String: CGImage] = [:]
    @State private var preview: CGImage?
    @State private var showAdjust = false

    init(recipe: LookRecipe, sample: CGImage?, apply: @escaping (LookRecipe) -> Void) {
        self.sample = sample
        self.apply = apply
        _recipe = State(initialValue: recipe)
        if let id = recipe.filter, let entry = FilterCatalog.entry(id) { _group = State(initialValue: entry.group) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    previewImage
                    groupChips
                    filterRow
                    if recipe.filter != nil || recipe.style != .original {
                        Slider(value: Binding(get: { recipe.intensity }, set: { value in var copy = recipe; copy.intensity = value; set(copy) }), in: 0...1) {
                            Text("look.intensity")
                        }
                        .accessibilityIdentifier("filters.intensity")
                    }
                    DisclosureGroup("filters.adjust", isExpanded: $showAdjust) { adjustSliders }
                        .accessibilityIdentifier("filters.adjust")
                }
                .padding()
            }
            .navigationTitle("filters.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("editor.reset") { set(LookRecipe(intensity: recipe.intensity)) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") { dismiss() }.accessibilityIdentifier("filters.done")
                }
            }
            .task(id: group) { await renderThumbnails() }
            .task(id: recipe) { await renderPreview() }
        }
    }

    @ViewBuilder private var previewImage: some View {
        if let image = preview ?? sample {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("filters.preview")
        }
    }

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassGroup { HStack(spacing: 8) {
                ForEach(FilterCatalog.Group.allCases) { item in
                    Button { group = item } label: {
                        Text(LocalizedStringKey("filters.group." + item.rawValue))
                            .font(.footnote.weight(group == item ? .bold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(group == item ? Color.white : Color.primary)
                            .modifier(StudioPanel(cornerRadius: 999, tint: group == item ? .pirikuraFill : nil, interactive: true))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("filters.group." + item.rawValue)
                    .accessibilityAddTraits(group == item ? .isSelected : [])
                }
            } }
            .padding(.vertical, 2)
        }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                tile(id: nil, title: "look.original")
                ForEach(FilterCatalog.entries(in: group)) { entry in
                    tile(id: entry.id, title: LocalizedStringKey("filter." + entry.id))
                }
            }
        }
    }

    private func tile(id: String?, title: LocalizedStringKey) -> some View {
        let selected = recipe.filter == id && (id != nil || recipe.style == .original)
        return Button {
            set(LookRecipe(style: .original, intensity: id == nil ? recipe.intensity : 1, filter: id, adjust: recipe.adjust))
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image = id.flatMap({ thumbnails[$0] }) ?? (id == nil ? sample : nil) {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.pirikuraAccent : .clear, lineWidth: 3))
                Text(title).font(.caption2).lineLimit(1).frame(width: 80)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filter." + (id ?? "original"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var adjustSliders: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(LookAdjustments.Key.allCases) { key in
                let value = recipe.adjust?[key] ?? 0
                HStack {
                    Text(LocalizedStringKey("adjust." + key.rawValue)).font(.footnote).frame(width: 96, alignment: .leading)
                    Slider(value: Binding(get: { value }, set: { newValue in
                        var copy = recipe
                        var adjust = copy.adjust ?? LookAdjustments()
                        adjust[key] = newValue
                        copy.adjust = adjust.isNeutral ? nil : adjust
                        set(copy)
                    }), in: key.range)
                    .accessibilityIdentifier("adjust." + key.rawValue)
                }
            }
            Button("filters.resetAdjust") { var copy = recipe; copy.adjust = nil; set(copy) }
                .disabled(recipe.adjust == nil)
        }
        .padding(.top, 6)
    }

    private func set(_ value: LookRecipe) {
        recipe = value
        apply(value)
    }

    private func renderThumbnails() async {
        guard let sample else { return }
        let ids = FilterCatalog.entries(in: group).map(\.id).filter { thumbnails[$0] == nil }
        for id in ids {
            let image = await Task.detached(priority: .userInitiated) { NativeFilters.thumbnail(id, source: sample) }.value
            if Task.isCancelled { return }
            if let image { thumbnails[id] = image }
        }
    }

    private func renderPreview() async {
        guard let sample else { return }
        let current = recipe
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let input = CIImage(cgImage: sample)
            let scale = min(1, 900 / max(input.extent.width, input.extent.height))
            let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return GPU.cgImage(NativeFilters.apply(current, to: small))
        }.value
        if !Task.isCancelled { preview = image }
    }
}
