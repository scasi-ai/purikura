import GroupActivities
import MessageUI
import CoreImage.CIFilterBuiltins
import PirikuraCore
import SwiftUI
import VisionKit

/// Host lobby (boards "Host lobby and invites"): the live scene, a big QR, the code, invite buttons, who's in, and
/// Start. Theme and shoot settings are the host's; Start needs at least one friend.
struct HostLobbyView: View {
    @Environment(\.themePack) private var theme
    let booth: LiveBooth
    let start: () -> Void
    let close: () -> Void
    var ringCircle: () -> Void = {}
    /// Host with nobody yet, or no network (boards 7.2+): Solo is one tap away.
    var shootSolo: () -> Void = {}
    @State private var showSettings = false
    @State private var showThemes = false
    @State private var micAsked = false
    @State private var texting = false
    /// True while a FaceTime call is active (boards "Start from a FaceTime call").
    @StateObject private var call = GroupStateObserver()

    var body: some View {
        VStack(spacing: PKSpace.s) {
            topBar
            // Board: the waiting pill top-left, music and the mic top-right.
            HStack(spacing: PKSpace.xs) {
                Label("pk.waitingFor \(booth.roster.count) \(BoothSession.maxParticipants)", glyph: "●")
                    .labelStyle(PKLabelStyle())
                    .pkFont(.label).lineLimit(1)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
                Spacer(minLength: 0)
                LobbyMusicChip()
                MicButton(booth: booth)
            }
            .controlSize(.small)
            if call.isEligibleForGroupSession, let url = booth.joinURL {
                Button {
                    Task { _ = await SharePlayCoordinator.shared.start(invite: url, roomName: String(localized: "pk.appName")) }
                } label: {
                    Label("pk.sharePlay.onCall", systemImage: "shareplay")
                        .pkFont(.bodyStrong).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liveBanner()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lobby.sharePlayBanner")
            }
            // Edge banners sit at the top, under the status row (boards §5, §8).
            ConnectionNotes(booth: booth)
            LiveScene(booth: booth).frame(maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
            if booth.soloShotCount > 0 {
                // Solo became a booth (boards "Solo becomes a booth"): shots so far stay as you, solo.
                Label {
                    booth.soloShotCount == 1 ? Text("pk.soloToGroup.one") : Text("pk.soloToGroup.many \(booth.soloShotCount)")
                } icon: { PKGlyph("＋") }
                    .pkFont(.bodyStrong)
                    .liveBanner()
            }
            // Board bottom stack: the code panel, who's in, then Start.
            if let code = booth.code {
                codePanel(code)
                NearbyAsk(hosting: true, allow: advertise)
            } else {
                ProgressView("pk.openingBooth")
            }
            RosterList(booth: booth, nearbyName: NearbyAsk.allowed && booth.code != nil
                       ? String(localized: "pk.nearby.boothOf \(booth.me.displayName)") : nil)
            PKSplitRow {
                Button(action: ringCircle) { Label("pk.circles.ring", glyph: "🔔").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                    .disabled(booth.code == nil)
                Button(action: start) { Text(LocalizedStringKey(booth.soloShotCount > 0 ? "pk.soloToGroup.continue" : "pk.startShoot")).frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .disabled(booth.roster.count < 2)
                    .accessibilityIdentifier("lobby.start")
            }
            if booth.roster.count < 2 {
                // Host with nobody yet (boards "Host with nobody yet"): the note under Start, then Solo.
                Text("pk.needAFriend.orSolo").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center)
                Button(action: shootSolo) { Label("pk.shootSolo", glyph: "🙋").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                    .accessibilityIdentifier("lobby.solo")
            }
        }
        .padding()
        .overlay {
            if case .failed = booth.status {
                // Invite with no network (boards 7.2+): Solo keeps working offline.
                let problem = booth.joinProblem ?? .offline
                LiveModal {
                    PKGlyph(problem == .offline ? "📵" : "🙅").font(.system(size: 36))
                    Text(LocalizedStringKey("pk.joinProblem." + (problem == .offline ? "offline" : "other") + ".title")).pkFont(.sectionTitle)
                    Text("pk.joinProblem.offline.body").pkFont(.caption).pkSecondaryInk()
                    PKSplitRow {
                        Button(action: close) { Text("pk.close").frame(maxWidth: .infinity) }
                            .buttonStyle(.pkSecondary)
                        Button(action: shootSolo) { Text("pk.keepShootingSolo").frame(maxWidth: .infinity) }
                            .buttonStyle(.pkPrimary)
                            .accessibilityIdentifier("lobby.keepSolo")
                    }
                }
            }
        }
        .sheet(isPresented: $showSettings) { Group { LiveSettingsSheet(booth: booth).presentationDetents([.medium]) }.pkSheet(theme) }
        .sheet(isPresented: $showThemes) { Group {
            ThemePickerView(selection: Binding(get: { booth.theme.rawValue }, set: { item in booth.setTheme(ThemePack(rawValue: item) ?? .kawaii) }))
        }.pkSheet(theme) }
        .modifier(MicAsk(booth: booth))
        .modifier(BoothPersonCards(booth: booth))
        .onChange(of: booth.code) { _, _ in advertise() }
        .onDisappear { nearby.stopAdvertising() }
    }

    /// The code panel (boards "Host lobby and invites"): the big QR on the left; the code and the invite pills beside it.
    private func codePanel(_ code: String) -> some View {
        HStack(alignment: .center, spacing: PKSpace.m) {
            if let url = booth.joinURL {
                QRImage(text: url.absoluteString).frame(width: 128, height: 128)
                    .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs, style: .continuous))
            }
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Text("pk.joinCode").pkFont(.caption).pkSecondaryInk()
                // Monospaced so 5/S and 2/Z, which the code alphabet keeps, can't be mistaken for each other.
                Text(verbatim: JoinCode.display(code)).font(PKType.code(.title))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
                    .accessibilityValue(Text(verbatim: code))
                    .accessibilityIdentifier("lobby.code")
                if let url = booth.joinURL {
                    let invite = String(localized: "pk.inviteMessage") + " " + url.absoluteString
                    // The board's pills wrap: one row when they fit, else two.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: PKSpace.xs) { lineButton(invite); messagesButton; inviteLink(url) }
                        VStack(alignment: .leading, spacing: PKSpace.xs) {
                            HStack(spacing: PKSpace.xs) { lineButton(invite); messagesButton }
                            inviteLink(url)
                        }
                    }
                    .sheet(isPresented: $texting) { MessageComposer(body: invite) { texting = false }.ignoresSafeArea() }
                    Button { Task { _ = await SharePlayCoordinator.shared.start(invite: url, roomName: String(localized: "pk.appName")) } } label: {
                        Label("pk.sharePlay", systemImage: "shareplay")
                    }
                    .buttonStyle(.pkSecondary)
                }
            }
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .pkPanel(padding: PKSpace.s)
    }

    private func lineButton(_ invite: String) -> some View {
        Button { QuickShare.lineText(invite) } label: { Text("pk.share.line") }
            .buttonStyle(.pkSecondary)
    }

    private var messagesButton: some View {
        Button { texting = true } label: { Label("pk.share.messages", glyph: "💬") }
            .buttonStyle(.pkSecondary)
            .disabled(!MFMessageComposeViewController.canSendText())
    }

    private func inviteLink(_ url: URL) -> some View {
        ShareLink(item: url, message: Text("pk.inviteMessage")) { Label("pk.invite", glyph: "⇪") }
            .buttonStyle(.pkSecondary)
    }

    /// Bonjour only after the person said yes in plain words (iPhone's own local-network prompt follows).
    private func advertise() {
        guard NearbyAsk.allowed, let code = booth.code else { return }
        nearby.advertise(name: String(localized: "pk.nearby.boothOf \(booth.me.displayName)"), code: code)
    }

    @State private var nearby = NearbyBooths()

    private var topBar: some View {
        HStack(spacing: PKSpace.xs) {
            LeaveButton(isHost: booth.isHost, close: close)
            Spacer()
            Button { showThemes = true } label: { Label("pk.theme", glyph: "🎨") }.buttonStyle(.pkSecondary)
                .accessibilityLabel(Text("pk.theme"))
            Button { showSettings = true } label: { Label("pk.toolShort.settings", glyph: "⚙︎") }.buttonStyle(.pkSecondary)
                .accessibilityLabel(Text("pk.shootSettings"))
        }
        .controlSize(.small)
    }
}

/// ♪ Music on or off in the host lobby (boards "Host lobby and invites"). It plays on the host's phone only, through
/// the call's audio session, and stops when the lobby closes.
struct LobbyMusicChip: View {
    @State private var on = BoothMusic.shared.playing

    var body: some View {
        Button {
            on.toggle()
            if on { BoothMusic.shared.start(keepSession: true) } else { BoothMusic.shared.stop() }
        } label: {
            Label("pk.music", glyph: on ? "♪" : "🔇")
                .pkFont(.label)
        }
        .buttonStyle(.pkSecondary)
        .accessibilityValue(Text(LocalizedStringKey(on ? "pk.on" : "pk.off")))
        .accessibilityIdentifier("lobby.music")
        .onDisappear { BoothMusic.shared.stop() }
    }
}

/// Guest: type the code, scan the QR, then "I'm in" with the microphone asked in plain words (§5).
struct JoinBoothView: View {
    var defaultName = ""
    /// Code, name, and whether the code was typed (a typed code that fails is wrong; a scanned one has expired).
    let join: (String, String, Bool) -> Void
    let close: () -> Void
    @State private var code = ""
    @State private var pending: String?
    @State private var pendingTyped = true
    @State private var name = ""
    @FocusState private var codeFocused: Bool
    @State private var scanning = false
    @State private var nearby = NearbyBooths()
    @Environment(\.themePack) private var theme

    /// A booth code from an invite link: straight to the name step.
    var linkCode: String? = nil

    var body: some View {
        Group {
            if let pending { nameStep(pending) } else { codeStep }
        }
        .onAppear { if pending == nil, let linkCode { go(linkCode) } }
    }

    /// Your name and I'm in (boards 7.2+ "Your name and I'm in"): Pino fills the screen; the name panel sits at the
    /// bottom with its caption, the field, the duplicate-name hint and I'm in.
    private func nameStep(_ code: String) -> some View {
        VStack(spacing: PKSpace.s) {
            HStack { Button { pending = nil } label: { Label("pk.back", glyph: "‹") }.buttonStyle(.pkSecondary).controlSize(.small); Spacer() }
            Pino(pose: .wave, size: 120)
                .frame(maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Text("pk.yourName").pkFont(.caption).pkSecondaryInk()
                TextField("pk.yourName", text: $name)
                    .pkField()
                    .accessibilityIdentifier("join.name")
                Text("pk.yourNameHint").pkFont(.caption).pkSecondaryInk()
                Button { join(code, name.trimmingCharacters(in: .whitespaces).isEmpty ? defaultName : name, pendingTyped) } label: {
                    Label("pk.imIn", glyph: "🙌").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pkPrimary)
                .accessibilityIdentifier("join.imIn")
                .padding(.top, PKSpace.xxs)
            }
            .pkPanel()
        }
        .padding()
        .onAppear { if name.isEmpty { name = defaultName } }
    }

    private func go(_ c: String, typed: Bool = false) { pendingTyped = typed; pending = c }

    /// Six boxes for the code (boards 7.2 `.field` boxes, a wider gap after the third), typed through one hidden field.
    private var codeBoxes: some View {
        let chars = Array(code.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(6))
        return ZStack {
            TextField("", text: $code)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .focused($codeFocused)
                .opacity(0.02)
                .accessibilityLabel(Text("pk.enterCode"))
                .accessibilityIdentifier("join.code")
            HStack(spacing: PKSpace.xxs) {
                ForEach(0..<6, id: \.self) { k in
                    let box = RoundedRectangle(cornerRadius: PKRadius.s, style: .continuous)
                    Text(verbatim: k < chars.count ? String(chars[k]) : "")
                        .pkFont(.headline)
                        .foregroundStyle(theme.ink)
                        .frame(width: 44, height: 52)
                        .background(theme.field, in: box)
                        .overlay(box.strokeBorder(k == chars.count && codeFocused ? theme.pop : theme.chipSoft,
                                                  lineWidth: k == chars.count && codeFocused ? 2.5 : 1))
                        .padding(.leading, k == 3 ? PKSpace.xs : 0)
                }
            }
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { codeFocused = true }
    }

    /// Join a booth (boards "Join a booth"): the title, the code panel, Scan a QR, then the nearby booths panel.
    private var codeStep: some View {
        VStack(spacing: PKSpace.s) {
            HStack { Button("pk.close", action: close).buttonStyle(.pkSecondary).controlSize(.small); Spacer() }
            Text("pk.joinBooth").pkFont(.title).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Text("pk.enterCode").pkFont(.caption).pkSecondaryInk()
                codeBoxes
                Button { if let c = JoinCode.normalise(code) { go(c, typed: true) } } label: { Text("pk.join").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .disabled(JoinCode.normalise(code) == nil)
                    .padding(.top, PKSpace.xxs)
            }
            .pkPanel()
            if DataScannerViewController.isSupported {
                Button { scanning = true } label: { Label("pk.scanQR", glyph: "⌗").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
            }
            NearbyAsk(hosting: false) { nearby.browse() }
            if !nearby.found.isEmpty {
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    Text("pk.nearby").pkFont(.caption).pkSecondaryInk()
                    ForEach(nearby.found) { booth in
                        // A row: 📶 the booth's name on the left, a Join pill on the right.
                        Button { go(booth.code) } label: {
                            HStack(spacing: PKSpace.xs) {
                                Label { Text(verbatim: booth.name) } icon: { PKGlyph("📶") }
                                    .labelStyle(PKLabelStyle())
                                    .pkFont(.bodyStrong).foregroundStyle(theme.ink).lineLimit(1)
                                Spacer(minLength: PKSpace.xs)
                                Text("pk.join").pkChip(selected: true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pkPanel()
            }
            Spacer(minLength: 0)
        }
        .padding()
        .onAppear { if NearbyAsk.allowed { nearby.browse() } }
        .onDisappear { nearby.stopBrowsing() }
        .fullScreenCover(isPresented: $scanning) { Group {
            QRScanScreen(found: { text in
                scanning = false
                if let url = URL(string: text), let c = JoinCode.fromLink(url) { go(c) } else if let c = JoinCode.normalise(text) { go(c) }
            }, typeInstead: {
                scanning = false
                codeFocused = true
            })
            .environment(\.themePack, theme)
        }.pkSheet(theme) }
        .onAppear { codeFocused = true }
    }
}

/// The microphone asked in plain words before iOS asks (boards 7.2): talk, or join listening only. Asked once per
/// install; after that the app goes straight to the system state.
struct MicAsk: ViewModifier {
    @Environment(\.themePack) private var theme
    let booth: LiveBooth
    @AppStorage("pk.micAsked") private var asked = false
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .task {
                if asked { booth.micOn = await LiveBooth.requestMicrophone() } else { showing = true }
            }
            .sheet(isPresented: $showing) { Group {
                // Boards "Microphone, asked at I'm in": the glyph, the title, the plain words, then Turn on over
                // Join listening only, centred.
                VStack(spacing: PKSpace.s) {
                    PKGlyph("🎙").font(.system(size: 42))
                    Text("pk.mic.title").pkFont(.headline).multilineTextAlignment(.center)
                    Text("pk.mic.body").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center)
                    Button {
                        asked = true; showing = false
                        Task { booth.micOn = await LiveBooth.requestMicrophone() }
                    } label: { Text("pk.mic.turnOn").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("mic.turnOn")
                    Button { asked = true; showing = false; booth.micOn = false } label: { Text("pk.mic.listen").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                }
                .padding(PKSpace.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .presentationDetents([.medium])
                .interactiveDismissDisabled()
            }.pkSheet(theme) }
    }
}

/// Leave with a confirmation (boards 7.2+): guests can stay or leave; the host ends the booth for everyone.
struct LeaveButton: View {
    let isHost: Bool
    let close: () -> Void
    @State private var asking = false

    var body: some View {
        Button("pk.leave", role: .destructive) { asking = true }
            .buttonStyle(.pkSecondary)
            .confirmationDialog(Text(LocalizedStringKey(isHost ? "pk.leave.hostTitle" : "pk.leave.title")), isPresented: $asking, titleVisibility: .visible) {
                Button(LocalizedStringKey(isHost ? "pk.leave.endForEveryone" : "pk.leave.confirm"), role: .destructive, action: close)
                Button("pk.leave.stay", role: .cancel) {}
            }
    }
}

/// Group poses for Shoot Together (boards 7.3+): everyone copies Piri.
enum GroupPoses {
    struct Pose {
        let title: LocalizedStringKey
        let piri: Pino.Pose
        /// Two neighbours each make half of it, on their own phones (boards "Cross-phone pose").
        var pair = false
    }
    static let list: [Pose] = [
        Pose(title: "pk.gpose.peace", piri: .peace), Pose(title: "pk.gpose.heart", piri: .heart),
        Pose(title: "pk.gpose.wave", piri: .wave), Pose(title: "pk.gpose.lean", piri: .peace),
        Pose(title: "pk.gpose.backToBack", piri: .wave), Pose(title: "pk.gpose.halfHeart", piri: .heart, pair: true),
        Pose(title: "pk.gpose.surprised", piri: .wave), Pose(title: "pk.gpose.free", piri: .peace),
    ]

    static func current(_ shot: Int?) -> Pose? { shot.map { list[$0 % list.count] } }

    /// The two people making half a heart each for this shot, if it's a pair pose and two are in.
    @MainActor static func pair(for booth: LiveBooth) -> (left: PirikuraCore.Participant, right: PirikuraCore.Participant)? {
        guard current(booth.shot)?.pair == true,
              let ids = SceneLayout.halfHeartPair(booth.scenePlacements.map(\.place)),
              let left = booth.roster.first(where: { $0.id == ids.left }),
              let right = booth.roster.first(where: { $0.id == ids.right }) else { return nil }
        return (left, right)
    }
}

/// Where the half-heart joins between the two neighbours, as a dashed outline over the live scene.
struct HalfHeartGuide: View {
    let booth: LiveBooth

    var body: some View {
        GeometryReader { box in
            if let pair = GroupPoses.pair(for: booth),
               let l = booth.scenePlacements.first(where: { $0.id == pair.left.id })?.place,
               let r = booth.scenePlacements.first(where: { $0.id == pair.right.id })?.place {
                let width = max(60, abs(r.centerX - l.centerX) * box.size.width * 0.9)
                HeartShape()
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 6]))
                    .frame(width: width, height: width * 0.8)
                    .position(x: (l.centerX + r.centerX) / 2 * box.size.width,
                              y: (min(l.bottomY, r.bottomY) - 0.42) * box.size.height)
                    .shadow(color: .black.opacity(0.25), radius: 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height, x = rect.minX, y = rect.minY
        p.move(to: CGPoint(x: x + w * 0.5, y: y + h))
        p.addCurve(to: CGPoint(x: x, y: y + h * 0.3), control1: CGPoint(x: x + w * 0.2, y: y + h * 0.75), control2: CGPoint(x: x, y: y + h * 0.55))
        p.addArc(center: CGPoint(x: x + w * 0.25, y: y + h * 0.3), radius: w * 0.25, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addArc(center: CGPoint(x: x + w * 0.75, y: y + h * 0.3), radius: w * 0.25, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addCurve(to: CGPoint(x: x + w * 0.5, y: y + h), control1: CGPoint(x: x + w, y: y + h * 0.55), control2: CGPoint(x: x + w * 0.8, y: y + h * 0.75))
        return p
    }
}

/// Live shoot: the composited group on every phone (§4), the synced countdown, and mute always reachable.
struct LiveShootView: View {
    let booth: LiveBooth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            shooting
            if let index = booth.looking { LiveLook(booth: booth, index: index).transition(.opacity) }
            if booth.flashing {
                // White flash at zero on every phone; Reduce Motion gets a soft fade (boards "Flash").
                Color.white.ignoresSafeArea()
                    .opacity(reduceMotion ? 0.35 : 0.92)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.4 : 0.12), value: booth.flashing)
        .animation(.easeInOut(duration: 0.2), value: booth.looking)
        .modifier(PhysicalShutter { booth.shutterTapped() })
        .modifier(ScreenFlash(camera: booth.camera))
        .modifier(BoothPersonCards(booth: booth))
    }

    private var shooting: some View {
        ZStack {
            GeometryReader { box in
                LiveScene(booth: booth)
                    .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                        // The host moves whoever is under the finger; everyone else moves themselves (boards 7.3+).
                        let w = max(1, box.size.width), h = max(1, box.size.height)
                        let hit = SceneLayout.person(at: value.startLocation.x / w, in: booth.scenePlacements.map(\.place))
                        let target = booth.isHost ? (hit ?? booth.me.id) : booth.me.id
                        booth.place(target, x: min(0.95, max(0.05, value.location.x / w)),
                                    front: SceneLayout.front(afterDrag: value.translation.height / h, was: booth.pins[target]?.front))
                    })
            }
            .ignoresSafeArea()
            // Boards 7.3 (group): the pose card across the top, the guidance pill under it, the countdown in the
            // middle, the mic bottom-left and ⚙︎ bottom-right.
            VStack(spacing: PKSpace.s) {
                if let shot = booth.shot {
                    // Pino acts out the group pose (boards 7.3, group).
                    let pose = GroupPoses.list[shot % GroupPoses.list.count]
                    let pair = GroupPoses.pair(for: booth)
                    HStack(spacing: PKSpace.s) {
                        Pino(pose: pose.piri, size: 72)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("pk.poseOf \(shot + 1) \(booth.settings.shotCount)").pkFont(.caption).pkSecondaryInk()
                            Text(pose.title).pkFont(.headline)
                            if let pair {
                                // "Mei + Ren" (boards "Cross-phone pose"): who makes each half.
                                Text("pk.halfHeart.pair \(pair.left.displayName) \(pair.right.displayName)").pkFont(.label)
                            } else {
                                Text("pk.copyPiri").pkFont(.caption).pkSecondaryInk()
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .pkPanel(padding: PKSpace.s)
                    .accessibilityElement(children: .combine)
                }
                if let guide = booth.guidance { GuidancePill(booth: booth, person: guide.person, hint: guide.hint) }
                if let wait = booth.stillWait { LatePhotoBanner(booth: booth, late: wait.late, seconds: wait.seconds) }
                // Edge banners sit at the top (boards §5, §8: slow, left, warm, muted by the host, call paused).
                ConnectionNotes(booth: booth)
                Spacer()
                if let count = booth.countdown {
                    Text(verbatim: "\(count)").popLettering(160)
                } else if booth.awaitingShutter, booth.looking == nil {
                    ShutterWait(booth: booth)
                }
                Spacer()
                if booth.isHost, let ask = booth.redoAsk {
                    VStack(spacing: PKSpace.xs) {
                        Text("pk.redoAsk \(ask.person) \(ask.shot + 1)").pkFont(.bodyStrong)
                        PKSplitRow {
                            Button { booth.dismissRedo() } label: { Text("pk.keepIt").frame(maxWidth: .infinity) }
                                .buttonStyle(.pkSecondary)
                            Button { booth.redo(ask.shot) } label: { Text("pk.redoShot \(ask.shot + 1)").frame(maxWidth: .infinity) }
                                .buttonStyle(.pkPrimary)
                        }
                    }
                    .pkPanel(padding: PKSpace.s)
                } else if !booth.isHost, let shot = booth.shot, shot > 0, booth.countdown == nil {
                    Button("pk.askRedo \(shot)") { booth.askRedo(shot - 1) }.buttonStyle(.pkSecondary)
                }
                if (booth.shot ?? 0) == 0, booth.countdown == nil, booth.redoAsk == nil {
                    DragSteps(isHost: booth.isHost)
                } else {
                    Text("pk.dragYourself").pkFont(.caption)
                }
                HStack(alignment: .bottom) {
                    MicButton(booth: booth)
                    Spacer()
                    LiveEffectsButton(camera: booth.camera)
                }
            }
            .padding()
        }
    }
}

/// Waiting for the shutter (boards "Shoot settings"): the host's shutter button in tap mode, who takes it on guests, or
/// the ✌️ / smile cue on every phone.
struct ShutterWait: View {
    let booth: LiveBooth
    @Environment(\.themePack) private var theme

    var body: some View {
        switch booth.settings.shutter {
        case .tap:
            if booth.isHost {
                Button(action: booth.shutterTapped) {
                    Circle().fill(.white).frame(width: 84, height: 84)
                        .overlay(Circle().strokeBorder(theme.pop, lineWidth: 5).padding(PKSpace.xxs))
                }
                .accessibilityLabel(Text("pk.takePhoto"))
                .accessibilityIdentifier("live.shutter")
            } else {
                Text("pk.shutter.hostTaps \(booth.hostName)").popLettering(30).multilineTextAlignment(.center)
            }
        case .pose:
            Text("pk.cue.peace").popLettering(34).multilineTextAlignment(.center)
        case .smile:
            Text("pk.cue.smile").popLettering(34).multilineTextAlignment(.center)
        case .auto:
            EmptyView()
        }
    }
}

/// How to move in the scene (boards "Move yourself in the scene"), shown before the first shot.
struct DragSteps: View {
    let isHost: Bool
    @Environment(\.themePack) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            step(1, "pk.drag.step1")
            step(2, isHost ? "pk.drag.step2.host" : "pk.drag.step2")
        }
        .padding(PKSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pkGlass(PKRadius.m)
        .accessibilityElement(children: .combine)
    }

    private func step(_ n: Int, _ key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PKSpace.xs) {
            Text(verbatim: "\(n)").pkFont(.label).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(Circle().fill(theme.pop))
            Text(LocalizedStringKey(key)).pkFont(.label)
        }
    }
}

/// Waiting for a late photo (boards 7.3+): who the shot is waiting for and how long, then they're patched in.
struct LatePhotoBanner: View {
    let booth: LiveBooth
    let late: [UUID]
    let seconds: Int

    var body: some View {
        let names = late.compactMap { id in booth.roster.first { $0.id == id }?.displayName }.formatted(.list(type: .and))
        VStack(alignment: .leading, spacing: 3) {
            Label { Text("pk.stillWait \(names) \(seconds)") } icon: { PKGlyph("◔") }
                .pkFont(.bodyStrong)
            Text("pk.stillWait.note \(names)").pkFont(.caption).pkSecondaryInk()
        }
        .liveBanner()
        .accessibilityElement(children: .combine)
    }
}

/// Guidance that names one person (boards 7.3 group: "↘ Hana: move closer"), on every phone.
struct GuidancePill: View {
    let booth: LiveBooth
    let person: UUID
    let hint: FramingHint

    var body: some View {
        let name = person == booth.me.id ? String(localized: "pk.you")
            : (booth.roster.first { $0.id == person }?.displayName ?? "")
        Label { label(name) } icon: { PKGlyph(glyph) }
            .labelStyle(PKLabelStyle())
            .pkFont(.label)
            .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.updatesFrequently)
            .animation(.easeInOut(duration: 0.2), value: hint)
    }

    private func label(_ name: String) -> Text {
        switch hint {
        case .closer: Text("pk.guide.closer \(name)")
        case .back: Text("pk.guide.back \(name)")
        case .stepLeft: Text("pk.guide.stepLeft \(name)")
        case .stepRight: Text("pk.guide.stepRight \(name)")
        }
    }

    /// The board's arrow glyphs ("↘ Hana: move closer").
    private var glyph: String {
        switch hint {
        case .closer: "↘"
        case .back: "↖"
        case .stepLeft: "←"
        case .stepRight: "→"
        }
    }
}

/// The two-second look (boards 7.3 "Two-second look", 7.3+ "Exactly two people"): the shot just taken, "✓ 2 / 6", and
/// the strip so far along the bottom on every phone. Tapping a shot redoes it on the host, or asks the host on a guest.
struct LiveLook: View {
    let booth: LiveBooth
    let index: Int
    @Environment(\.themePack) private var theme

    var body: some View {
        let total = booth.settings.shotCount
        let done = booth.shots.count
        ZStack {
            theme.background.ignoresSafeArea()
            if let data = booth.shots[index], let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                    .accessibilityLabel(Text("pk.look.shot \(index + 1)"))
            }
            VStack(spacing: PKSpace.s) {
                HStack {
                    Group {
                        if booth.roster.count == 2 {
                            Text("pk.shotsDone.people \(done) \(total) \(booth.roster.count)")
                        } else {
                            Text("pk.shotsDone \(done) \(total)")
                        }
                    }
                    .pkFont(.label)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
                    Spacer()
                }
                Spacer()
                Text("pk.nice").popLettering(44)
                Spacer()
                Text(LocalizedStringKey(booth.isHost ? "pk.look.tapToRedo.host" : "pk.look.tapToRedo.guest"))
                    .pkFont(.label).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: PKSpace.xs) {
                    ForEach(0..<total, id: \.self) { k in thumb(k) }
                }
                .padding(PKSpace.xs).pkGlass(PKRadius.m)
            }
            .padding()
        }
    }

    @ViewBuilder
    private func thumb(_ k: Int) -> some View {
        let image = booth.shots[k].flatMap { UIImage(data: $0) }
        Button {
            guard image != nil else { return }
            if booth.isHost { booth.redo(k) } else { booth.askRedo(k) }
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: PKRadius.xs).fill(theme.chip)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 9, weight: .heavy))
                        .padding(3).background(Circle().fill(theme.chip)).foregroundStyle(theme.ink).padding(3)
                } else {
                    Text(verbatim: "\(k + 1)").pkFont(.micro).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 56)
            .overlay(RoundedRectangle(cornerRadius: PKRadius.xs).strokeBorder(theme.pop, lineWidth: k == index ? 2.5 : 0))
            .clipped()
        }
        .buttonStyle(.plain)
        .disabled(image == nil)
        .accessibilityLabel(booth.isHost ? Text("pk.redoShot \(k + 1)") : Text("pk.look.askRedoShot \(k + 1)"))
    }
}

/// The scene: on the host, its own composite; on guests, the host's composite as it arrives.
struct LiveScene: View {
    let booth: LiveBooth
    /// Name tags under each person (boards "Guest lobby", "Move yourself in the scene").
    var tags = true
    @Environment(\.themePack) private var theme

    var body: some View {
        ZStack {
            theme.background
            if let image = booth.composite {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .overlay { if tags { NameTags(booth: booth) } }
                    .overlay { HalfHeartGuide(booth: booth) }
            } else {
                Pino(pose: .wave, size: 80)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: PKRadius.m))
        .accessibilityLabel(Text("pk.liveScene \(booth.roster.count)"))
    }
}

/// A small name pill at each person's feet in the live scene, laid out with the same slots as the composite.
struct NameTags: View {
    let booth: LiveBooth
    @Environment(\.themePack) private var theme

    var body: some View {
        GeometryReader { box in
            ForEach(booth.scenePlacements) { entry in
                Button { booth.cardPerson = entry.person } label: {
                    HStack(spacing: 3) {
                        // A muted badge on friends who are muted (boards "Muted by the host").
                        if booth.muted.contains(entry.id) { PKGlyph("🔇") }
                        Text(verbatim: entry.person.displayName)
                    }
                }
                    .buttonStyle(.plain)
                    .pkFont(.micro).lineLimit(1)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(theme.chip))
                    .overlay(Capsule().strokeBorder(theme.pop, lineWidth: 1.5)) // board `.nametag`
                    .foregroundStyle(theme.ink)
                    .opacity(booth.slowPeople.contains(entry.id) ? 0.5 : 1)
                    .position(x: entry.place.centerX * box.size.width,
                              y: min(box.size.height - 12, entry.place.bottomY * box.size.height + (entry.place.backRow ? -6 : 4)))
            }
        }
        // Only the tags take taps (they open the person card); the rest of the scene still drags.
        .accessibilityHidden(true)
    }
}

/// Who's in (boards "Host lobby and invites"): a dot and the name on the left, Host ✓ / In ✓ on the right, and the
/// nearby note under the list.
struct RosterList: View {
    let booth: LiveBooth
    /// "Nearby phones see this as Aoi's booth", on the host once nearby is allowed.
    var nearbyName: String? = nil
    @Environment(\.themePack) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            ForEach(booth.roster) { person in
                HStack(spacing: PKSpace.xs) {
                    Circle().fill(theme.pop).frame(width: 12, height: 12)
                    Button { booth.cardPerson = person } label: {
                        Text(verbatim: person.displayName).pkFont(.bodyStrong).foregroundStyle(theme.ink).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("pk.person.open"))
                    if let handle = person.handle { Text(verbatim: handle).pkFont(.caption).pkSecondaryInk().lineLimit(1) }
                    Spacer(minLength: PKSpace.xs)
                    if person.id != booth.me.id, !booth.sameRoom.isEmpty { voiceState(person) }
                    if booth.muted.contains(person.id) { PKGlyph("🔇") }
                    if let host = booth.hostPerson {
                        (Text(LocalizedStringKey(person.id == host ? "pk.roster.host" : "pk.roster.in")) + Text(verbatim: " ✓"))
                            .pkFont(.caption).pkSecondaryInk().lineLimit(1)
                    }
                    if booth.isHost, person.id != booth.me.id {
                        Menu {
                            Button("pk.mutePerson") { booth.mute(person.id) }
                            Button(LocalizedStringKey(booth.sameRoom.contains(person.id) ? "pk.notSameRoom" : "pk.sameRoom")) {
                                booth.setSameRoom(person.id, !booth.sameRoom.contains(person.id))
                            }
                            Button("pk.removePerson", role: .destructive) { booth.remove(person.id) }
                        } label: { Label("pk.toolShort.manage", glyph: "•••").labelStyle(PKLabelStyle()).pkFont(.label) }
                    }
                }
            }
            if !booth.sameRoom.isEmpty {
                Text("pk.voice.sameRoom.headphones").pkFont(.caption).pkSecondaryInk()
            }
            if let nearbyName {
                Text("pk.layout.nearbySeen \(nearbyName)").pkFont(.caption).pkSecondaryInk()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pkPanel(padding: PKSpace.s)
    }

    /// Two in one room, one elsewhere (boards §5): voice off between same-room friends, with a headphones override.
    @ViewBuilder
    private func voiceState(_ person: PirikuraCore.Participant) -> some View {
        if booth.sameRoom.contains(person.id) {
            Text("pk.voice.sameRoom.off").pkFont(.micro).pkSecondaryInk()
            Toggle(isOn: Binding(get: { booth.voiceAnyway.contains(person.id) }, set: { booth.setVoiceAnyway(person.id, $0) })) {
                Text("pk.voice.sameRoom.override \(person.displayName)")
            }
            .labelsHidden()
            .fixedSize()
        } else {
            Text("pk.voice.elsewhere").pkFont(.micro).pkSecondaryInk()
            PKGlyph("🔊").pkFont(.caption)
        }
    }
}

/// One obvious mute button on glass, with a red dot whenever the microphone is live (§5).
struct MicButton: View {
    let booth: LiveBooth
    @Environment(\.themePack) private var theme

    var body: some View {
        HStack(spacing: PKSpace.xs) {
            Button { booth.toggleMic() } label: {
                Label(LocalizedStringKey(booth.micOn ? "pk.toolShort.micOn" : "pk.toolShort.muted"), glyph: booth.micOn ? "🎙" : "🔇")
                    .pkFont(.label)
                    .overlay(alignment: .topTrailing) { if booth.micOn { Circle().fill(theme.danger).frame(width: 8, height: 8).offset(x: 4, y: -4) } }
            }
            .buttonStyle(.pkSecondary)
            .accessibilityLabel(Text(LocalizedStringKey(booth.micOn ? "pk.micLive" : "pk.micOff")))
            .accessibilityIdentifier("live.mic")
            if !booth.micOn, booth.listeningOnly {
                // Listening only (boards "Listening only and same room"): the pill sits after the mic, as on the board.
                Text("pk.voice.listeningOnly").pkFont(.label).lineLimit(1)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
            }
        }
    }
}

/// Voice states (boards §5): muted by the host, a call pausing voice, and the audio route with a switch.
struct VoiceBanners: View {
    let booth: LiveBooth

    var body: some View {
        if booth.muted.contains(booth.me.id) {
            Label { Text("pk.voice.mutedBy \(booth.hostName)") } icon: { PKGlyph("🔇") }
                .labelStyle(PKLabelStyle())
                .pkFont(.bodyStrong)
                .liveBanner()
        }
        if booth.voicePaused {
            VStack(alignment: .leading, spacing: 3) {
                Label("pk.voice.callPaused", glyph: "📞").pkFont(.bodyStrong)
                Text("pk.voice.callPaused.note").pkFont(.caption).pkSecondaryInk()
            }
            .liveBanner()
            .accessibilityElement(children: .combine)
        }
        if let phones = booth.headphones {
            HStack {
                Spacer()
                Button(action: booth.switchAudioRoute) {
                    if booth.onSpeakerOverride {
                        Label { Text("pk.voice.route.speaker \(phones)") } icon: { PKGlyph("🔊") }
                    } else {
                        Label { Text("pk.voice.route.phones \(phones)") } icon: { PKGlyph("🎧") }
                    }
                }
                .buttonStyle(.pkSecondary)
                .controlSize(.small)
                .accessibilityIdentifier("live.audioRoute")
            }
        }
    }
}

/// Over every Shoot Together screen, rakugaki included (boards §8): the host-dropped hold as a centred countdown, and
/// Reconnecting… when this phone's own connection drops.
struct LiveHoldOverlay: View {
    let booth: LiveBooth

    var body: some View {
        Group {
            if booth.reconnecting {
                LiveModal {
                    ProgressView().controlSize(.large)
                    Label("pk.reconnecting", glyph: "◌").labelStyle(PKLabelStyle()).pkFont(.sectionTitle)
                    Text("pk.reconnecting.note").pkFont(.caption).pkSecondaryInk()
                }
            } else if let hold = booth.hostHold {
                LiveModal {
                    Text(verbatim: "0:\(String(format: "%02d", hold))").popLettering(56)
                        .contentTransition(.numericText(countsDown: true))
                        .accessibilityLabel(Text("pk.hostGone.seconds \(hold)"))
                    Text("pk.hostGone.title \(booth.hostName)").pkFont(.sectionTitle)
                    Text("pk.hostGone.note \(booth.hostName)").pkFont(.caption).pkSecondaryInk()
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: booth.reconnecting)
        .animation(.easeInOut(duration: 0.25), value: booth.hostHold)
    }
}

/// Calm notes instead of freezing (§4, §8): a slow friend, a dropped host.
struct ConnectionNotes: View {
    let booth: LiveBooth

    var body: some View {
        let slow = booth.peerStates.values.contains(.slow)
        let dropped = booth.peerStates.values.contains(.dropped)
        VoiceBanners(booth: booth)
        if let notice = booth.notice {
            // A guest leaves or comes back (boards "A guest leaves"): a banner at the top.
            Label { Text(verbatim: notice) } icon: { PKGlyph("👋") }
                .labelStyle(PKLabelStyle())
                .pkFont(.bodyStrong)
                .liveBanner()
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if booth.hostWarm {
            // Host phone hot or low battery (boards §8): the preview slows down; photos stay full quality.
            VStack(alignment: .leading, spacing: 2) {
                Label {
                    if booth.isHost {
                        Text(LocalizedStringKey(booth.hot ? "pk.notice.hot" : "pk.notice.lowBattery"))
                    } else {
                        Text("pk.notice.hostWarm \(booth.hostName)")
                    }
                } icon: { PKGlyph(booth.isHost && !booth.hot ? "🔋" : "🌡") }
                .pkFont(.bodyStrong)
                Text("pk.notice.warm.detail").pkFont(.caption).pkSecondaryInk()
            }
            .liveBanner()
            .accessibilityElement(children: .combine)
        }
        if booth.extraInFrame {
            // No clean cut-out (boards §8): someone else, a pet or a busy background in this phone's frame.
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Text("pk.extraPerson").pkFont(.bodyStrong)
                PKSplitRow {
                    Button { booth.hideOthersInFrame() } label: { Text("pk.hideThem").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("live.hideOthers")
                    Button { booth.keepOthersInFrame() } label: { Text("pk.withMe").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary)
                }
                Text("pk.extraPerson.live").pkFont(.caption).pkSecondaryInk()
            }
            .liveBanner()
        }
        let slowNames = booth.roster.filter { booth.slowPeople.contains($0.id) && $0.id != booth.me.id }.map(\.displayName)
        if !slowNames.isEmpty {
            // Slow connection, named (boards §8 "Slow connection").
            let names = slowNames.formatted(.list(type: .and))
            VStack(alignment: .leading, spacing: 2) {
                Label { Text("pk.slow.named \(names)") } icon: { PKGlyph("◔") }
                    .pkFont(.bodyStrong)
                Text("pk.slow.catchUp \(names)").pkFont(.caption).pkSecondaryInk()
            }
            .liveBanner()
            .accessibilityElement(children: .combine)
        } else if booth.hostHold == nil, !booth.reconnecting, slow || dropped {
            Label(LocalizedStringKey(dropped ? "pk.someoneDropped" : "pk.someoneSlow"), glyph: "◔")
                .labelStyle(PKLabelStyle())
                .pkFont(.bodyStrong)
                .liveBanner()
        }
    }
}

struct LiveSettingsSheet: View {
    let booth: LiveBooth
    @State private var settings = BoothSettings()

    var body: some View {
        Form {
            Section {
                Picker("pk.countdown", selection: $settings.countdown) { ForEach(BoothSettings.countdowns, id: \.self) { Text(verbatim: "\($0) s").tag($0) } }
                if booth.output == .postcard {
                    // A postcard booth takes one shot (boards: Postcard → Start a booth).
                    Text("pk.postcard.oneShot")
                } else {
                    Picker("pk.shots", selection: $settings.shotCount) { ForEach(Array(BoothSettings.shotCounts), id: \.self) { Text(verbatim: "\($0)").tag($0) } }
                }
                // Auto, tap, ✌️ or smile (boards "Shoot settings"); the host's choice for everyone.
                Picker("pk.shutter", selection: $settings.shutter) {
                    ForEach(BoothSettings.Shutter.allCases, id: \.self) { Text(LocalizedStringKey("pk.shutter." + $0.rawValue)).tag($0) }
                }
                .accessibilityIdentifier("live.settings.shutter")
                Picker("pk.rakugakiTime", selection: Binding(get: { settings.rakugakiSeconds ?? 120 }, set: { settings.rakugakiSeconds = $0 })) {
                    ForEach([90, 120, 180], id: \.self) { Text(verbatim: "\($0) s").tag($0) }
                }
            } header: {
                Text("pk.shootSettings.host")
            } footer: {
                // The pick-six note: with 7 or 8 shots each person picks six for their sheet.
                if booth.output == .sheet { Text("pk.pickSix.note") }
            }
            .panelRows()
        }
        .purikuraForm()
        .onAppear { settings = booth.settings }
        .onChange(of: settings) { _, value in booth.update(settings: value) }
    }
}

struct QRImage: View {
    let text: String

    var body: some View {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        let image = filter.outputImage.flatMap { GPU.context.createCGImage($0.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), from: $0.extent.applying(CGAffineTransform(scaleX: 8, y: 8))) }
        return Group {
            if let image { Image(decorative: image, scale: 1).interpolation(.none).resizable().padding(PKSpace.xs).background(.white) }
        }
        .accessibilityLabel(Text("pk.qrCode"))
    }
}

/// Scan a QR (boards 7.2+): the camera with a square frame to aim at, a way back, and "Type the code instead".
struct QRScanScreen: View {
    let found: (String) -> Void
    @Environment(\.themePack) private var theme
    let typeInstead: () -> Void

    var body: some View {
        ZStack {
            JoinQRScanner(found: found).ignoresSafeArea()
            GeometryReader { box in
                let side = min(box.size.width, box.size.height) * 0.62
                ZStack {
                    Rectangle().fill(theme.scrim)
                        .mask {
                            Rectangle()
                                .overlay { RoundedRectangle(cornerRadius: PKRadius.l).frame(width: side, height: side).blendMode(.destinationOut) }
                                .compositingGroup()
                        }
                    RoundedRectangle(cornerRadius: PKRadius.l).strokeBorder(.white, lineWidth: 3).frame(width: side, height: side)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            VStack {
                HStack {
                    Button(action: typeInstead) { Label("pk.back", glyph: "‹") }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("scan.back")
                    Spacer()
                }
                Spacer()
                VStack(spacing: PKSpace.xs) {
                    Text("pk.scan.aim").pkFont(.bodyStrong)
                    Button(action: typeInstead) { Text("pk.scan.typeInstead").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("scan.typeInstead")
                }
                .padding(PKSpace.m).pkGlass(PKRadius.l)
            }
            .padding()
        }
    }
}

struct JoinQRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        init(found: @escaping (String) -> Void) { self.found = found }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue { found(text); return }
            }
        }
    }
}

/// Guest waiting in the lobby: the live scene, who's here, and mute. The host starts the shoot.
struct GuestLobbyView: View {
    let booth: LiveBooth
    let close: () -> Void
    /// "Try another code": back to the code boxes (boards 7.2+ "Can't join").
    var tryAnother: (() -> Void)? = nil
    @State private var micAsked = false

    var body: some View {
        VStack(spacing: PKSpace.s) {
            // Board: "Aoi's booth · 3 people" top-left; Leave is the app's own way out, top-right.
            HStack(spacing: PKSpace.xs) {
                Group {
                    if let host = booth.knownHostName { Text("pk.boothPeople \(host) \(booth.roster.count)") } else { Text("pk.connecting") }
                }
                    .pkFont(.label).lineLimit(1)
                    .padding(.horizontal, PKSpace.s).padding(.vertical, PKSpace.xs).pkGlass(PKRadius.pill)
                Spacer(minLength: 0)
                LeaveButton(isHost: booth.isHost, close: close)
                    .controlSize(.small)
            }
            // Edge banners sit at the top (boards §5, §8).
            ConnectionNotes(booth: booth)
            LiveScene(booth: booth).frame(maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
            switch booth.status {
            case .connecting: ProgressView("pk.connecting")
            case .failed: Text("pk.joinFailed").pkFont(.sectionTitle).multilineTextAlignment(.center).hidden()
            case .ended: Text("pk.boothEnded").pkFont(.sectionTitle)
            case .lobby: Text("pk.waitingForHost").pkFont(.caption).pkSecondaryInk()
            }
            RosterList(booth: booth)
            // Board bottom row: the mic on the left of the beauty panel (and ⚙︎ after it); stacked when it can't fit.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: PKSpace.xs) {
                    MicButton(booth: booth)
                    BeautyLevelPanel(camera: booth.camera)
                    LiveEffectsButton(camera: booth.camera)
                }
                VStack(spacing: PKSpace.xs) {
                    HStack(spacing: PKSpace.xs) {
                        MicButton(booth: booth)
                        Spacer(minLength: 0)
                        LiveEffectsButton(camera: booth.camera)
                    }
                    BeautyLevelPanel(camera: booth.camera)
                }
            }
        }
        .padding()
        .modifier(MicAsk(booth: booth))
        .modifier(BoothPersonCards(booth: booth))
        .overlay {
            if case .failed = booth.status {
                JoinProblemModal(problem: booth.joinProblem ?? .other, tried: booth.triedCode, tryAnother: tryAnother ?? close, close: close)
            }
        }
    }
}

/// ⚙︎ in the live shoot and the guest lobby, like Solo's: face effects, props, filters and beauty fine-tuning. All of
/// it is applied on this phone before the cut-out leaves, so friends see the result but never the settings.
struct LiveEffectsButton: View {
    @Environment(\.themePack) private var theme
    let camera: CameraController
    @State private var open = false

    var body: some View {
        Button { open = true } label: { Label("pk.toolShort.effects", glyph: "✨").pkFont(.bodyStrong) }
            .buttonStyle(.pkSecondary)
            .accessibilityLabel(Text("pk.camera.effects"))
            .accessibilityIdentifier("live.effects")
            .sheet(isPresented: $open) { Group {
                EffectsSheet(camera: camera,
                             beauty: Binding(get: { camera.beauty ?? BeautySettings.load() }, set: { item in camera.beauty = item }),
                             faceSet: Binding(get: { camera.faceSet }, set: { item in camera.faceSet = item }),
                             colours: Binding(get: { camera.faceColours }, set: { item in camera.faceColours = item }),
                             look: Binding(get: { camera.currentLook }, set: { item in camera.look(item) }))
                    .presentationDetents([.medium, .large])
            }.pkSheet(theme) }
    }
}

/// Each person's own beauty level (boards "Guest lobby"), applied on this phone only before the cut-out is sent.
struct BeautyLevelPanel: View {
    let camera: CameraController

    var body: some View {
        // Bound to the camera, so the ⚙︎ sheet's fine-tuning and this picker always agree.
        let beauty = Binding(get: { camera.beauty ?? BeautySettings.load() }, set: { value in value.save(); camera.beauty = value })
        VStack(alignment: .leading, spacing: PKSpace.xs) {
            Text("pk.beauty").pkFont(.label)
            Picker("pk.beauty", selection: beauty.level) {
                ForEach(BeautySettings.Level.allCases) { Text(LocalizedStringKey("pk.beauty." + $0.rawValue)).tag($0) }
            }
            .adaptiveSegmented()
            .accessibilityIdentifier("lobby.beauty")
        }
        .padding(PKSpace.s).pkGlass(PKRadius.m)
        .onAppear { if camera.beauty == nil { camera.beauty = BeautySettings.load() } }
    }
}

/// A calm centred card over a soft scrim (boards "Can't join", "No connection", "Host dropped").
struct LiveModal<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.themePack) private var theme

    var body: some View {
        ZStack {
            theme.scrim.ignoresSafeArea()
            // Board `modal()`: the card sits about a third of the way down (top 30 %), not dead centre.
            VStack(spacing: 0) {
                Spacer(minLength: PKSpace.l)
                VStack(spacing: PKSpace.s) { content }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .pkPanel(padding: PKSpace.l)
                    .frame(maxWidth: 420)
                    .padding(.horizontal, PKSpace.m)
                Spacer(minLength: PKSpace.l)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// Can't join (boards 7.2+): booth full, wrong or expired code, already shooting, ended, or no network.
struct JoinProblemModal: View {
    let problem: JoinProblem
    /// The code that was sent, shown for a wrong code so it can be checked against the host's screen.
    var tried: String? = nil
    let tryAnother: () -> Void
    let close: () -> Void

    var body: some View {
        LiveModal {
            PKGlyph(problem == .offline ? "📵" : "🙅").font(.system(size: 36))
            Text(LocalizedStringKey("pk.joinProblem." + problem.rawValue + ".title")).pkFont(.sectionTitle)
            Text(LocalizedStringKey("pk.joinProblem." + problem.rawValue + ".body")).pkFont(.caption).pkSecondaryInk()
            if problem == .wrongCode, let tried {
                Text("pk.joinProblem.tried \(JoinCode.display(tried))").font(PKType.code(.subheadline))
                    .accessibilityIdentifier("join.triedCode")
            }
            // Board `row2`: Close 1 : Try another code 1.3.
            PKSplitRow {
                Button(action: close) { Text("pk.close").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                Button(action: tryAnother) { Text("pk.joinProblem.tryAnother").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("join.tryAnother")
            }
        }
    }
}

/// Plain words before the first nearby search or advert, so iPhone's local-network prompt never comes out of nowhere.
/// Asked once; "Not now" keeps the booth to codes, links and QR.
struct NearbyAsk: View {
    let hosting: Bool
    let allow: () -> Void
    /// "", "yes" or "no".
    @AppStorage("pk.nearbyAsked") private var answer = ""

    static var allowed: Bool { UserDefaults.standard.string(forKey: "pk.nearbyAsked") == "yes" }

    var body: some View {
        if answer.isEmpty {
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Label(LocalizedStringKey(hosting ? "pk.nearbyAsk.hostTitle" : "pk.nearbyAsk.findTitle"), glyph: "📶")
                    .pkFont(.bodyStrong)
                Text("pk.nearbyAsk.body").pkFont(.caption).pkSecondaryInk()
                PKSplitRow {
                    Button { answer = "no" } label: { Text("pk.nearbyAsk.notNow").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                    Button { answer = "yes"; allow() } label: { Text("pk.nearbyAsk.allow").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("nearby.allow")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pkPanel(padding: PKSpace.s)
        }
    }
}

/// The person card for someone in the booth (from the roster or a name tag): their circle card when this phone shares a
/// circle or Take turns with them, else just the name they joined with.
struct BoothPersonCards: ViewModifier {
    @Bindable var booth: LiveBooth

    func body(content: Content) -> some View {
        content.sheet(item: $booth.cardPerson) { person in
            BoothPersonCard(booth: booth, person: person)
                .presentationDetents([.medium])
                .pkSheet(booth.theme)
        }
    }
}

private struct BoothPersonCard: View {
    let booth: LiveBooth
    let person: PirikuraCore.Participant
    @State private var card: Card?
    @State private var looked = false

    var body: some View {
        Group {
            if let card, let social = booth.social {
                PersonCardSheet(social: social, card: card)
            } else {
                // Boards "Tap a person": the avatar beside the name and @username, the note under them.
                VStack(alignment: .leading, spacing: PKSpace.s) {
                    HStack(spacing: PKSpace.s) {
                        Pino(pose: .wave, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: person.displayName).pkFont(.headline)
                            if let handle = person.handle { Text(verbatim: handle).pkFont(.caption).pkSecondaryInk() }
                        }
                        Spacer(minLength: 0)
                    }
                    if looked {
                        if person.id != booth.me.id { Text("pk.person.notInCircles").pkFont(.caption).pkSecondaryInk() }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    Spacer(minLength: 0)
                }
                .padding(PKSpace.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .task {
            if let social = booth.social, person.handle != nil, person.id != booth.me.id {
                card = await social.resolve([person])[person.id]
            }
            looked = true
        }
    }
}

private extension View {
    /// A banner at the top of a live screen (board `.gl.pad` banners: Hana's connection is slow, Sora left, Aoi muted
    /// you): full width, the board's banner padding, on glass.
    func liveBanner() -> some View {
        self.padding(.horizontal, PKSpace.m).padding(.vertical, PKSpace.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .pkGlass(PKRadius.l)
    }
}
