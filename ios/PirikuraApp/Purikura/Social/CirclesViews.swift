import PirikuraCore
import SwiftUI

/// Your circles (boards "Your circles"): private, invite-only friend groups that double as the friends list. Each
/// shows its emoji, how many people, and what happened last. Join by link or code; there's no search.
struct CirclesView: View {
    let social: SocialModel
    let liveCode: String?
    /// A circle to open straight away (a post notification).
    var openCircle: String? = nil
    let close: () -> Void
    @Environment(\.themePack) private var theme
    @State private var joinCode = ""
    @State private var open: CircleInfo?
    @State private var making = false

    private var asked: [Approval] { social.approvals.filter { !$0.mine && $0.status == "pending" } }

    var body: some View {
        NavigationStack { Group {
            // Board "Your circles": the title top-left with "＋ New circle" as a pill on the right, then one glass row
            // per circle 8 px apart, and the no-search note under them.
            ScrollView {
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    if !asked.isEmpty {
                        PKSectionLabel("pk.circles.approvals")
                        ForEach(asked) { approval in ApprovalRow(social: social, approval: approval).pkPanel() }
                    }
                    ForEach(social.circles) { circle in
                        Button { open = circle } label: { CircleRow(social: social, circle: circle) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("circles.row")
                    }
                    if social.circles.isEmpty {
                        Button { making = true } label: { Label("pk.circles.makeFirst", glyph: "＋").frame(maxWidth: .infinity) }
                            .buttonStyle(PKButtonStyle(.secondary, radius: PKRadius.l))
                    }
                    Text("pk.circles.noSearch").pkFont(.caption).pkSecondaryInk()
                    VStack(alignment: .leading, spacing: PKSpace.xs) {
                        PKSectionLabel("pk.circles.join")
                        HStack(spacing: PKSpace.xs) {
                            TextField("pk.circles.code", text: $joinCode).textInputAutocapitalization(.characters)
                                .pkField()
                            Button("pk.join") { Task { await social.join(code: joinCode); joinCode = "" } }
                                .buttonStyle(.pkPrimary)
                                .disabled(joinCode.count < 8)
                        }
                    }
                    .pkPanel()
                    .padding(.top, PKSpace.xs)
                    if let problem = social.problem { Text(problem).pkFont(.caption) }
                }
                .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.l)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("pk.circles")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("pk.close", action: close) }
                ToolbarItem(placement: .primaryAction) {
                    Button { making = true } label: { Text("pk.circles.newButton") }
                        .buttonStyle(.pkSecondary)
                        .controlSize(.small)
                        .accessibilityIdentifier("circles.new")
                }
            }
            .task {
                await social.refresh()
                if open == nil, let openCircle { open = social.circles.first { $0.id == openCircle } }
                await social.loadActivity()
            }
            .sheet(item: $open) { circle in Group { CircleDetailView(social: social, circle: circle, liveCode: liveCode).themed(theme) }.pkSheet(theme) }
            .sheet(isPresented: $making) { Group { NewCircleSheet(social: social).themed(theme) }.pkSheet(theme) }
        }.pkBackdrop() }
    }
}

/// One circle in the list: emoji, name, people and the last thing that happened (boards "Your circles").
struct CircleRow: View {
    let social: SocialModel
    let circle: CircleInfo

    var body: some View {
        // Board: emoji, name over "N people · what happened", "›" on the right, on a padded glass row.
        HStack(spacing: PKSpace.s) {
            Text(verbatim: circle.emoji).font(.system(size: 30))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: circle.title).pkFont(.sectionTitle)
                subtitle.pkFont(.caption).pkSecondaryInk().lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(verbatim: "›").pkFont(.caption).pkSecondaryInk().accessibilityHidden(true)
        }
        .pkPanel()
        .accessibilityElement(children: .combine)
    }

    private var subtitle: Text {
        let people = Text("pk.circles.members \(circle.members)")
        if let turn = social.turn(for: circle) {
            return people + Text(verbatim: " · ") + Text("pk.circles.turnsIn \(turn.participants.count) \(circle.members)")
        }
        if let post = social.latestPost[circle.id] {
            let who = post.mine ? Text("pk.circles.youPosted") : Text("pk.circles.theyPosted \(post.author.displayName)")
            return people + Text(verbatim: " · ") + who
        }
        return people
    }
}

/// "＋ New circle": an emoji and a name. The emoji goes at the front of the name so members see it too.
struct NewCircleSheet: View {
    let social: SocialModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var name = ""
    @State private var emoji = CircleInfo.emojis[0]
    @State private var working = false

    var body: some View {
        NavigationStack { Group {
            VStack(alignment: .leading, spacing: PKSpace.m) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: PKSpace.xs) {
                        ForEach(CircleInfo.emojis, id: \.self) { e in
                            Button { emoji = e } label: {
                                Text(verbatim: e).font(.system(size: 28)).frame(width: 52, height: 52)
                                    .modifier(StudioPanel(cornerRadius: PKRadius.m, tint: emoji == e ? theme.pop.opacity(0.35) : nil))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: e))
                            .accessibilityAddTraits(emoji == e ? .isSelected : [])
                        }
                    }
                }
                TextField("pk.circles.name", text: $name)
                    .pkFont(.headline)
                    .pkField()
                Text("pk.circles.newNote").pkFont(.caption).pkSecondaryInk()
                Spacer(minLength: 0)
                Button {
                    Task {
                        working = true
                        await social.create(name: name, emoji: emoji)
                        working = false
                        if social.problem == nil { dismiss() }
                    }
                } label: { Text("pk.circles.create").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || working)
                    .accessibilityIdentifier("circles.create")
                if let problem = social.problem { Text(problem).pkFont(.caption) }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("pk.circles.new")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } } }
        }.pkBackdrop() }
        .presentationDetents([.medium, .large])
    }
}

struct CircleDetailView: View {
    let social: SocialModel
    let circle: CircleInfo
    let liveCode: String?
    @State private var members: [Card] = []
    @State private var invite: CircleInviteLink?
    @State private var rang = false
    @State private var person: Card?
    @Environment(\.themePack) private var theme

    var body: some View {
        NavigationStack { Group {
            List {
                if let liveCode {
                    Button { Task { rang = await social.ring(circle, code: liveCode) } } label: {
                        Label(rang ? "pk.circles.rang" : "pk.circles.ring", systemImage: "bell.and.waves.left.and.right")
                    }
                }
                Section {
                    ForEach(social.feeds[circle.id] ?? []) { post in
                        FeedPostView(social: social, circle: circle, post: post, person: $person)
                    }
                    if (social.feeds[circle.id] ?? []).isEmpty { Text("pk.feed.empty").pkFont(.caption) }
                } header: {
                    HStack {
                        Text("pk.circles.feed")
                        Spacer()
                        Label("pk.feed.sealed", glyph: "🔒").pkFont(.micro)
                    }
                } footer: {
                    Text("pk.circles.encrypted").pkFont(.caption)
                }
                .panelRows()
                Section("pk.circles.people") {
                    ForEach(members) { card in
                        LabeledContent { Text(verbatim: "@" + card.handle) } label: {
                            HStack { AvatarBadge(social: social, card: card); Text(verbatim: card.displayName) }
                        }
                        .modifier(PersonTap(card: card, showing: $person))
                    }
                    Button("pk.circles.invite") { Task { invite = await social.invite(circle) } }
                    if let invite, let url = URL(string: invite.link) {
                        ShareLink(item: url) { Label(invite.code, systemImage: "square.and.arrow.up") }
                    }
                    Button("pk.circles.leave", role: .destructive) { Task { await social.leave(circle) } }
                }
                .panelRows()
            }
            .purikuraForm()
            .navigationTitle(Text(verbatim: circle.name))
            .sheet(item: $person) { item in Group { PersonCardSheet(social: social, card: item).themed(theme) }.pkSheet(theme) }
            .task {
                members = await social.members(circle)
                await social.loadFeed(circle)
            }
        }.pkBackdrop() }
    }
}

/// One post in a circle's feed (boards "Circle feed"): who posted it and how long ago, the sheet, reactions, and the
/// comments, which are sealed with a key from the post and opened only on phones that could open the post.
struct FeedPostView: View {
    let social: SocialModel
    let circle: CircleInfo
    let post: FeedPost
    @Binding var person: Card?
    @Environment(\.themePack) private var theme
    @State private var showComments = false
    @State private var draft = ""
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            HStack(spacing: PKSpace.xs) {
                AvatarBadge(social: social, card: post.author, size: 36)
                Text(verbatim: post.author.displayName).pkFont(.bodyStrong)
                Text(verbatim: "·").pkSecondaryInk()
                PostAge(created: post.created).pkFont(.caption).pkSecondaryInk()
                Spacer(minLength: 0)
            }
            .modifier(PersonTap(card: post.author, showing: $person))
            if let image = social.sheets[post.id] {
                // Board: the sheet centred at about two thirds of the width.
                Image(uiImage: image).resizable().aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                    .shadow(color: PKShadow.sheet.color, radius: PKShadow.sheet.radius, y: PKShadow.sheet.y)
                    .frame(maxWidth: 260)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("pk.feed.sheetBy \(post.author.displayName)"))
            } else {
                Text("pk.circles.cantOpen").pkFont(.caption)
            }
            // Board: "💖 3 ✨ 1 😂 2" as one line of glyphs and counts, "💬 4" at the right; mine sits on a pop chip.
            HStack(spacing: PKSpace.xxs) {
                // The server's fixed set; "♥" shows as 💖 like the boards.
                ForEach(["♥", "✨", "😂", "😍", "👏"], id: \.self) { r in
                    Button { Task { await social.react(post, post.myReaction == r ? nil : r, in: circle) } } label: {
                        Text(verbatim: "\(r == "♥" ? "💖" : r) \(post.reactions[r] ?? 0)").pkFont(.bodyStrong)
                            .padding(.horizontal, PKSpace.xs).frame(minHeight: 36)
                            .background(post.myReaction == r ? theme.pop.opacity(0.3) : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(post.myReaction == r ? .isSelected : [])
                }
                Spacer(minLength: 0)
                Button { showComments.toggle() } label: { Text(verbatim: "💬 \(post.comments)").pkFont(.caption).frame(minHeight: 36) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("circles.comments"))
            }
            if showComments || post.comments > 0 && (social.comments[post.id]?.isEmpty == false) {
                comments
            }
        }
        .padding(.vertical, PKSpace.xxs)
        .task(id: post.comments) { if post.comments > 0 { await social.loadComments(post) } }
    }

    @ViewBuilder
    private var comments: some View {
        VStack(alignment: .leading, spacing: PKSpace.xxs) {
            ForEach(social.comments[post.id] ?? []) { open in
                HStack(alignment: .firstTextBaseline, spacing: PKSpace.xxs) {
                    Text(verbatim: open.comment.author.displayName).pkFont(.label)
                    if let text = open.text {
                        Text(verbatim: text).pkFont(.caption)
                    } else {
                        Label("pk.feed.commentSealed", glyph: "🔒").pkFont(.caption).opacity(0.7)
                    }
                    Spacer(minLength: 0)
                    PostAge(created: open.comment.created).pkFont(.caption).opacity(0.6)
                }
            }
            if !post.allowComments {
                Text("circles.commentsClosed").pkFont(.caption)
            } else if social.canComment(on: post) {
                HStack {
                    TextField("circles.commentPlaceholder", text: $draft).pkFont(.caption).submitLabel(.send)
                        .onSubmit(send)
                    Button(action: send) { Label("pk.feed.send", systemImage: "paperplane.fill") }
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || sending)
                        .accessibilityLabel(Text("pk.feed.send"))
                }
            }
        }
        .padding(PKSpace.s)
        .pkGlass(PKRadius.s)
    }

    private func send() {
        let text = draft
        Task {
            sending = true
            if await social.addComment(text, to: post, in: circle) { draft = "" }
            sending = false
        }
    }
}

/// How long ago something happened, short ("now", "5m", "2h", "3d").
struct PostAge: View {
    let created: Int

    var body: some View {
        let seconds = max(0, Int(Date.now.timeIntervalSince1970) - created)
        if seconds < 60 {
            Text("pk.age.now")
        } else if seconds < 3600 {
            Text("pk.age.minutes \(seconds / 60)")
        } else if seconds < 86_400 {
            Text("pk.age.hours \(seconds / 3600)")
        } else {
            Text("pk.age.days \(seconds / 86_400)")
        }
    }
}

/// Someone pictured in a group sheet approves or declines that exact sheet. The phone compares the sheet's hash with
/// its own copy (the album keeps it).
struct ApprovalRow: View {
    let social: SocialModel
    let approval: Approval
    @State private var preview: UIImage?
    @State private var looked = false
    @State private var person: Card?
    @Environment(\.themePack) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            HStack {
                AvatarBadge(social: social, card: approval.author, size: 28)
                Text("pk.circles.askedBy \(approval.author.displayName) \(approval.circle.name)").pkFont(.body)
            }
            .modifier(PersonTap(card: approval.author, showing: $person))
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.s))
                    .accessibilityLabel(Text("pk.circles.previewLabel"))
            } else if looked {
                Text("pk.circles.noPreview").pkFont(.caption)
            }
            HStack {
                Button("pk.circles.approve") { Task { await decide(true) } }.buttonStyle(.pkPrimary)
                Button("pk.circles.decline", role: .destructive) { Task { await decide(false) } }.buttonStyle(.pkSecondary)
            }
        }
        .task(id: approval.id) { preview = await social.preview(for: approval); looked = true }
        .sheet(item: $person) { item in Group { PersonCardSheet(social: social, card: item).themed(theme) }.pkSheet(theme) }
    }

    private func decide(_ approve: Bool) async { await social.decide(approval, approve: approve) }

}

/// Posting a finished sheet to a circle from the reveal (boards "Posting a group sheet"). A Solo sheet posts straight
/// away. A group sheet lists everyone in it, each approved ✓ or waiting ⏳, and posts once they all approve; people
/// this phone can't find among my circles and Take turns can't be asked, so the sheet can't be posted.
struct PostSheetToCircle: View {
    let social: SocialModel
    let sheet: UIImage
    let isGroup: Bool
    /// Everyone in the booth, me included.
    let people: [Participant]
    let me: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var circle: CircleInfo?
    @State private var status: LocalizedStringKey?
    @State private var found: [UUID: Card] = [:]
    @State private var resolved = false
    @State private var approval: Approval?
    @State private var working = false

    private var others: [Participant] { people.filter { $0.id != me } }
    private var missing: [Participant] { others.filter { found[$0.id] == nil } }
    private var needsApproval: Bool { isGroup && !others.isEmpty }

    var body: some View {
        NavigationStack { Group {
            VStack(alignment: .leading, spacing: PKSpace.s) {
                ScrollView {
                    VStack(alignment: .leading, spacing: PKSpace.xs) {
                        ForEach(social.circles) { c in
                            Button { circle = c; approval = nil; status = nil } label: {
                                HStack(spacing: PKSpace.s) {
                                    Text(verbatim: c.emoji).font(.system(size: 24))
                                    Text(verbatim: c.title).pkFont(.sectionTitle)
                                    Spacer(minLength: 0)
                                    Text("pk.circles.members \(c.members)").pkFont(.caption).opacity(0.75)
                                }
                                .padding(PKSpace.s)
                                .pkGlass(PKRadius.m)
                                .overlay(RoundedRectangle(cornerRadius: PKRadius.m).stroke(theme.pop, lineWidth: circle?.id == c.id ? 2 : 0))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(approval != nil)
                            .accessibilityAddTraits(circle?.id == c.id ? .isSelected : [])
                        }
                        if social.circles.isEmpty { Text("pk.person.noCircle").pkFont(.body) }
                        if needsApproval, let circle { approvalPanel(circle) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                Text(LocalizedStringKey(needsApproval ? "pk.post.groupNote" : "pk.post.soloNote")).pkFont(.caption)
                Button { Task { await go() } } label: {
                    Text(LocalizedStringKey(needsApproval ? "pk.post.askEveryone" : "pk.post.postIt")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.pkPrimary)
                .disabled(circle == nil || working || approval != nil || (needsApproval && (!resolved || !missing.isEmpty)))
                .accessibilityIdentifier("post.go")
                if let status { Text(status).pkFont(.bodyStrong).frame(maxWidth: .infinity) }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(circle.map { Text("pk.post.title \($0.title)") } ?? Text("pk.circles.postTo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } } }
            .task {
                await social.refresh()
                if circle == nil { circle = social.circles.first }
                if needsApproval { found = await social.resolve(others) }
                resolved = true
            }
            .task(id: approval?.id) {
                // Follow the decisions while this is open; the sheet posts itself once everyone approves.
                guard let id = approval?.id else { return }
                while !Task.isCancelled, approval?.status == "pending" {
                    try? await Task.sleep(for: .seconds(4))
                    if let latest = await social.postApproved(id) { approval = latest }
                }
                switch approval?.status {
                case "approved", "posted": status = "pk.circles.posted"
                case "declined": status = "pk.post.declined"
                default: break
                }
            }
        }.pkBackdrop() }
        .presentationDetents([.large])
    }

    private func approvalPanel(_ circle: CircleInfo) -> some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            Text("pk.post.title \(circle.title)").pkFont(.sectionTitle)
            personRow(name: Text("pk.post.you \(people.first(where: { $0.id == me })?.displayName ?? "")"), card: nil, state: "approve")
            ForEach(others) { p in
                if let card = found[p.id] {
                    personRow(name: Text(verbatim: p.displayName), card: card,
                              state: approval?.pictured.first(where: { $0.person.personId == card.personId })?.decision ?? "pending")
                } else {
                    personRow(name: Text(verbatim: p.displayName), card: nil, state: resolved ? "missing" : "pending")
                }
            }
            if resolved, !missing.isEmpty { Text("pk.post.missing").pkFont(.caption) }
        }
        .padding(PKSpace.s)
        .pkGlass(PKRadius.l)
    }

    private func personRow(name: Text, card: Card?, state: String) -> some View {
        HStack(spacing: PKSpace.xs) {
            if let card { AvatarBadge(social: social, card: card, size: 26) } else { Circle().fill(theme.pop.opacity(0.6)).frame(width: 26, height: 26) }
            name.pkFont(.bodyStrong)
            Spacer(minLength: 0)
            Text(LocalizedStringKey("pk.post.state." + state)).pkFont(.label)
        }
        .accessibilityElement(children: .combine)
    }

    private func go() async {
        guard let circle else { return }
        working = true
        if needsApproval {
            let pictured = others.compactMap { found[$0.id]?.personId }
            approval = await social.askApproval(for: sheet, circle: circle, pictured: pictured)
            status = approval != nil ? "pk.circles.askedEveryone" : "pk.social.offline"
        } else {
            status = await social.post(sheet, to: circle) ? "pk.circles.posted" : "pk.social.offline"
        }
        working = false
    }
}

/// A ring from a circle: tap to join that live booth (boards "The notification", shown in-app too).
struct RingBanner: View {
    let ring: Ring
    let join: (String) -> Void

    var body: some View {
        Button { join(ring.sessionCode) } label: {
            Label("pk.circles.ringFrom \(ring.from.displayName)", systemImage: "bell.badge")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.pkPrimary)
    }
}


/// Tap a person (boards "Tap a person"): their avatar, display name and @username, with "Invite to my circle". There's
/// no way to reach someone directly, so the invite is a one-use link or code from one of my circles, sent by whatever
/// they use; nothing is shared until they accept it.
struct PersonCardSheet: View {
    let social: SocialModel
    let card: Card
    @Environment(\.themePack) private var theme
    @State private var chosen: CircleInfo?
    @State private var invite: CircleInviteLink?
    @State private var working = false

    /// Only the owner of a circle can invite to it.
    private var mine: [CircleInfo] { social.circles.filter(\.owner) }
    private var isMe: Bool { SocialModel.normal(card.handle) == SocialModel.normal(social.myHandle) }

    var body: some View {
        // Board "Tap a person": one glass panel at the bottom: avatar beside the name over the @username, then
        // Invite to my circle and its note.
        VStack(alignment: .leading, spacing: PKSpace.s) {
            HStack(spacing: PKSpace.s) {
                AvatarBadge(social: social, card: card, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: card.displayName).pkFont(.headline)
                    Text(verbatim: "@" + card.handle).pkFont(.caption).pkSecondaryInk()
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if !isMe {
                if mine.isEmpty {
                    Text("pk.person.noCircle").pkFont(.caption).pkSecondaryInk()
                } else {
                    if mine.count > 1 {
                        Picker("pk.person.whichCircle", selection: $chosen) {
                            ForEach(mine) { Text(verbatim: $0.emoji + " " + $0.title).tag(CircleInfo?.some($0)) }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: chosen) { _, _ in invite = nil }
                    }
                    if let invite, let url = URL(string: invite.link) {
                        ShareLink(item: url, message: Text("pk.person.inviteMessage \(chosen?.title ?? "")")) {
                            Label("pk.person.sendInvite", glyph: "⇪").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkPrimary)
                        Text(verbatim: invite.code).font(PKType.code(.headline)).textSelection(.enabled)
                    } else {
                        Button {
                            Task {
                                working = true
                                if let circle = chosen ?? mine.first { invite = await social.invite(circle) }
                                working = false
                            }
                        } label: {
                            Text("pk.person.invite").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkPrimary)
                        .disabled(working)
                        .accessibilityIdentifier("person.invite")
                    }
                    Text("pk.person.inviteNote").pkFont(.caption).pkSecondaryInk()
                }
                if let problem = social.problem { Text(problem).pkFont(.caption) }
            }
        }
        .pkPanel()
        .padding(.horizontal, PKSpace.m).padding(.bottom, PKSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .themed(theme)
        .presentationDetents([.medium, .large])
        .onAppear { if chosen == nil { chosen = mine.first } }
    }
}

/// Makes any row that shows a person open their card.
struct PersonTap: ViewModifier {
    let card: Card
    @Binding var showing: Card?

    func body(content: Content) -> some View {
        Button { showing = card } label: { content.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint(Text("pk.person.hint"))
    }
}

/// A circle's emoji travels at the front of its name ("🌸 Besties"), so every member sees the same one; circles made
/// without one get a steady stand-in from their id.
extension CircleInfo {
    static let emojis = ["🌸", "🏫", "🎸", "⭐️", "🍓", "🎀", "🐰", "🌈", "⚽️", "🎮", "🍰", "💖"]

    private var leading: Character? {
        guard let first = name.first, let scalar = first.unicodeScalars.first else { return nil }
        let emoji = scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && first.unicodeScalars.count > 1 && scalar.value > 0xFF)
        return emoji ? first : nil
    }

    var emoji: String {
        if let leading { return String(leading) }
        let sum = id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Self.emojis[sum % Self.emojis.count]
    }

    var title: String {
        guard leading != nil else { return name }
        let rest = name.dropFirst().trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? name : rest
    }
}

/// A person's avatar on a card: their sealed photo once it opens, otherwise their sticker or initial.
struct AvatarBadge: View {
    let social: SocialModel
    let card: Card
    var size: CGFloat = 32
    @Environment(\.themePack) private var theme

    var body: some View {
        ZStack {
            Circle().fill(theme.pop)
            if let photo = social.avatars[card.personId]?.image {
                Image(uiImage: photo).resizable().scaledToFill()
            } else if card.avatar.kind == .sticker {
                Text(verbatim: ProfileModel.glyphs[card.avatar.value] ?? "★").font(.system(size: size * 0.5))
            } else {
                Text(verbatim: String(card.displayName.prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: card.avatarBlob?.sha256) { await social.loadAvatar(card) }
    }
}
