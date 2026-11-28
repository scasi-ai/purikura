import PirikuraCore
import SwiftUI

/// Private circles: the feed of strips shared with a small group, likes and comments.
@MainActor
@Observable
final class CirclesModel {
    static let shared = CirclesModel()

    private(set) var circles: [PrivateCircle] = []
    private(set) var feeds: [String: [CirclePost]] = [:]
    private(set) var images: [String: UIImage] = [:]
    private(set) var loading = false
    var notice: LocalizedStringKey?
    @ObservationIgnored var profile: ProfileModel?
    private let client = CirclesClient(origin: PirikuraEndpoint.origin)

    var hasName: Bool { profile?.saved?.claimed == true }

    private func credential() async throws -> DeviceCredential {
        guard let profile, hasName else { throw ProfileFailure(status: 403, code: "profile_required") }
        return try await profile.deviceCredential()
    }

    private func run<T>(_ work: () async throws -> T) async -> T? {
        loading = true
        defer { loading = false }
        do { return try await work() } catch let failure as ProfileFailure {
            notice = switch failure.code {
            case "invite_unavailable", "circle_invite_unavailable": "circles.inviteUnavailable"
            case "circle_posts_from_rooms_only": "circles.postsFromRooms"
            case "circle_owner_required": "circles.ownerOnly"
            case "circle_full": "circles.full"
            case "profile_required": "circles.needName"
            case "comments_closed", "circle_comments_disabled": "circles.commentsClosed"
            default: "circles.failed"
            }
        } catch { notice = "circles.offline" }
        return nil
    }

    func refresh() async {
        guard hasName else { circles = []; return }
        guard let list = await run({ try await client.circles(credential()) }) else { return }
        circles = list
        // Member counts come from each circle's detail.
        for circle in list {
            if let detailed = try? await client.detail(circle, credential: credential()),
               let index = circles.firstIndex(where: { $0.id == circle.id }) { circles[index] = detailed }
        }
    }

    func create(_ name: String) async {
        if let circle = await run({ try await client.create(name: name, credential: credential()) }) { circles.append(circle) }
    }

    func join(_ code: String) async {
        if let circle = await run({ try await client.join(code: code, credential: credential()) }) {
            circles.removeAll { $0.id == circle.id }
            circles.append(circle)
        }
    }

    func invite(_ circle: PrivateCircle) async -> CircleInvite? {
        await run { try await client.invite(circle.id, credential: credential()) }
    }

    func leave(_ circle: PrivateCircle) async {
        if await run({ try await client.leave(circle, credential: credential()) }) != nil {
            circles.removeAll { $0.id == circle.id }
            feeds[circle.id] = nil
        }
    }

    func loadFeed(_ circle: PrivateCircle) async {
        if let posts = await run({ try await client.feed(circle.id, credential: credential()) }) { feeds[circle.id] = posts }
    }

    func image(for post: CirclePost) async -> UIImage? {
        if let cached = images[post.id] { return cached }
        guard let data = try? await client.image(post, credential: credential()), let image = UIImage(data: data) else { return nil }
        images[post.id] = image
        return image
    }

    func toggleLike(_ post: CirclePost) async {
        if let updated = await run({ try await client.like(post, !post.liked, credential: credential()) }) { replace(updated) }
    }

    func delete(_ post: CirclePost) async {
        if await run({ try await client.deletePost(post, credential: credential()) }) != nil {
            feeds[post.circle]?.removeAll { $0.id == post.id }
        }
    }

    func comments(_ post: CirclePost) async -> [CircleComment] {
        await run { try await client.comments(post, credential: credential()) } ?? []
    }

    func comment(_ text: String, on post: CirclePost, replyingTo parent: String?) async -> Bool {
        await run({ try await client.comment(text, on: post, replyingTo: parent, credential: credential()) }) != nil
    }

    func deleteComment(_ comment: CircleComment, on post: CirclePost) async {
        _ = await run { try await client.deleteComment(comment, on: post, credential: credential()) }
    }

    func post(_ jpeg: Data, to circle: PrivateCircle, options: CirclePostOptions) async -> Bool {
        guard let post = await run({ try await client.post(jpeg, to: circle.id, options: options, credential: credential()) }) else { return false }
        feeds[circle.id, default: []].insert(post, at: 0)
        return true
    }

    private func replace(_ post: CirclePost) {
        guard var feed = feeds[post.circle], let index = feed.firstIndex(where: { $0.id == post.id }) else { return }
        feed[index] = post
        feeds[post.circle] = feed
    }
}

/// A profile's avatar: sticker glyph or initial. Photos stay on their owner's phone, so others see the initial.
struct PersonAvatar: View {
    let person: CirclePerson
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            Circle().fill(.tint.opacity(0.16))
            if person.avatar.kind == .sticker, let glyph = ProfileModel.glyphs[person.avatar.value] {
                Text(verbatim: glyph).font(.system(size: size * 0.5)).foregroundStyle(.tint)
            } else {
                Text(verbatim: String(person.displayName.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .heavy, design: .rounded)).foregroundStyle(.tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The Circles section on the Together tab.
struct CirclesSection: View {
    @State private var model = CirclesModel.shared
    @State private var newName = ""
    @State private var code = ""
    @State private var creating = false
    @State private var joining = false
    let editProfile: () -> Void

    var body: some View {
        Section {
            if !model.hasName {
                Button(action: editProfile) { Label("circles.needName", systemImage: "person.crop.circle.badge.plus") }
            } else {
                if model.circles.isEmpty { Text("circles.empty").foregroundStyle(.secondary) }
                ForEach(model.circles) { circle in
                    NavigationLink { CircleFeedView(circle: circle) } label: {
                        HStack {
                            Image(systemName: "circle.hexagongrid.fill").foregroundStyle(.tint)
                            VStack(alignment: .leading) {
                                Text(verbatim: circle.name)
                                if let members = circle.members { Text("circles.memberCount \(members)").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                Button { creating = true } label: { Label("circles.new", systemImage: "plus.circle") }
                Button { joining = true } label: { Label("circles.joinWithCode", systemImage: "ticket") }
            }
            if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("circles.title") } footer: { Text("circles.footer") }
        .task { await model.refresh() }
        .alert("circles.new", isPresented: $creating) {
            TextField("circles.namePlaceholder", text: $newName)
            Button("circles.create") { let name = newName; newName = ""; Task { await model.create(name) } }
            Button("profile.cancel", role: .cancel) { newName = "" }
        }
        .alert("circles.joinWithCode", isPresented: $joining) {
            TextField("circles.codePlaceholder", text: $code).textInputAutocapitalization(.characters)
            Button("circles.join") { let value = code; code = ""; Task { await model.join(value) } }
            Button("profile.cancel", role: .cancel) { code = "" }
        }
    }
}

/// One circle's feed: newest first, like, comment, and posts that disappear on schedule.
struct CircleFeedView: View {
    let circle: PrivateCircle
    @State private var model = CirclesModel.shared
    @State private var invite: CircleInvite?
    @State private var commenting: CirclePost?
    @State private var confirmLeave = false
    @Environment(\.dismiss) private var dismiss

    private var posts: [CirclePost] { model.feeds[circle.id] ?? [] }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 22) {
                if posts.isEmpty && !model.loading {
                    ContentUnavailableView("circles.noPosts", systemImage: "photo.stack", description: Text("circles.noPostsHint"))
                        .padding(.top, 40)
                }
                ForEach(posts) { post in
                    PostCard(post: post, circle: circle) { commenting = post }
                }
            }
            .padding(.vertical)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(Text(verbatim: circle.name))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadFeed(circle) }
        .task { await model.loadFeed(circle) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if circle.owner {
                        Button { Task { invite = await model.invite(circle) } } label: { Label("circles.invite", systemImage: "person.badge.plus") }
                    }
                    Button(role: .destructive) { confirmLeave = true } label: {
                        Label(circle.owner ? "circles.close" : "circles.leave", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel(Text("menu.more"))
            }
        }
        .sheet(item: $commenting) { post in CommentsSheet(post: post) }
        .sheet(isPresented: Binding(get: { invite != nil }, set: { if !$0 { invite = nil } })) {
            if let invite {
                NavigationStack {
                    VStack(spacing: 16) {
                        Text("circles.inviteBody").multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Text(verbatim: invite.code).font(.system(.body, design: .monospaced).weight(.semibold)).textSelection(.enabled)
                            .multilineTextAlignment(.center).padding(.horizontal)
                        ShareLink(item: String(localized: "circles.inviteShare \(circle.name) \(invite.code)")) {
                            Label("room.shareInvite", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.pirikuraGlassProminent)
                        Text("circles.inviteExpires").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .navigationTitle("circles.invite")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("common.done") { self.invite = nil } }
                }
                .presentationDetents([.medium])
            }
        }
        .confirmationDialog(circle.owner ? "circles.close" : "circles.leave", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button(circle.owner ? "circles.close" : "circles.leave", role: .destructive) {
                Task { await model.leave(circle); dismiss() }
            }
        } message: { Text(circle.owner ? "circles.closeMessage" : "circles.leaveMessage") }
    }
}

private struct PostCard: View {
    let post: CirclePost
    let circle: PrivateCircle
    let openComments: () -> Void
    @State private var model = CirclesModel.shared
    @State private var image: UIImage?
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                PersonAvatar(person: post.author)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: post.author.displayName).font(.subheadline.weight(.semibold))
                    if let handle = post.author.handle { Text(verbatim: "@" + handle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text("circles.disappears \(Text(Date(timeIntervalSince1970: Double(post.expires)), style: .relative))")
                    .font(.caption2).foregroundStyle(.secondary)
                if post.mine || circle.owner {
                    Menu {
                        Button("album.delete", role: .destructive) { confirmDelete = true }
                    } label: { Image(systemName: "ellipsis").padding(6) }
                    .accessibilityLabel(Text("menu.more"))
                }
            }
            .padding(.horizontal)
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Rectangle().fill(Color(uiColor: .secondarySystemBackground)).aspectRatio(0.6, contentMode: .fit)
                        .overlay(ProgressView())
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Text("circles.postBy \(post.author.displayName)"))
            .contextMenu {
                if post.allowSaving, let image {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(Text("circles.post"), image: Image(uiImage: image))) {
                        Label("output.photos", systemImage: "square.and.arrow.down")
                    }
                }
            }
            HStack(spacing: 18) {
                Button { Task { await model.toggleLike(post) } } label: {
                    Label { Text(post.likes, format: .number) } icon: {
                        Image(systemName: post.liked ? "heart.fill" : "heart").foregroundStyle(post.liked ? Color.pink : Color.primary)
                    }
                }
                .accessibilityLabel(Text(post.liked ? "circles.unlike" : "circles.like"))
                .accessibilityValue(Text(post.likes, format: .number))
                Button(action: openComments) {
                    Label { Text(post.comments, format: .number) } icon: { Image(systemName: "bubble.right") }
                }
                .disabled(!post.allowComments && post.comments == 0)
                .accessibilityLabel(Text("circles.comments"))
                Spacer()
            }
            .buttonStyle(.plain)
            .font(.subheadline)
            .padding(.horizontal)
            if !post.caption.isEmpty { Text(verbatim: post.caption).padding(.horizontal) }
        }
        .task(id: post.id) { image = await model.image(for: post) }
        .confirmationDialog("album.delete", isPresented: $confirmDelete) {
            Button("album.delete", role: .destructive) { Task { await model.delete(post) } }
        }
    }
}

private struct CommentsSheet: View {
    let post: CirclePost
    @State private var model = CirclesModel.shared
    @State private var comments: [CircleComment] = []
    @State private var text = ""
    @State private var replyTo: CircleComment?
    @Environment(\.dismiss) private var dismiss
    private static let reactions = ["♥", "✨", "😂", "😍", "👏"]

    var body: some View {
        NavigationStack {
            List {
                if comments.isEmpty { Text("circles.noComments").foregroundStyle(.secondary) }
                ForEach(comments.filter { $0.parent == nil }) { comment in
                    row(comment)
                    ForEach(comments.filter { $0.parent == comment.id }) { reply in row(reply).padding(.leading, 28) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if post.allowComments {
                    VStack(spacing: 8) {
                        HStack {
                            ForEach(Self.reactions, id: \.self) { reaction in
                                Button(reaction) { send(reaction) }.buttonStyle(.pirikuraGlass)
                            }
                        }
                        if let replyTo {
                            HStack {
                                Text("circles.replyingTo \(replyTo.author.displayName)").font(.caption)
                                Button("profile.cancel") { self.replyTo = nil }.font(.caption)
                            }
                        }
                        HStack {
                            TextField("circles.commentPlaceholder", text: $text, axis: .vertical).textFieldStyle(.roundedBorder)
                            Button("circles.send") { send(text) }
                                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding()
                    .background(.bar)
                } else {
                    Text("circles.commentsClosed").font(.footnote).padding().frame(maxWidth: .infinity).background(.bar)
                }
            }
            .navigationTitle("circles.comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("common.done") { dismiss() } }
            .task { comments = await model.comments(post) }
        }
    }

    private func row(_ comment: CircleComment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            PersonAvatar(person: comment.author, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: comment.author.displayName).font(.caption.weight(.semibold))
                Text(verbatim: comment.text)
                if comment.parent == nil && post.allowComments {
                    Button("circles.reply") { replyTo = comment }.font(.caption).buttonStyle(.borderless)
                }
            }
        }
        .swipeActions {
            if comment.mine {
                Button("album.delete", role: .destructive) {
                    Task { await model.deleteComment(comment, on: post); comments = await model.comments(post) }
                }
            }
        }
    }

    private func send(_ value: String) {
        let parent = replyTo?.id
        Task {
            if await model.comment(value, on: post, replyingTo: parent) {
                text = ""
                replyTo = nil
                comments = await model.comments(post)
            }
        }
    }
}

/// Post a finished strip to a circle: who sees it, how long it stays, and what people can do with it.
struct PostToCircleSheet: View {
    let jpeg: Data
    let preview: UIImage
    let madeTogether: Bool
    @State private var model = CirclesModel.shared
    @State private var circle: PrivateCircle?
    @State private var options: CirclePostOptions
    @State private var posted = false
    @Environment(\.dismiss) private var dismiss

    init(jpeg: Data, preview: UIImage, madeTogether: Bool) {
        self.jpeg = jpeg
        self.preview = preview
        self.madeTogether = madeTogether
        _options = State(initialValue: CirclePostOptions(everyoneApproved: !madeTogether))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 220).frame(maxWidth: .infinity)
                }
                if !model.hasName {
                    Section { Text("circles.needName") }
                } else if model.circles.isEmpty {
                    Section { Text("circles.emptyPost") }
                } else {
                    Section("circles.postTo") {
                        Picker("circles.postTo", selection: $circle) {
                            ForEach(model.circles) { Text(verbatim: $0.name).tag(Optional($0)) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    Section {
                        TextField("circles.captionPlaceholder", text: $options.caption, axis: .vertical)
                        Picker("circles.keepFor", selection: $options.days) {
                            Text("circles.days1").tag(1); Text("circles.days7").tag(7); Text("circles.days30").tag(30)
                        }
                        Toggle("circles.allowComments", isOn: $options.allowComments)
                        Toggle("circles.allowSaving", isOn: $options.allowSaving)
                    }
                    if madeTogether {
                        Section {
                            Toggle("circles.everyoneApproved", isOn: $options.everyoneApproved)
                        } footer: { Text("circles.everyoneApprovedFooter") }
                    }
                }
                if let notice = model.notice { Text(notice).foregroundStyle(.secondary) }
            }
            .navigationTitle("circles.postTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("profile.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(posted ? "circles.posted" : "circles.post") {
                        guard let circle else { return }
                        Task { if await model.post(jpeg, to: circle, options: options) { posted = true; dismiss() } }
                    }
                    .buttonStyle(.pirikuraGlassProminent)
                    .disabled(circle == nil || !options.everyoneApproved || model.loading || posted)
                }
            }
            .task {
                await model.refresh()
                if circle == nil { circle = model.circles.first }
            }
        }
    }
}
