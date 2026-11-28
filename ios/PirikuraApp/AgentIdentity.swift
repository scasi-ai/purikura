import AVFoundation
import Observation
import PirikuraCore
import SwiftUI

/// The user's own editing agent: name, avatar and personality. Kept on this phone only.
@MainActor
@Observable
final class AgentIdentity {
    enum Tone: String, CaseIterable, Identifiable { case cheerful, calm, playful, concise; var id: String { rawValue } }
    enum Detail: String, CaseIterable, Identifiable { case short, detailed; var id: String { rawValue } }
    enum Initiative: String, CaseIterable, Identifiable { case asks, suggests; var id: String { rawValue } }
    enum ReplyLanguage: String, CaseIterable, Identifiable { case automatic, en, ja, ko; var id: String { rawValue } }

    static let shared = AgentIdentity()
    static let avatars = ["✦", "🐱", "🐰", "🌸", "🍡", "🦊", "🐼", "🌙"]

    var name: String { didSet { save() } }
    var avatar: String { didSet { save() } }
    var tone: Tone { didSet { save() } }
    var detail: Detail { didSet { save() } }
    var initiative: Initiative { didSet { save() } }
    var replyLanguage: ReplyLanguage { didSet { save() } }
    var speaksReplies: Bool { didSet { save() } }

    private let defaults: UserDefaults
    @ObservationIgnored private let voice = AVSpeechSynthesizer()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        name = defaults.string(forKey: "agent.name") ?? ""
        avatar = defaults.string(forKey: "agent.avatar") ?? "✦"
        tone = defaults.string(forKey: "agent.tone").flatMap(Tone.init(rawValue:)) ?? .cheerful
        detail = defaults.string(forKey: "agent.detail").flatMap(Detail.init(rawValue:)) ?? .short
        initiative = defaults.string(forKey: "agent.initiative").flatMap(Initiative.init(rawValue:)) ?? .suggests
        replyLanguage = defaults.string(forKey: "agent.replyLanguage").flatMap(ReplyLanguage.init(rawValue:)) ?? .automatic
        speaksReplies = defaults.bool(forKey: "agent.speaks")
    }

    /// "Ask Pirikura" until the user names their agent, then "Ask <name>".
    var title: Text {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Text("agent.title") : Text("agent.askNamed \(trimmed)")
    }

    var locale: Locale {
        switch replyLanguage {
        case .automatic: .current
        case .en: Locale(identifier: "en")
        case .ja: Locale(identifier: "ja")
        case .ko: Locale(identifier: "ko")
        }
    }

    func reset() {
        name = ""
        avatar = "✦"
        tone = .cheerful
        detail = .short
        initiative = .suggests
        replyLanguage = .automatic
        speaksReplies = false
    }

    func speak(_ text: String) {
        guard speaksReplies else { return }
        voice.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: locale.language.languageCode?.identifier)
        voice.speak(utterance)
    }

    func stopSpeaking() { voice.stopSpeaking(at: .immediate) }

    private func save() {
        defaults.set(String(name.prefix(24)), forKey: "agent.name")
        defaults.set(avatar, forKey: "agent.avatar")
        defaults.set(tone.rawValue, forKey: "agent.tone")
        defaults.set(detail.rawValue, forKey: "agent.detail")
        defaults.set(initiative.rawValue, forKey: "agent.initiative")
        defaults.set(replyLanguage.rawValue, forKey: "agent.replyLanguage")
        defaults.set(speaksReplies, forKey: "agent.speaks")
    }

    private var bundle: Bundle {
        guard replyLanguage != .automatic, let path = Bundle.main.path(forResource: replyLanguage.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }

    /// A localized string in the agent's reply language.
    func say(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: bundle, locale: locale)
    }

    /// The opening line of a reply, in the agent's tone.
    func intro() -> String {
        switch tone {
        case .cheerful: say("agent.intro.cheerful")
        case .calm: say("agent.intro.calm")
        case .playful: say("agent.intro.playful")
        case .concise: say("agent.intro.concise")
        }
    }

    /// One plain line per change, so people see exactly what will happen before applying.
    func describe(_ operation: EditorOperation, project: Project) -> String {
        func lookName(_ look: Look) -> String { say(String.LocalizationValue("look." + look.rawValue)) }
        switch operation {
        case let .setLook(look, slot):
            if let slot { return say("agent.plan.lookFrame \(lookName(look)) \(slot + 1)") }
            return say("agent.plan.look \(lookName(look))")
        case let .putCaption(text): return say("agent.plan.caption \(text)")
        case let .editCaption(_, text): return say("agent.plan.editCaption \(text)")
        case let .setTheme(theme): return say("agent.plan.theme \(say(String.LocalizationValue("theme." + theme.rawValue)))")
        case let .retouch(amount): return amount > 0 ? say("agent.plan.retouch") : say("agent.plan.retouchOff")
        case .move: return say("agent.plan.move")
        case let .scale(_, value): return say("agent.plan.scale \(Int((value * 100).rounded()))")
        case let .rotate(_, degrees): return say("agent.plan.rotate \(Int(degrees.rounded()))")
        case let .reorder(_, z): return z > 0 ? say("agent.plan.forward") : say("agent.plan.backward")
        case let .restyle(_, style): return say("agent.plan.restyle \(say(String.LocalizationValue("style." + style.rawValue)))")
        case .replaceAsset: return say("agent.plan.restyleDone")
        case let .mute(slot): return say("agent.plan.mute \(slot + 1)")
        case let .unmute(slot): return say("agent.plan.unmute \(slot + 1)")
        case let .trim(slot, seconds):
            if let seconds { return say("agent.plan.trim \(slot + 1) \(seconds.formatted(.number.precision(.fractionLength(1))))") }
            return say("agent.plan.untrim \(slot + 1)")
        case .compare: return say("agent.plan.compare")
        case .undo: return say("agent.plan.undo")
        case .redo: return say("agent.plan.redo")
        }
    }
}

/// Name the agent, pick its avatar and set its personality.
struct AgentProfileView: View {
    @Bindable var identity: AgentIdentity
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Text(verbatim: identity.avatar).font(.system(size: 40))
                            .frame(width: 64, height: 64)
                            .modifier(StudioPanel(cornerRadius: 999))
                            .accessibilityHidden(true)
                        identity.title.font(.title3.weight(.bold))
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField("agent.namePlaceholder", text: $identity.name)
                        .textInputAutocapitalization(.words)
                } header: { Text("agent.name") } footer: { Text("agent.nameFooter") }
                Section("agent.avatar") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                        ForEach(AgentIdentity.avatars, id: \.self) { glyph in
                            Button { identity.avatar = glyph } label: {
                                Text(verbatim: glyph).font(.title)
                                    .frame(width: 52, height: 52)
                                    .modifier(StudioPanel(cornerRadius: 999, tint: identity.avatar == glyph ? Color.pirikuraFill.opacity(0.35) : nil, interactive: true))
                                    .overlay(Circle().strokeBorder(identity.avatar == glyph ? Color.pirikuraAccent : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(identity.avatar == glyph ? .isSelected : [])
                        }
                    }
                }
                Section {
                    Picker("agent.tone", selection: $identity.tone) {
                        ForEach(AgentIdentity.Tone.allCases) { Text(LocalizedStringKey("agent.tone." + $0.rawValue)).tag($0) }
                    }
                    Picker("agent.detail", selection: $identity.detail) {
                        ForEach(AgentIdentity.Detail.allCases) { Text(LocalizedStringKey("agent.detail." + $0.rawValue)).tag($0) }
                    }
                    Picker("agent.initiative", selection: $identity.initiative) {
                        ForEach(AgentIdentity.Initiative.allCases) { Text(LocalizedStringKey("agent.initiative." + $0.rawValue)).tag($0) }
                    }
                    Picker("agent.replyLanguage", selection: $identity.replyLanguage) {
                        ForEach(AgentIdentity.ReplyLanguage.allCases) { Text(LocalizedStringKey("agent.replyLanguage." + $0.rawValue)).tag($0) }
                    }
                    Toggle("agent.speaks", isOn: $identity.speaksReplies)
                } header: { Text("agent.personality") } footer: { Text("agent.personalityFooter") }
                Section {
                    Button("agent.reset", role: .destructive) { identity.reset() }
                }
            }
            .navigationTitle("agent.yourAgent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("common.done") { dismiss() } }
        }
    }
}
