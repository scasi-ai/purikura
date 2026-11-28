import PirikuraCore
import SwiftUI

/// Apply a theme pack to an existing draft: choose what comes with it and preview before applying.
struct PackApplySheet: View {
    let model: BoothModel
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var theme: Theme
    @State private var useLook = true
    @State private var addGreeting = true
    @State private var motion: Bool

    init(model: BoothModel, project: Project) {
        self.model = model
        self.project = project
        _theme = State(initialValue: project.design.theme.theme == .booth ? Theme.seasonal(on: .now) : project.design.theme.theme)
        _motion = State(initialValue: project.mediaPlan?.seasonalMotion == true)
    }

    private var preview: Project {
        var draft = project
        apply(to: &draft.design)
        return draft
    }

    private var greeting: String? { theme.greeting(for: project.design.language) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Image(uiImage: StripRenderer.render(preview, media: model.media, width: 360))
                        .resizable().scaledToFit().frame(maxHeight: 280).frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("editor.preview"))
                }
                Section("studio.packs") {
                    ForEach(Theme.allCases) { option in
                        Button { theme = option } label: {
                            HStack {
                                Circle().fill(Color(uiColor: StripRenderer.colors(option).paper)).frame(width: 26, height: 26)
                                    .overlay(Circle().strokeBorder(.quaternary))
                                Text(LocalizedStringKey("theme." + option.rawValue)).foregroundStyle(.primary)
                                Spacer()
                                if theme == option { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                }
                Section {
                    Toggle("pack.useLook", isOn: $useLook).disabled(theme.coordinatedLook == nil)
                    Toggle("pack.addGreeting", isOn: $addGreeting).disabled(greeting == nil)
                    Toggle("media.seasonalMotion", isOn: $motion).disabled(theme == .booth)
                } footer: { Text("pack.footer") }
            }
            .navigationTitle("pack.applyTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("profile.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("pack.apply") {
                        model.edit { apply(to: &$0) }
                        model.setSeasonalMotion(motion && theme != .booth)
                        dismiss()
                    }
                    .buttonStyle(.pirikuraGlassProminent)
                }
            }
        }
    }

    private func apply(to design: inout StripDesign) {
        design.theme = ThemeReference(theme: theme)
        if useLook, let look = theme.coordinatedLook {
            design.look = look
            for id in design.frames.keys { design.frames[id]?.look = look }
        }
        let greetings = Set(Theme.allCases.compactMap { $0.greeting(for: design.language) })
        design.layers.removeAll { layer in
            if case let .text(text) = layer.content { return greetings.contains(text) }
            return false
        }
        if addGreeting, let greeting {
            design.layers.append(Layer(content: .text(greeting), transform: LayerTransform(position: PirikuraCore.Point(x: 0.5, y: 0.95)),
                                       style: TextStyle.outline.rawValue))
        }
    }
}

/// 年賀状: a 100 × 148 mm New Year postcard with the zodiac and a formal or playful greeting.
struct NengajoSheet: View {
    let model: BoothModel
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var year: Int
    @State private var tone = Nengajo.Tone.formal

    init(model: BoothModel, project: Project) {
        self.model = model
        self.project = project
        let now = Calendar.current.dateComponents([.year, .month], from: .now)
        _year = State(initialValue: (now.year ?? 2027) + ((now.month ?? 1) >= 10 ? 1 : 0))
    }

    private var lines: [String] { Nengajo.lines(year: year, tone: tone, language: project.design.language) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $year, in: 2025...2040) {
                        LabeledContent("nengajo.year") { Text(verbatim: "\(year) · \(Nengajo.zodiac(year).kanji)") }
                    }
                    Picker("nengajo.tone", selection: $tone) {
                        ForEach(Nengajo.Tone.allCases) { Text(LocalizedStringKey("nengajo.tone." + $0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("nengajo.wording") {
                    ForEach(lines, id: \.self) { Text(verbatim: $0) }
                }
                Section {
                    Image(uiImage: StripRenderer.render(card, media: model.media, width: 360))
                        .resizable().scaledToFit().frame(maxHeight: 300).frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("editor.preview"))
                } footer: { Text("nengajo.footer") }
            }
            .navigationTitle("nengajo.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("profile.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("nengajo.make") {
                        let made = card.design
                        model.edit { $0 = made }
                        dismiss()
                    }
                    .buttonStyle(.pirikuraGlassProminent)
                }
            }
        }
    }

    private var card: Project {
        var draft = project
        draft.design.layout = .postcard
        draft.design.theme = ThemeReference(theme: .newYear)
        let earlier = Set((year - 3...year + 3).flatMap { y in Nengajo.Tone.allCases.flatMap { Nengajo.lines(year: y, tone: $0, language: project.design.language) } })
        draft.design.layers.removeAll { layer in
            if case let .text(text) = layer.content { return earlier.contains(text) || isZodiac(layer) }
            return false
        }
        let top = 0.70
        for (index, line) in lines.enumerated() {
            let first = index == 0
            draft.design.layers.append(Layer(
                content: .text(line),
                transform: LayerTransform(position: PirikuraCore.Point(x: 0.5, y: top + Double(index) * 0.065), scale: first ? 1.6 : 0.9),
                color: first ? "#B3122E" : "#2A1D24", style: first ? TextStyle.outline.rawValue : TextStyle.plain.rawValue
            ))
        }
        draft.design.layers.append(Layer(
            content: .text(Nengajo.zodiac(year).kanji),
            transform: LayerTransform(position: PirikuraCore.Point(x: 0.86, y: 0.07), scale: 1.4),
            color: "#B3122E", style: TextStyle.stamp.rawValue
        ))
        return draft
    }

    private func isZodiac(_ layer: Layer) -> Bool {
        if case let .text(text) = layer.content { return text.count == 1 && (0..<12).contains { Nengajo.zodiac(2020 + $0).kanji == text } }
        return false
    }
}
