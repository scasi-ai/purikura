import PhotosUI
import PirikuraCore
import SwiftUI

/// First-run profile: avatar, display name and a unique name tied to this phone, then an optional recovery code.
/// Also used later to edit the profile (with `editing: true`).
struct ProfileSetupView: View {
    /// Read straight from Settings: this screen is shown outside the themed root (first run), and themes itself.
    @AppStorage("pk.theme") private var themeRaw = ThemePack.kawaii.rawValue
    private var theme: ThemePack { ThemePack(rawValue: themeRaw) ?? .kawaii }
    @Bindable var model: ProfileModel
    var editing = false
    let onDone: () -> Void

    @State private var step = Step.profile
    @State private var photoItem: PhotosPickerItem?
    @State private var showRecover = false
    @State private var showCamera = false
    @FocusState private var focus: Field?

    private enum Step { case profile, recovery }
    private enum Field { case name, handle }

    var body: some View {
        content
            // First launch offline (boards 3·9): the @username needs one connection.
            .alert("pk.offline.title", isPresented: Binding(get: { !editing && model.status == .offline }, set: { _ in })) {
                Button("pk.offline.retry") { model.handleChanged() }
            } message: { Text("pk.offline.body") }
            // The purikura look (parity audit): the chosen theme over the whole screen, Pino, rows on panels.
            .themedFromSettings()
    }

    private var content: some View {
        NavigationStack { Group {
            Group {
                switch step {
                case .profile: profileForm
                case .recovery: recoveryStep
                }
            }
            .navigationTitle(step == .profile ? Text("profile.title") : Text("profile.recoveryTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step == .recovery {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("common.done", action: onDone).buttonStyle(.pkPrimary)
                    }
                }
                if editing, step == .profile {
                    ToolbarItem(placement: .cancellationAction) { Button("profile.cancel", action: onDone) }
                }
            }
            .alert(Text(model.notice ?? "profile.saveFailed"), isPresented: Binding(
                get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }
            )) {}
            .sheet(isPresented: $showRecover) { Group { RecoverNameView(model: model) { showRecover = false; onDone() } }.pkSheet(theme) }
        }.pkBackdrop() }
        .interactiveDismissDisabled(!editing)
    }

    /// Boards "Claim your @username": Pino over a centred title, then one glass panel with the @username field (its
    /// status in words on the right), the rules, the name field and the avatar row; the claim button and the
    /// no-email note sit at the bottom (kept above the keyboard).
    private var profileForm: some View {
        ScrollView {
            VStack(spacing: PKSpace.l) {
                VStack(spacing: PKSpace.xs) {
                    Pino(pose: editing ? .peace : .wave, size: 90)
                    Text(LocalizedStringKey(editing ? "pk.claim.editTitle" : "pk.claim.title"))
                        .pkFont(.title).multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    if !editing { Text("pk.claim.subtitle").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center) }
                    if !editing { Text("profile.step \(2) \(3)").pkFont(.label).pkSecondaryInk() }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: PKSpace.s) {
                    PKSectionLabel("profile.handle")
                    HStack(spacing: PKSpace.xs) {
                        Text(verbatim: "@").pkSecondaryInk()
                        TextField("profile.handlePlaceholder", text: $model.handle)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .textContentType(.username)
                            .focused($focus, equals: .handle)
                            .submitLabel(.next)
                            .onSubmit { focus = .name }
                        statusBadge
                    }
                    .pkField()
                    Text(handleFooter).pkFont(.caption).pkSecondaryInk().fixedSize(horizontal: false, vertical: true)
                    if case let .taken(suggestions) = model.status, !suggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: PKSpace.xs) {
                                ForEach(suggestions, id: \.self) { suggestion in
                                    Button("@" + suggestion) { model.useSuggestion(suggestion) }.buttonStyle(PKChipStyle(selected: false))
                                }
                            }
                        }
                    }

                    PKSectionLabel("profile.name")
                    TextField("profile.namePlaceholder", text: $model.displayName)
                        .textContentType(.nickname)
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
                        .pkField()
                    Text("profile.nameFooter").pkFont(.caption).pkSecondaryInk().fixedSize(horizontal: false, vertical: true)

                    // Board: the avatar choices in one row.
                    HStack(spacing: PKSpace.xs) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button { showCamera = true } label: {
                                avatarChoice(selected: false) { Image(systemName: "camera").foregroundStyle(.tint) }
                            }
                            .accessibilityLabel(Text("profile.avatarCamera"))
                        }
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            avatarChoice(selected: model.avatar.kind == .photo) {
                                if let photo = model.photo { Image(uiImage: photo).resizable().scaledToFill() }
                                else { Image(systemName: "photo").foregroundStyle(.tint) }
                            }
                        }
                        .accessibilityLabel(Text("profile.avatarPhoto"))
                        ForEach(ProfileModel.stickers, id: \.self) { sticker in
                            Button { model.avatar = ProfileAvatar(kind: .sticker, value: sticker) } label: {
                                avatarChoice(selected: model.avatar == ProfileAvatar(kind: .sticker, value: sticker)) {
                                    Text(ProfileModel.glyphs[sticker] ?? "★").pkFont(.headline).foregroundStyle(.tint)
                                }
                            }
                            .accessibilityLabel(Text("profile.avatarSticker"))
                        }
                        Button { model.avatar = ProfileAvatar(kind: .letter) } label: {
                            avatarChoice(selected: model.avatar.kind == .letter) {
                                Text(initial).pkFont(.headline).foregroundStyle(.white)
                            }
                        }
                        .accessibilityLabel(Text("profile.avatarLetter"))
                        Spacer(minLength: 0)
                    }
                    .buttonStyle(.plain)

                    Toggle(isOn: $model.findable) { Text("profile.findable").pkFont(.bodyStrong) }
                        .padding(.top, PKSpace.xxs)
                }
                .pkPanel()

                if !editing { Button("profile.haveName") { showRecover = true }.buttonStyle(.pkQuiet) }
            }
            .padding(.horizontal, PKSpace.m).padding(.top, PKSpace.s).padding(.bottom, PKSpace.m)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: PKSpace.xs) {
                Button { Task { await next() } } label: { Text("profile.next").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .disabled(!model.canContinue || model.busy)
                Label("profile.privacy", glyph: "🔒")
                    .pkFont(.caption).pkSecondaryInk()
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.xs).padding(.top, PKSpace.xs)
            .frame(maxWidth: 560)
        }
        .onChange(of: model.handle) { model.handleChanged() }
        .fullScreenCover(isPresented: $showCamera) { Group {
            AvatarCamera { data in
                showCamera = false
                if let data { model.choosePhoto(data) }
            }
            .ignoresSafeArea()
        }.pkSheet(theme) }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { if let data = try? await item.loadTransferable(type: Data.self) { model.choosePhoto(data) } }
        }
        .onAppear { if !editing { focus = .handle } }
    }

    /// Boards "Recovery code": the title top-left, then one glass panel with the code large and centred, what it's
    /// for, and Copy beside Save (board row2, 1 : 1.3). Done in the bar is the board's "I've saved it".
    private var recoveryStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PKSpace.m) {
                VStack(alignment: .leading, spacing: PKSpace.xxs) {
                    Text("pk.claim.recoveryTitle").pkFont(.title).accessibilityAddTraits(.isHeader)
                    if !editing { Text("profile.step \(3) \(3)").pkFont(.label).pkSecondaryInk() }
                }
                .padding(.trailing, 64)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topTrailing) { Pino(pose: .heart, size: 56) } // Owner rule: Pino on every screen.
                HStack(spacing: PKSpace.m) {
                    avatarPreview.frame(width: 64, height: 64)
                    VStack(alignment: .leading) {
                        Text(model.displayName).pkFont(.headline)
                        Text(verbatim: "@" + (Handle.normalize(model.handle) ?? model.handle)).pkFont(.caption).pkSecondaryInk()
                    }
                    Spacer(minLength: 0)
                }
                VStack(spacing: PKSpace.s) {
                    if let code = model.recoveryCode {
                        Text(code)
                            .font(PKType.code(.title3))
                            .textSelection(.enabled)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(Text(code.map { String($0) }.joined(separator: " ")))
                        Text("profile.recoveryExplain").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        PKSplitRow {
                            Button { UIPasteboard.general.string = code } label: {
                                Label("profile.copyCode", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.pkSecondary)
                            ShareLink(item: code) { Label("profile.saveCode", glyph: "⇪").frame(maxWidth: .infinity) }
                                .buttonStyle(.pkPrimary)
                        }
                    } else {
                        Text("profile.recoveryExplain").pkFont(.body).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        if model.saved?.claimed == false {
                            Text("profile.recoveryLater").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center)
                        } else {
                            Button { Task { await model.makeRecoveryCode() } } label: { Text("profile.makeCode").frame(maxWidth: .infinity) }
                                .buttonStyle(.pkPrimary)
                                .disabled(model.busy)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .pkPanel()
                Text("profile.recoveryFooter").pkFont(.caption).pkSecondaryInk().fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    private var avatarPreview: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [.white, Color(red: 0.96, green: 0.86, blue: 0.89)], startPoint: .top, endPoint: .bottom))
            switch model.avatar.kind {
            case .photo:
                if let photo = model.photo { Image(uiImage: photo).resizable().scaledToFill() }
            case .sticker:
                Text(ProfileModel.glyphs[model.avatar.value] ?? "★").font(.system(size: 44)).foregroundStyle(.tint)
            case .letter:
                Circle().fill(Color.pirikuraFill)
                Text(initial).font(.system(size: 40, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            }
        }
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.tint, lineWidth: 3))
        .accessibilityHidden(true)
    }

    private func avatarChoice<Content: View>(selected: Bool, @ViewBuilder content: () -> Content) -> some View {
        ZStack { Circle().fill(theme.chipSoft); content() }
            .frame(width: 44, height: 44)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.clear), lineWidth: 2.5))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var initial: String {
        String(model.displayName.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased().ifEmpty("P")
    }

    @ViewBuilder private var statusBadge: some View {
        switch model.status {
        case .empty: EmptyView()
        case .checking: ProgressView().accessibilityLabel(Text("profile.checking"))
        // Board: the status in words beside its mark ("✓ free", "✕ taken"), not a bare icon.
        case .available: Label("profile.available", glyph: "✓").pkFont(.label).lineLimit(1).fixedSize().foregroundStyle(theme.pop)
        case .offline: Label("profile.offline", glyph: "☁︎").pkFont(.label).lineLimit(1).fixedSize().foregroundStyle(theme.ink2)
        case .taken, .invalid, .reserved: Label("profile.unavailable", glyph: "✕").pkFont(.label).lineLimit(1).fixedSize().foregroundStyle(theme.danger)
        }
    }

    private var handleFooter: LocalizedStringKey {
        switch model.status {
        case .taken: "profile.taken"
        case .invalid: "profile.rules"
        case .reserved: "profile.reserved"
        case .offline: "profile.offlineFooter"
        default: "profile.handleFooter"
        }
    }

    private func next() async {
        guard await model.save() else { return }
        if editing { onDone() } else { step = .recovery }
    }
}

/// Moves an existing unique name to this phone with its recovery code.
private struct RecoverNameView: View {
    @Bindable var model: ProfileModel
    let onRecovered: () -> Void
    @State private var handle = ""
    @State private var code = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { Group {
            // Board "Claim your @username" panel: fields on one glass panel, the note under them.
            ScrollView {
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    TextField("profile.handlePlaceholder", text: $handle)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .pkField()
                    TextField("profile.codePlaceholder", text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(PKType.code(.body))
                        .pkField()
                    Text("profile.recoverFooter").pkFont(.caption).pkSecondaryInk().fixedSize(horizontal: false, vertical: true)
                }
                .pkPanel()
                .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
            }
            .navigationTitle("profile.haveName")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("profile.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("profile.recover") { Task { if await model.recover(handle: handle, code: code) { onRecovered() } } }
                        .disabled(handle.isEmpty || code.count < 16 || model.busy)
                }
            }
        }.pkBackdrop() }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

/// The front camera for a profile photo. The photo stays on this phone.
private struct AvatarCamera: UIViewControllerRepresentable {
    let done: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraDevice = .front
        picker.allowsEditing = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage
            done(image?.jpegData(compressionQuality: 0.9))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
