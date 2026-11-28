import PirikuraCore
import SwiftUI

/// The new purikura journey (approved boards). Solo first: home → shoot → rakugaki → sheets → reveal. Steps not built
/// yet show a placeholder so the flow can be tried end to end on a phone as each part lands.
struct PurikuraRoot: View {
    let profile: ProfileModel
    @State private var camera = CameraController()
    @State private var session: SessionController?
    @State private var album = AlbumStore()
    /// One full-screen slot for the root, like the one sheet slot: several covers on one view block each other.
    enum RootCover: String, Identifiable { case album, stickers, postcardStart; var id: String { rawValue } }
    @State private var cover: RootCover?
    /// One sheet slot for the whole root: several `.sheet` modifiers on one view can block each other.
    enum RootSheet: String, Identifiable { case settings, themes, circles, turns, ring, start; var id: String { rawValue } }
    @State private var sheet: RootSheet?
    @State private var live: LiveBooth?
    @State private var joining = false
    @State private var social: SocialModel?
    /// The Take turns style picked on Start a booth.
    @State private var turnsStyle = "pass"
    @State private var turn: TurnsController?
    /// Invite links and notification taps waiting to be opened.
    @State private var links = AppLinks.shared
    /// A booth code from an invite link, for the join screen's name step.
    @State private var linkCode: String?
    /// A circle to open when the circles sheet appears.
    @State private var circleToOpen: String?
    /// What the next hosted booth makes: a postcard when it was started from Postcard (boards: one shot, then the designer).
    @State private var boothOutput: BoothSession.Output = .sheet
    @AppStorage("pk.theme") private var themeRaw = ThemePack.kawaii.rawValue
    @AppStorage("pk.beauty") private var beauty = "natural"

    private var theme: ThemePack { ThemePack(rawValue: themeRaw) ?? .kawaii }

    var body: some View {
        Group {
            if let turn {
                TurnSessionView(controller: turn) { self.turn = nil }
            } else if let live, session == nil {
                liveScreen(live)
            } else if joining {
                JoinBoothView(defaultName: me().displayName, join: { code, name, typed in
                    guestName = name
                    startLive(.guest, code: code, typed: typed)
                    joining = false
                    linkCode = nil
                }, close: { joining = false; linkCode = nil }, linkCode: linkCode)
            } else if let session {
                switch session.phase {
                case .lobby, .shooting, .reviewing:
                    ShootView(controller: session)
                case .rakugaki:
                    RakugakiView(controller: session)
                case .choosing:
                    if session.session.output == .postcard {
                        PostcardDesigner(controller: session)
                    } else {
                        SheetChooser(controller: session)
                    }
                case .reveal:
                    RevealView(controller: session, social: social) {
                        session.archive(to: album)
                        session.finish()
                        self.session = nil
                        live?.leave()
                        live = nil
                    }
                case .finished:
                    // The root drops the session as it finishes, so this is never on screen for long.
                    Color.clear
                }
            } else {
                HomeView(camera: camera) { choice in
                    switch choice {
                    case .solo: startSolo(output: .sheet)
                    case .postcard: cover = .postcardStart
                    case .album: cover = .album
                    case .startBooth: boothOutput = .sheet; sheet = .start
                    case .circles: sheet = .circles
                    case .myStickers: cover = .stickers
                    case .joinBooth: joining = true
                    case .settings: sheet = .settings
                    case .themes: sheet = .themes
                    default: break
                    }
                }
            }
        }
        // Host dropped and Reconnecting… over every Shoot Together screen, rakugaki included (boards §8).
        .overlay { if let live { LiveHoldOverlay(booth: live).environment(\.themePack, live.theme).foregroundStyle(live.theme.ink).tint(live.theme.pop) } }
        .themed(theme)
        .task {
            // Lock Screen captures (iOS 18): six shots taken while locked open straight into rakugaki.
            let locked = await LockedCaptures.collect()
            if session == nil, !locked.isEmpty {
                let photos = Dictionary(uniqueKeysWithValues: locked.prefix(8).enumerated().map { ($0.offset, $0.element) })
                let controller = SessionController(session: BoothSession(mode: .solo, host: me(), settings: BoothSettings(shotCount: photos.count, rakugakiSeconds: nil)),
                                                   me: me(), camera: camera, theme: theme)
                controller.adoptLiveShots(photos, roster: [me()])
                session = controller
            }
        }
        .task {
            // Image Playground only where it can really run; otherwise the on-device stand-ins show.
            await PlaygroundEligibility.shared.check()
        }
        .task {
            SharePlayCoordinator.shared.listen()
            if social == nil { social = SocialModel(profile: profile) }
            await social?.refresh()
        }
        // Invite links (https on the service's origin, or pirikura://) and notification taps.
        .onOpenURL { url in
            // Widget shortcuts: pirikura://solo, //together, //postcard.
            if url.scheme == InviteLink.scheme, idle {
                switch url.host() {
                case "solo": startSolo(output: .sheet); return
                case "together": sheet = .start; return
                case "postcard": cover = .postcardStart; return
                default: break
                }
            }
            if let link = InviteLink.parse(url, origin: PirikuraEndpoint.origin) { links.pending = .invite(link) }
        }
        .task(id: links.pending) {
            guard let target = links.pending else { return }
            await open(target)
            links.pending = nil
        }
        // A booth shared over FaceTime (SharePlay): join it straight away, or as soon as this phone is free.
        .onChange(of: SharePlayCoordinator.shared.incoming, initial: true) { _, _ in takeSharePlayInvite() }
        .onChange(of: session == nil && live == nil && turn == nil) { _, free in if free { takeSharePlayInvite() } }
        .overlay(alignment: .bottom) {
            if session == nil, live == nil, turn == nil, let ring = social?.rings.first {
                RingBanner(ring: ring) { code in startLive(.guest, code: code) }.padding()
            }
        }
        .fullScreenCover(item: $cover) { which in Group {
            switch which {
            case .album:
                AlbumView(store: album, shoot: { cover = nil; startSolo(output: .sheet) }, myStickers: {
                    cover = nil
                    // My stickers waits for the album to finish closing (one cover slot).
                    Task { try? await Task.sleep(for: .milliseconds(450)); cover = .stickers }
                }) { cover = nil }.themed(theme)
            case .stickers:
                MyStickersView(camera: camera) { cover = nil }.themed(theme)
            case .postcardStart:
                PostcardStartView(solo: { cover = nil; startSolo(output: .postcard) },
                                  start: {
                                      cover = nil
                                      boothOutput = .postcard
                                      // The start sheet waits for the cover to finish closing.
                                      Task { try? await Task.sleep(for: .milliseconds(450)); sheet = .start }
                                  },
                                  join: { cover = nil; joining = true },
                                  close: { cover = nil })
                    .themed(theme)
            }
        }.pkSheet(theme) }
        .sheet(item: $sheet) { which in Group {
            switch which {
            case .settings: PurikuraSettingsView(profile: profile, album: album).themed(theme)
            case .themes: ThemePickerView(selection: $themeRaw).themed(theme)
            case .circles:
                if let social { CirclesView(social: social, liveCode: live?.code, openCircle: circleToOpen) { sheet = nil; circleToOpen = nil }.themed(theme) }
            case .start:
                StartBoothSheet(choose: { style in
                    switch style {
                    case .live: sheet = nil; startLive(.host, code: nil, output: boothOutput); boothOutput = .sheet
                    case .pass: turnsStyle = "pass"; sheet = .turns
                    case .relay: turnsStyle = "relay"; sheet = .turns
                    }
                }, close: { sheet = nil }).themed(theme)
            case .ring:
                if let social { RingCircleSheet(social: social, code: live?.code) { sheet = nil }.themed(theme) }
            case .turns:
                if let social {
                    TakeTurnsView(social: social, camera: camera, me: me(), theme: theme, initialStyle: turnsStyle, open: { session in
                        sheet = nil
                        turn = TurnsController(turn: session, social: social, camera: camera, me: me(), theme: theme)
                    }, close: { sheet = nil }).themed(theme)
                }
            }
        }.pkSheet(theme) }
    }

    /// Nothing is under way, so a link or tap can start a booth or a Take turns session without dropping one.
    private var idle: Bool { session == nil && live == nil && turn == nil && !joining }

    /// Opens what an invite link or a notification tap points at. Booths and Take turns open only when nothing else is
    /// under way; otherwise the circles or Take turns list opens, where it can be joined after.
    private func open(_ target: AppLinks.Target) async {
        let model = self.social ?? SocialModel(profile: profile)
        if self.social == nil { self.social = model }
        switch target {
        case .invite(.booth(let code)):
            guard idle else { return }
            sheet = nil
            linkCode = code
            joining = true
        case .invite(.circle(let code)):
            await model.join(code: code)
            sheet = .circles
        case .invite(.turns(let code)):
            if idle, let joined = await model.joinTurns(code: code) {
                sheet = nil
                turn = TurnsController(turn: joined, social: model, camera: camera, me: me(), theme: theme)
            } else {
                sheet = .turns
            }
        case .ring(let id, let circle):
            await model.refresh()
            let ring = model.rings.first { $0.id == id } ?? model.rings.first { $0.circle == circle }
            if idle, let ring {
                sheet = nil
                startLive(.guest, code: ring.sessionCode)
            } else {
                sheet = .circles
            }
        case .approval:
            sheet = .circles
        case .turn(let id):
            await model.refresh()
            if idle, let found = model.turns.first(where: { $0.id == id }) {
                sheet = nil
                turn = TurnsController(turn: found, social: model, camera: camera, me: me(), theme: theme)
            } else if turn == nil {
                sheet = .turns
            }
        case .post(let circle):
            circleToOpen = circle
            sheet = .circles
        }
    }

    /// The name typed at "I'm in" for this booth only (boards 7.2+), else the profile's display name.
    @State private var guestName: String?

    private func me() -> Participant {
        Participant(displayName: guestName ?? (profile.displayName.isEmpty ? String(localized: "pk.you") : profile.displayName),
                    handle: profile.handle.isEmpty ? nil : "@" + profile.handle)
    }

    /// Joins the booth a friend shared over SharePlay, when nothing else is running on this phone.
    private func takeSharePlayInvite() {
        guard let invite = SharePlayCoordinator.shared.incoming, session == nil, live == nil, turn == nil else { return }
        SharePlayCoordinator.shared.incoming = nil
        guard let code = JoinCode.fromLink(invite) else { return }
        joining = false
        cover = nil
        sheet = nil
        startLive(.guest, code: code)
    }

    private func startLive(_ role: LiveBooth.Role, code: String?, typed: Bool = false, output: BoothSession.Output = .sheet) {
        let booth = LiveBooth(role: role, me: me(), camera: camera, theme: theme, output: output)
        booth.social = social
        live = booth
        // The camera is off on the menu; a booth needs it from the lobby on (everyone's cut-out goes into the scene).
        Task { await camera.start() }
        if let code { booth.join(code: code, typed: typed) } else { booth.host() }
    }

    @ViewBuilder
    private func liveScreen(_ booth: LiveBooth) -> some View {
        let close = { booth.leave(); live = nil; guestName = nil }
        switch booth.phase {
        case "shooting":
            LiveShootView(booth: booth)
        case "rakugaki":
            Color.clear.onAppear {
                let controller = SessionController(session: BoothSession(mode: .live, output: booth.output, host: booth.roster.first ?? me(), settings: booth.settings),
                                                   me: booth.me, camera: camera, theme: booth.theme)
                controller.adoptLiveShots(booth.shots, roster: booth.roster)
                controller.attach(booth)
                session = controller
            }
        default:
            if booth.isHost {
                HostLobbyView(booth: booth, start: booth.startShoot, close: close, ringCircle: { sheet = .ring },
                              shootSolo: { close(); startSolo(output: .sheet) })
            } else {
                GuestLobbyView(booth: booth, close: close, tryAnother: { close(); joining = true })
            }
        }
    }

    private func startSolo(output: BoothSession.Output) {
        let d = UserDefaults.standard
        // The name from Solo settings, else the profile's.
        let soloName = d.string(forKey: "pk.solo.name") ?? ""
        let me = Participant(displayName: !soloName.isEmpty ? soloName : (profile.displayName.isEmpty ? String(localized: "pk.you") : profile.displayName))
        let rakugaki = d.object(forKey: "pk.solo.rakugaki") as? Int ?? 120
        let settings = BoothSettings(countdown: d.object(forKey: "pk.solo.countdown") as? Int ?? 3,
                                     shotCount: d.object(forKey: "pk.solo.shots") as? Int ?? 6,
                                     shutter: BoothSettings.Shutter(rawValue: d.string(forKey: "pk.solo.shutter") ?? "auto") ?? .auto,
                                     rakugakiSeconds: rakugaki == 0 ? nil : rakugaki)
        let booth = BoothSession(mode: .solo, output: output, host: me, settings: settings)
        let controller = SessionController(session: booth, me: me, camera: camera, theme: theme)
        controller.inviteFriends = { [weak controller] in if let controller { inviteFriends(from: controller) } }
        session = controller
    }

    /// Invite friends from Solo (boards "Solo becomes a booth"): the same shoot carries on as a hosted booth, and the
    /// shots taken so far stay as you, solo.
    private func inviteFriends(from solo: SessionController) {
        let photos = solo.handOverForBooth()
        let output = solo.session.output
        solo.finish()
        session = nil
        guestName = solo.me.displayName
        startLive(.host, code: nil, output: output)
        live?.adoptSoloShots(photos)
    }
}
