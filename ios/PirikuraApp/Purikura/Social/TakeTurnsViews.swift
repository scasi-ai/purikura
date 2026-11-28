import CoreImage
import MessageUI
import PirikuraCore
import SwiftUI

/// One encrypted piece's content: which shot it belongs to, whose it is, and the image or ops.
struct TurnPayload: Codable {
    let shot: Int
    let person: String
    let data: Data
}

/// Take turns (owner decision): a pass-around booth or a relay, open 7 days, pieces end-to-end encrypted on the server.
/// With a circle (boards "Take turns with a circle") it's encrypted to that circle's members and they get notified.
struct TakeTurnsView: View {
    let social: SocialModel
    let camera: CameraController
    let me: Participant
    let theme: ThemePack
    var initialStyle = "pass"
    let open: (TurnSession) -> Void
    let close: () -> Void
    @State private var style = "pass"
    @State private var circle: CircleInfo?
    @State private var code = ""
    @State private var started: TurnSession?
    @State private var working = false
    @State private var picked = false

    var body: some View {
        NavigationStack { Group {
            ScrollView {
                VStack(alignment: .leading, spacing: PKSpace.m) {
                    Text(LocalizedStringKey(circle == nil ? "pk.turns.title" : "pk.turns.withCircleTitle"))
                        .pkFont(.title).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    startPanel
                    joinPanel
                    if !social.turns.isEmpty { minePanel }
                    if let problem = social.problem { Text(problem).pkFont(.caption) }
                }
                .padding()
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("pk.turns")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close", action: close) } }
            .task {
                if !picked { style = initialStyle; picked = true }
                await social.refresh()
            }
        }.pkBackdrop() }
    }

    private var startPanel: some View {
        VStack(alignment: .leading, spacing: PKSpace.s) {
            ForEach(social.circles) { c in
                Button { circle = (circle?.id == c.id) ? nil : c } label: {
                    // Board "Take turns with a circle": emoji, name, "N people" right; the chosen one ringed in pop.
                    HStack(spacing: PKSpace.s) {
                        Text(verbatim: c.emoji).font(.system(size: 24))
                        Text(verbatim: c.title).pkFont(.bodyStrong)
                        Spacer(minLength: 0)
                        Text("pk.circles.members \(c.members)").pkFont(.caption).pkSecondaryInk()
                    }
                    .pkPanel(padding: PKSpace.s)
                    .overlay(RoundedRectangle(cornerRadius: PKRadius.l, style: .continuous).strokeBorder(theme.pop, lineWidth: circle?.id == c.id ? 2 : 0))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(circle?.id == c.id ? .isSelected : [])
                .accessibilityIdentifier("turns.circle")
            }
            Picker("pk.turns.style", selection: $style) {
                Text("pk.turns.pass").tag("pass")
                Text("pk.turns.relay").tag("relay")
            }
            .adaptiveSegmented()
            Group {
                if let circle {
                    Text("pk.turns.encryptedTo \(circle.members)")
                } else {
                    Text("pk.turns.footer")
                }
            }
            .pkFont(.caption).pkSecondaryInk()
            Button {
                Task {
                    working = true
                    started = await social.startTurns(style: style, circle: circle)
                    working = false
                    // With a circle, the members are notified, so there's nothing to share: go straight in.
                    if let started, circle != nil { open(started) }
                }
            } label: {
                Text(LocalizedStringKey(circle == nil ? "pk.turns.startButton" : "pk.turns.startNotify")).frame(maxWidth: .infinity)
            }
            .buttonStyle(.pkPrimary)
            .disabled(working)
            .accessibilityIdentifier("turns.start")
            if let started, let link = started.link {
                if let code = started.code {
                    Text(verbatim: code).font(PKType.code(.title3)).textSelection(.enabled)
                        .frame(maxWidth: .infinity)
                }
                TurnInviteButtons(link: link)
                Button { open(started) } label: { Text("pk.turns.openIt").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
            }
        }
        .pkPanel()
    }

    private var joinPanel: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            Text("pk.turns.join").pkFont(.sectionTitle)
            HStack {
                TextField("pk.circles.code", text: $code)
                    .textInputAutocapitalization(.characters)
                    .font(PKType.code(.body))
                    .pkField()
                Button("pk.join") { Task { if let s = await social.joinTurns(code: code) { open(s) } } }
                    .buttonStyle(.pkSecondary)
                    .disabled(code.count < 8)
            }
        }
        .pkPanel()
    }

    private var minePanel: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            Text("pk.turns.mine").pkFont(.sectionTitle)
            ForEach(social.turns) { session in
                Button { open(session) } label: {
                    HStack {
                        Text(verbatim: session.style == "relay" ? "🏃" : "🔁")
                        Text(LocalizedStringKey(session.style == "relay" ? "pk.turns.relay" : "pk.turns.pass")).pkFont(.bodyStrong)
                        if let id = session.circle, let c = social.circles.first(where: { $0.id == id }) {
                            Text(verbatim: "· " + c.emoji + " " + c.title).pkFont(.body)
                        }
                        Spacer(minLength: 0)
                        Text(LocalizedStringKey("pk.turns.phase." + String(describing: session.phase))).pkFont(.caption).pkSecondaryInk()
                        Text(verbatim: "›").pkFont(.caption).pkSecondaryInk().accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .pkPanel()
    }
}

/// Runs one Take turns session on this phone: shoot your cut-outs, the host composes, everyone decorates whenever.
@Observable @MainActor
final class TurnsController {
    let social: SocialModel
    let camera: CameraController
    let me: Participant
    let theme: ThemePack
    private(set) var turn: TurnSession
    private(set) var status: LocalizedStringKey = "pk.turns.loading"
    private(set) var shooting: SessionController?
    private(set) var decorating: SessionController?
    /// Friends' parts by shot, shown faded behind the camera so you can pose with them (boards "your turn to shoot").
    private(set) var faded: [Int: [UIImage]] = [:]
    /// Who has added what, newest first (boards "Decorate whenever").
    private(set) var activity: [TurnPiece] = []
    /// The first group shot, for the Everyone's in banner.
    private(set) var preview: UIImage?
    /// In a relay, this person has shot themselves in during the turn they hold now.
    private(set) var shotThisTurn = false
    @ObservationIgnored private var savedItems: Set<UUID> = []
    private let pipeline = CutoutPipeline()

    init(turn: TurnSession, social: SocialModel, camera: CameraController, me: Participant, theme: ThemePack) {
        self.turn = turn
        self.social = social
        self.camera = camera
        self.me = me
        self.theme = theme
    }

    var isHost: Bool { turn.mine }
    var people: [TurnSession.Participant] { turn.participants.sorted { $0.position < $1.position } }
    /// This person's entry, matched by @username (a booth participant carries a handle, not a person id).
    var mine: TurnSession.Participant? {
        let handle = SocialModel.normal(me.handle ?? social.myHandle)
        return turn.participants.first { SocialModel.normal($0.handle) == handle }
    }
    var myTurnInRelay: Bool { turn.style == "relay" && turn.holder != nil && turn.holder == mine?.personId }
    /// "3 / 5": where the relay is now.
    var relayPlace: (Int, Int)? {
        guard turn.style == "relay", let holder = turn.holder, let index = people.firstIndex(where: { $0.personId == holder }) else { return nil }
        return (index + 1, people.count)
    }
    /// Who the relay goes to next, in join order, wrapping round (what the server does with no body).
    var nextInRelay: TurnSession.Participant? {
        guard people.count > 1, let me = mine, let index = people.firstIndex(where: { $0.personId == me.personId }) else { return nil }
        return people[(index + 1) % people.count]
    }
    /// Pass-around: everyone has shot their part (or the host has already put the group shots together).
    var everyoneIn: Bool {
        turn.style == "pass" && (turn.phase == "decorating" || (turn.participants.count > 1 && turn.participants.allSatisfy(\.ready)))
    }
    var secondsLeft: Int { max(0, turn.expires - Int(Date.now.timeIntervalSince1970)) }

    func name(of personId: String) -> String? { turn.participants.first { $0.personId == personId }?.displayName }

    func refresh() async {
        if let fresh = await social.reload(turn) {
            if fresh.holder != turn.holder { shotThisTurn = false }
            turn = fresh
        }
        if turn.phase == "finished" {
            PurikuraActivity.end()
        } else {
            PurikuraActivity.update(name: String(localized: "pk.turns"), phase: myTurnInRelay ? .yourTurn : (turn.phase == "decorating" ? .decorating : .waiting),
                                    taken: turn.participants.filter(\.ready).count, total: turn.participants.count)
        }
        status = switch turn.phase {
        case "shooting": turn.style == "relay" ? (myTurnInRelay ? "pk.turns.yourTurn" : "pk.turns.waitingTurn") : "pk.turns.shootYours"
        case "decorating": "pk.turns.decorateWhenever"
        default: "pk.turns.finished"
        }
        activity = Array(await social.pieceList(of: turn).sorted { $0.created > $1.created }.prefix(30))
        if preview == nil, turn.phase != "shooting" || turn.style == "relay",
           let first = await social.pieces(of: turn, kind: "composite").compactMap({ try? JSONDecoder().decode(TurnPayload.self, from: $0.1) }).min(by: { $0.shot < $1.shot }) {
            preview = UIImage(data: first.data)
        }
    }

    /// Shoot my cut-outs with the usual guided shoot, then send them sealed. Friends' parts come first, to show faded.
    func startShooting() async {
        var byShot: [Int: [UIImage]] = [:]
        if turn.style == "relay" {
            // The group shots so far, from whoever held it before.
            for c in await social.pieces(of: turn, kind: "composite").compactMap({ try? JSONDecoder().decode(TurnPayload.self, from: $0.1) }) {
                if let image = UIImage(data: c.data) { byShot[c.shot] = [image] }
            }
        } else {
            for (piece, data) in await social.pieces(of: turn, kind: "cutout") where piece.author != mine?.personId {
                if let p = try? JSONDecoder().decode(TurnPayload.self, from: data), let image = UIImage(data: p.data) { byShot[p.shot, default: []].append(image) }
            }
        }
        faded = byShot
        let session = BoothSession(mode: .solo, host: me, settings: BoothSettings(rakugakiSeconds: nil))
        shooting = SessionController(session: session, me: me, camera: camera, theme: theme)
    }

    /// The names of friends whose parts show faded.
    var fadedNames: [String] {
        let authors = Set(activity.filter { $0.kind == (turn.style == "relay" ? "composite" : "cutout") }.map(\.author))
        return people.filter { authors.contains($0.personId) && $0.personId != mine?.personId }.map(\.displayName)
    }

    func cancelShooting() { shooting = nil }

    func sendCutouts() async {
        guard let shooting else { return }
        for shot in shooting.shotIndices {
            guard let jpeg = shooting.photos[shot], let png = pipeline.stillCutout(jpeg),
                  let payload = try? JSONEncoder().encode(TurnPayload(shot: shot, person: me.id.uuidString, data: png)) else { continue }
            _ = await social.addPiece(payload, kind: "cutout", to: turn)
        }
        self.shooting = nil
        faded = [:]
        if turn.style == "pass" {
            await social.ready(turn)
        } else {
            // Relay: put yourself into the group shots, then decorate and pass it on when you like.
            await compose()
            shotThisTurn = true
        }
        await refresh()
    }

    /// The host composes everyone's cut-outs into group shots (pass-around), or the relay holder adds themselves.
    func compose() async {
        let cutouts = await social.pieces(of: turn, kind: "cutout").compactMap { try? JSONDecoder().decode(TurnPayload.self, from: $0.1) }
        let size = CGSize(width: 1500, height: 2000)
        for shot in Set(cutouts.map(\.shot)).sorted() {
            let pieces = cutouts.filter { $0.shot == shot }.compactMap { p -> (UUID, CIImage)? in
                guard let id = UUID(uuidString: p.person), let image = CIImage(data: p.data) else { return nil }
                return (id, image)
            }
            let people = pieces.map { SceneLayout.Person(id: $0.0, cutout: ($0.1.extent.width, $0.1.extent.height), faceHeight: nil) }
            let image = GroupCompositor.compose(pieces.map { ($0.0, $0.1) }, placements: SceneLayout.place(people),
                                                background: GroupCompositor.background(theme, size: size), size: size)
            guard let cg = GPU.context.createCGImage(image, from: image.extent), let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.9),
                  let payload = try? JSONEncoder().encode(TurnPayload(shot: shot, person: me.id.uuidString, data: jpeg)) else { continue }
            _ = await social.addPiece(payload, kind: "composite", to: turn)
        }
        preview = nil
        await refresh()
    }

    /// Relay: hand it on ("Pass to Hana ›"), saving any decorations first.
    func passOn() async {
        await saveDecorations()
        decorating = nil
        await social.pass(turn, to: nextInRelay?.personId)
        shotThisTurn = false
        await refresh()
    }

    /// The host closes it to new pieces ("Finish here"); everyone then makes their own sheet.
    func finishHere() async {
        await saveDecorations()
        decorating = nil
        await social.finish(turn)
        await refresh()
    }

    /// The host ends it for everyone at once; every piece is deleted.
    func endNow() async {
        await social.end(turn)
        PurikuraActivity.end()
    }

    /// Decorate the composed shots whenever (no timer); the ops are saved for whoever opens it next.
    func startDecorating() async {
        let composites = await social.pieces(of: turn, kind: "composite").compactMap { try? JSONDecoder().decode(TurnPayload.self, from: $0.1) }
        var latest: [Int: Data] = [:]
        for c in composites { latest[c.shot] = c.data }
        let controller = SessionController(session: BoothSession(mode: .passAround, host: me, settings: BoothSettings(shotCount: max(1, latest.count), rakugakiSeconds: nil)),
                                           me: me, camera: camera, theme: theme)
        controller.adoptLiveShots(latest, roster: [me])
        for (_, data) in await social.pieces(of: turn, kind: "ops") {
            if let ops = try? JSONDecoder().decode([RakugakiDocument.Op].self, from: data) { controller.edit { doc, _ in doc.applyRemote(ops) } }
        }
        savedItems = []
        decorating = controller
    }

    /// Saves this person's new decorations as one sealed piece. Only items not saved before go up.
    func saveDecorations() async {
        guard let decorating else { return }
        var ops: [RakugakiDocument.Op] = []
        var ids: [UUID] = []
        for shot in decorating.shotIndices {
            for item in decorating.items(on: shot) where item.author == me.id && !savedItems.contains(item.id) {
                ops.append(.add(shot: shot, item: item))
                ids.append(item.id)
            }
        }
        guard !ops.isEmpty, let data = try? JSONEncoder().encode(ops) else { return }
        if await social.addPiece(data, kind: "ops", to: turn) { savedItems.formUnion(ids) }
    }

    /// "Continue later": save and come back to the session screen.
    func continueLater() async {
        await saveDecorations()
        decorating = nil
        await refresh()
    }

    /// "I'm done": save. In a relay that's still going, back to the turn screen to pass it on; otherwise on to
    /// choosing this person's own sheet.
    func doneDecorating() async {
        await saveDecorations()
        if turn.style == "relay", turn.phase != "finished" {
            decorating = nil
            await refresh()
        } else {
            decorating?.finishRakugaki()
        }
    }
}

/// The screen for one Take turns session.
struct TurnSessionView: View {
    let controller: TurnsController
    let done: () -> Void
    @Environment(\.themePack) private var theme
    @State private var confirmEnd = false
    @State private var working = false

    var body: some View {
        Group {
            if let shooting = controller.shooting {
                switch shooting.phase {
                case .lobby, .shooting, .reviewing: yourTurn(shooting)
                default:
                    VStack(spacing: PKSpace.m) {
                        Pino(pose: .peace, size: 80)
                        Text("pk.turns.sendNote").pkFont(.body).multilineTextAlignment(.center)
                        Button("pk.turns.send") { Task { working = true; await controller.sendCutouts(); working = false } }
                            .buttonStyle(.pkPrimary)
                            .disabled(working)
                            .accessibilityIdentifier("turns.send")
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let decorating = controller.decorating {
                switch decorating.phase {
                case .rakugaki:
                    RakugakiView(controller: decorating)
                        .safeAreaInset(edge: .top, spacing: 0) { DecorateWheneverPanel(controller: controller) }
                case .choosing: SheetChooser(controller: decorating)
                default:
                    RevealView(controller: decorating) {
                        Task {
                            await controller.saveDecorations()
                            // Once it's finished, tell the server this phone has its sheet; when everyone has, it's deleted.
                            if controller.turn.phase == "finished" { await controller.social.collected(controller.turn) }
                            done()
                        }
                    }
                }
            } else {
                overview
            }
        }
    }

    // MARK: Your turn to shoot

    /// The usual guided shoot with friends' parts faded behind, so you can see where they stood and pose with them.
    private func yourTurn(_ shooting: SessionController) -> some View {
        // The shot being taken now (while reviewing, the one just taken).
        let shot: Int = switch shooting.phase {
        case .shooting(let n), .reviewing(let n): n
        default: shooting.session.shots.count
        }
        return ShootView(controller: shooting)
            .overlay {
                if let images = controller.faded[shot], !images.isEmpty {
                    ZStack { ForEach(images.indices, id: \.self) { Image(uiImage: images[$0]).resizable().scaledToFit() } }
                        .opacity(0.35)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .top) {
                let names = controller.fadedNames
                if !names.isEmpty {
                    Text("pk.turns.shownFaded \(names.formatted(.list(type: .and)))")
                        .pkFont(.label)
                        .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs)
                        .pkGlass(PKRadius.pill)
                        .padding(.top, 64)
                        .allowsHitTesting(false)
                }
            }
    }

    // MARK: Session overview

    /// Boards "Pass-around: who's in" / "Relay: your turn": the style pill top-left, then who's in, the invite pills
    /// and the buttons stacked at the bottom of the screen.
    private var overview: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: PKSpace.s) {
                    stylePill.frame(maxWidth: .infinity, alignment: .leading)
                    if controller.everyoneIn { everyoneInBanner }
                    Text(controller.status).pkFont(.sectionTitle).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: PKSpace.l)
                    whoIsIn
                    invite
                    actions
                }
                .padding(PKSpace.m)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geo.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { theme.background; ThemeDecor(pack: theme, opacity: 0.35) }.ignoresSafeArea() }
        .task { await controller.refresh() }
        .refreshable { await controller.refresh() }
        .confirmationDialog("pk.turns.endTitle", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("pk.turns.endNow", role: .destructive) { Task { await controller.endNow(); done() } }
        } message: { Text("pk.turns.endMessage") }
    }

    /// "🔁 Pass-around · 6 d 20 h left" or "🏃 Relay · Your turn · 3 / 5 · 5 d left".
    private var stylePill: some View {
        HStack(spacing: PKSpace.xs) {
            Text(verbatim: controller.turn.style == "relay" ? "🏃" : "🔁")
            Text(LocalizedStringKey(controller.turn.style == "relay" ? "pk.turns.relay" : "pk.turns.pass"))
            if let place = controller.relayPlace {
                Text(verbatim: "·")
                if controller.myTurnInRelay {
                    Text("pk.turns.yourTurnPlace \(place.0) \(place.1)")
                } else {
                    Text(verbatim: "\(place.0) / \(place.1)")
                }
            }
            if controller.turn.phase != "finished" {
                Text(verbatim: "·")
                TimeLeft(seconds: controller.secondsLeft)
            }
        }
        // Board `.gl.pill`: the compact pill type.
        .pkFont(.label)
        .padding(.horizontal, PKSpace.s).padding(.vertical, 6)
        .frame(minHeight: 36)
        .pkGlass(PKRadius.pill)
        .accessibilityElement(children: .combine)
    }

    /// Boards "Everyone's in": the banner, a look at the group shots, and each person makes their own sheet.
    private var everyoneInBanner: some View {
        VStack(spacing: PKSpace.s) {
            Label { Text("pk.turns.everyoneIn \(controller.turn.participants.count)") } icon: { Text(verbatim: "🔔") }
                .pkFont(.bodyStrong)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PKSpace.s)
                .pkGlass(PKRadius.m)
            if let preview = controller.preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.s))
                    .shadow(radius: 8)
                    .accessibilityLabel(Text("pk.turns.previewLabel"))
            }
            if controller.turn.phase == "shooting", controller.isHost {
                Button("pk.turns.composeNow") { Task { working = true; await controller.compose(); working = false } }
                    .buttonStyle(.pkPrimary).disabled(working)
            } else if controller.turn.phase != "shooting" {
                Button { Task { await controller.startDecorating() } } label: { Text("pk.turns.chooseSheet").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("turns.chooseSheet")
            }
            Text("pk.turns.deadlineNote").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center)
        }
    }

    /// Who's in (boards "Pass-around: who's in"): each person's turn and whether they've shot.
    private var whoIsIn: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            ForEach(controller.people, id: \.personId) { person in
                // Board: name, then the state in words with its mark after it on the right ("Shot ✓", "Not yet ⏳").
                HStack(spacing: PKSpace.xs) {
                    Text(verbatim: person.displayName).pkFont(.bodyStrong)
                    if person.personId == controller.mine?.personId { Text("pk.turns.you").pkFont(.caption).pkSecondaryInk() }
                    Spacer(minLength: PKSpace.xs)
                    let holding = controller.turn.holder == person.personId
                    HStack(spacing: PKSpace.xxs) {
                        Text(LocalizedStringKey(person.ready ? "pk.turns.done" : holding ? "pk.turns.theirTurn" : "pk.turns.waiting"))
                        PKGlyph(person.ready ? "✓" : holding ? "📸" : "⏳")
                    }
                    .pkFont(.caption).pkSecondaryInk()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pkPanel()
    }

    @ViewBuilder
    private var invite: some View {
        if controller.turn.phase != "finished", let link = controller.turn.link {
            TurnInviteButtons(link: link)
        }
    }

    @ViewBuilder
    private var actions: some View {
        let turn = controller.turn
        VStack(spacing: PKSpace.s) {
            if turn.phase == "shooting", turn.style == "pass", controller.mine?.ready != true {
                Button { Task { await controller.startShooting() } } label: { Text("pk.turns.shootMine").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary).accessibilityIdentifier("turns.shoot")
            }
            if controller.myTurnInRelay, turn.phase != "finished" {
                relayTurn
            }
            // Board: End now beside Compose with who's in (row2, 1 : 1.3).
            if hostCanCompose {
                PKSplitRow {
                    Button(role: .destructive) { confirmEnd = true } label: { Text("pk.turns.endNow").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("turns.end")
                    Button { Task { working = true; await controller.compose(); working = false } } label: {
                        Text("pk.turns.composeNow").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pkPrimary).disabled(working || turn.pieces == 0)
                }
            }
            if turn.phase == "finished" {
                Button { Task { await controller.startDecorating() } } label: { Text("pk.turns.chooseSheet").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
            } else if turn.phase == "decorating", !controller.everyoneIn {
                Button("pk.turns.decorate") { Task { await controller.startDecorating() } }.buttonStyle(.pkPrimary)
            }
            HStack {
                Button("pk.close", action: done).buttonStyle(.pkSecondary)
                Spacer()
                if controller.isHost, turn.phase != "finished", !hostCanCompose {
                    Button("pk.turns.endNow", role: .destructive) { confirmEnd = true }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("turns.end")
                }
            }
        }
    }

    /// The host of a pass-around that's still shooting: End now and Compose with who's in, side by side.
    private var hostCanCompose: Bool {
        let turn = controller.turn
        return controller.isHost && turn.phase == "shooting" && turn.style == "pass" && !controller.everyoneIn
    }

    /// Boards "Relay: your turn": shoot yourself in, add to the decorations, then pass it on or finish.
    @ViewBuilder
    private var relayTurn: some View {
        // Board: the two numbered steps on one glass panel.
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            PKStep(1, "pk.turns.relayStep1")
            PKStep(2, "pk.turns.relayStep2")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pkPanel()
        if !controller.shotThisTurn {
            Button { Task { await controller.startShooting() } } label: { Text("pk.turns.shootMine").frame(maxWidth: .infinity) }
                .buttonStyle(.pkPrimary).accessibilityIdentifier("turns.shoot")
        } else {
            Button { Task { await controller.startDecorating() } } label: { Text("pk.turns.decorate").frame(maxWidth: .infinity) }
                .buttonStyle(.pkSecondary)
        }
        // Board: Finish here beside Pass to … (row2, 1 : 1.3).
        let next = controller.nextInRelay.flatMap { p -> TurnSession.Participant? in p.personId != controller.mine?.personId ? p : nil }
        if controller.isHost, let next {
            PKSplitRow {
                finishHereButton
                passButton(next)
            }
        } else if controller.isHost {
            finishHereButton
        } else if let next {
            passButton(next)
        }
    }

    private var finishHereButton: some View {
        Button { Task { working = true; await controller.finishHere(); working = false } } label: {
            Text("pk.turns.finishHere").frame(maxWidth: .infinity)
        }
        .buttonStyle(.pkSecondary)
        .disabled(working)
        .accessibilityIdentifier("turns.finishHere")
    }

    private func passButton(_ next: TurnSession.Participant) -> some View {
        Button { Task { working = true; await controller.passOn(); working = false } } label: {
            Text("pk.turns.passTo \(next.displayName)").frame(maxWidth: .infinity)
        }
        .buttonStyle(.pkPrimary)
        .disabled(working)
        .accessibilityIdentifier("turns.pass")
    }
}

/// Invite to a Take turns session (boards "Pass-around: who's in"): LINE, Messages, and Nudge, which shares the link
/// any other way. Each carries the invite line and the /t link.
struct TurnInviteButtons: View {
    let link: String
    @State private var texting = false

    private var message: String { String(localized: "pk.turns.inviteMessage") + " " + link }

    var body: some View {
        HStack(spacing: PKSpace.xs) {
            Button { QuickShare.lineText(message) } label: { Label("pk.share.line", systemImage: "bubble.left.fill").frame(maxWidth: .infinity) }
                .accessibilityIdentifier("turns.invite.line")
            Button { texting = true } label: { Label("pk.share.messages", systemImage: "message.fill").frame(maxWidth: .infinity) }
                .disabled(!MFMessageComposeViewController.canSendText())
                .accessibilityIdentifier("turns.invite.messages")
            if let url = URL(string: link) {
                ShareLink(item: url, message: Text("pk.turns.inviteMessage")) {
                    Label("pk.turns.nudge", glyph: "🔔").frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("turns.invite.nudge")
            }
        }
        // Board: three equal pills in a row.
        .buttonStyle(.pkSecondary)
        .controlSize(.small)
        .sheet(isPresented: $texting) { MessageComposer(body: message) { texting = false }.ignoresSafeArea() }
    }
}

/// "6 d 20 h left", "5 h left".
struct TimeLeft: View {
    let seconds: Int

    var body: some View {
        let days = seconds / 86_400, hours = (seconds % 86_400) / 3600
        if days > 0 {
            Text("pk.turns.leftDays \(days) \(hours)")
        } else {
            Text("pk.turns.leftHours \(max(hours, 0))")
        }
    }
}

/// Boards "Decorate whenever": no timer, a list of who added what and when, Continue later or I'm done.
struct DecorateWheneverPanel: View {
    let controller: TurnsController
    @State private var expanded = false
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack {
                    Text("pk.turns.everyoneDecorating").pkFont(.bodyStrong)
                    Spacer()
                    Text("pk.turns.noTimer").pkFont(.caption).pkSecondaryInk()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").pkFont(.micro)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(controller.activity.prefix(5)) { piece in
                    HStack(spacing: PKSpace.xs) {
                        Circle().fill(Color(hue: Double(abs(piece.author.hashValue % 360)) / 360, saturation: 0.6, brightness: 0.95))
                            .frame(width: 10, height: 10)
                        if piece.author == controller.mine?.personId {
                            Text("pk.turns.you")
                        } else {
                            Text(verbatim: controller.name(of: piece.author) ?? "")
                        }
                        Text(LocalizedStringKey("pk.turns.added." + piece.kind))
                        Spacer(minLength: 0)
                        PostAge(created: piece.created).opacity(0.7)
                    }
                    .pkFont(.label)
                    .accessibilityElement(children: .combine)
                }
                Text("pk.turns.savedNote").pkFont(.caption).pkSecondaryInk()
            }
            // Board: Continue later beside I'm done (row2, 1 : 1.3).
            PKSplitRow {
                Button { Task { working = true; await controller.continueLater(); working = false } } label: {
                    Text("pk.turns.continueLater").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pkSecondary)
                Button { Task { working = true; await controller.doneDecorating(); working = false } } label: {
                    Text("pk.turns.imDone").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pkPrimary)
                .accessibilityIdentifier("turns.imDone")
            }
            .disabled(working)
        }
        .padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
        .pkGlass(PKRadius.l)
        .padding(.horizontal, PKSpace.s)
    }
}
