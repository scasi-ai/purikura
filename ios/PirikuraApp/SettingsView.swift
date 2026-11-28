import PirikuraCore
import SwiftUI

/// First-run welcome: what Pirikura promises, and the app language, before choosing a name.
struct WelcomeView: View {
    let next: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Spacer(minLength: 30)
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Pirikura").font(.system(.largeTitle, design: .rounded, weight: .heavy))
                Text("welcome.lead").font(.title3)
                VStack(alignment: .leading, spacing: 16) {
                    promise("wifi.slash", "welcome.offline")
                    promise("lock", "welcome.private")
                    promise("person.crop.circle.badge.xmark", "welcome.noAccount")
                    promise("person.2", "welcome.together")
                }
                .padding(18)
                .modifier(StudioPanel(cornerRadius: 22))
                VStack(alignment: .leading, spacing: 6) {
                    Text("welcome.language").font(.headline)
                    Text("welcome.languageHint").font(.subheadline).foregroundStyle(.secondary)
                    Button("welcome.changeLanguage") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                Button(action: next) { Text("welcome.start").frame(maxWidth: .infinity) }
                    .buttonStyle(.pirikuraGlassProminent)
                    .controlSize(.large)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private func promise(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(.tint).frame(width: 28) }
    }
}

/// One place for language, privacy, storage, accessibility and capture defaults.
struct SettingsView: View {
    let booth: BoothModel
    let profile: ProfileModel
    let editProfile: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("forcePlainStudio") private var forcePlain = false
    @AppStorage("countdownHaptics") private var haptic = false
    @AppStorage("mirrorFrontShots") private var mirror = false
    @AppStorage("leadingControls") private var leading = false
    @State private var confirmClean = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(action: editProfile) {
                        LabeledContent("profile.title") {
                            Text(profile.saved.map { "@" + $0.profile.handle } ?? "")
                        }
                    }
                }
                Section {
                    LabeledContent("settings.language") { Text(Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "") }
                    Button("welcome.changeLanguage") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } header: { Text("settings.language") } footer: { Text("welcome.languageHint") }
                Section {
                    Picker("camera.timer", selection: Binding(get: { booth.countdownSeconds }, set: { booth.countdownSeconds = $0 })) {
                        ForEach([3, 5, 10], id: \.self) { Text("camera.seconds \($0)").tag($0) }
                    }
                    Toggle("camera.quiet", isOn: Binding(get: { booth.quiet }, set: { booth.quiet = $0 }))
                    Toggle("camera.haptics", isOn: $haptic)
                    Toggle("camera.prompts", isOn: Binding(get: { booth.prompts }, set: { booth.prompts = $0 }))
                    Toggle("camera.mirror", isOn: $mirror)
                    Toggle("camera.leading", isOn: $leading)
                } header: { Text("camera.settings") }
                Section {
                    Toggle("settings.plainSurfaces", isOn: $forcePlain)
                } header: { Text("settings.accessibility") } footer: { Text("settings.plainFooter") }
                Section {
                    LabeledContent("album.storage") { Text(booth.storageBytes, format: .byteCount(style: .file)) }
                    Button("album.clean") { confirmClean = true }
                } header: { Text("settings.storage") }
                Section {
                    Label("settings.privacyLocal", systemImage: "iphone")
                    Label("settings.privacyRooms", systemImage: "person.2")
                    Label("settings.privacyNoTraining", systemImage: "hand.raised")
                } header: { Text("settings.privacy") }
                Section {
                    LabeledContent("settings.version") {
                        Text(verbatim: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                    }
                }
            }
            .navigationTitle("settings.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("common.done") { dismiss() } }
            .confirmationDialog("album.clean", isPresented: $confirmClean, titleVisibility: .visible) {
                Button("album.clean") { Task { await booth.cleanClosedDrafts() } }
            } message: { Text("settings.cleanMessage") }
            .task { await booth.refresh() }
        }
    }
}
