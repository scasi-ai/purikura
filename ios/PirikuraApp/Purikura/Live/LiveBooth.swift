import AVFoundation
import CoreImage
import PirikuraCore
import SwiftUI

/// A live Shoot Together session on this phone (§4–§6), in a star around the host. The host's phone runs the booth:
/// it owns the session, composites everyone's cut-out into one scene, schedules each shutter on its clock, and
/// assembles the final shots from everyone's full-resolution stills. Guests send intents and their own cut-out.
@Observable @MainActor
final class LiveBooth {
    enum Role { case host, guest }
    enum Status: Equatable { case connecting, lobby, ended(String), failed(String) }

    let role: Role
    let me: Participant
    let camera: CameraController
    private(set) var status: Status = .connecting
    private(set) var code: String?
    private(set) var joinURL: URL?
    private(set) var roster: [Participant]
    private(set) var settings = BoothSettings()
    private(set) var phase: String = "lobby"
    private(set) var shot: Int?
    private(set) var composite: CGImage?
    private(set) var countdown: Int?
    private(set) var peerStates: [String: PeerState] = [:]
    private(set) var muted: Set<UUID> = []
    private(set) var sameRoom: Set<UUID> = []
    private(set) var shots: [Int: Data] = [:]
    private(set) var speaking: Set<UUID> = []
    /// A guest's request to redo a shot, shown to the host (the host decides).
    private(set) var redoAsk: (person: String, shot: Int)?
    /// Seconds left before the booth ends when the host has dropped (§8: hold for 20 seconds).
    private(set) var hostHold: Int?
    /// This phone's own connection dropped (boards "Your own connection drops"): work is kept and syncs when back.
    private(set) var reconnecting = false
    /// Friends whose connection is slow (boards "Slow connection"): named, and faded in the scene until they catch up.
    private(set) var slowPeople: Set<UUID> = []
    /// Why this guest couldn't get in (boards 7.2+ "Can't join"), or that there's no network at all.
    private(set) var joinProblem: JoinProblem?
    /// True when the guest typed the code (a failing typed code is wrong; one from a link or QR has expired).
    @ObservationIgnored private var typedCode = true
    /// The code a guest tried, exactly as sent, so "That code didn't work" can show it.
    private(set) var triedCode: String?
    /// Who hosts this booth. A guest only knows once the host's roster arrives; until then nobody is tagged Host
    /// (a guest's roster starts as just themself, which isn't the host).
    private(set) var hostPerson: UUID?

    /// The white flash at zero, on every phone (boards "Flash").
    private(set) var flashing = false
    /// The shot under the two-second look, on every phone (boards "Two-second look"); the host decides any redo.
    private(set) var looking: Int?
    @ObservationIgnored private var lookTask: Task<Void, Never>?
    /// The one person the booth's guidance names right now (boards 7.3 group: "Hana: move closer"); the host decides.
    private(set) var guidance: (person: UUID, hint: FramingHint)?
    @ObservationIgnored private var lastGuidance = CFAbsoluteTime.zero
    /// Tap, ✌️ or smile shutter (boards "Shoot settings"): this shot waits for the host's tap or the cue in the scene.
    private(set) var awaitingShutter = false
    @ObservationIgnored private var cueSeen = false
    @ObservationIgnored private var cueChecking = false
    @ObservationIgnored private var lastCue = CFAbsoluteTime.zero
    /// A shot waiting briefly for late photos (boards "Waiting for a late photo… 2 s"), on every phone.
    private(set) var stillWait: (shot: Int, late: [UUID], seconds: Int)?

    /// One short line at a time about people coming and going (boards §8 edge states), cleared after a few seconds.
    private(set) var notice: String?
    @ObservationIgnored private var everIn: Set<UUID> = []

    private func announce(_ text: String) {
        notice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if self?.notice == text { self?.notice = nil }
        }
    }

    /// Compares the old and new roster and says who joined, came back or left.
    private func announceRoster(from old: [Participant], to new: [Participant]) {
        let before = Set(old.map(\.id)), after = Set(new.map(\.id))
        for person in new where !before.contains(person.id) && person.id != me.id {
            announce(everIn.contains(person.id) ? String(localized: "pk.notice.back \(person.displayName)")
                                                : String(localized: "pk.notice.joined \(person.displayName)"))
        }
        for person in old where !after.contains(person.id) && person.id != me.id {
            announce(String(localized: "pk.notice.left \(person.displayName)"))
        }
        everIn.formUnion(after)
    }
    var micOn = false { didSet { applyVoice() } }
    /// Someone else is in this phone's frame (boards "No clean cut-out"), until this person hides them or keeps them.
    private(set) var extraInFrame = false
    /// "They're with me" or "Hide them" was chosen for this booth, so it isn't asked again.
    @ObservationIgnored private var extraDecided = false
    /// The host's phone is warm or low on battery (boards "Host phone hot or low battery"), shown on every phone.
    private(set) var hostWarm = false
    /// The person card open from the roster or a name tag (boards: tap a friend to see their card).
    var cardPerson: Participant?
    /// Circles, for person cards; set by the root.
    @ObservationIgnored weak var social: SocialModel?
    var theme: ThemePack

    @ObservationIgnored private let signal = SignalClient()
    @ObservationIgnored private var peers: [String: PeerLink] = [:]
    @ObservationIgnored private var peerPeople: [String: UUID] = [:]
    @ObservationIgnored private var hostPeer: String?
    @ObservationIgnored private var turn: TurnServer?
    @ObservationIgnored private var clock = ClockSync()
    @ObservationIgnored private var plan: ShutterPlan?
    @ObservationIgnored private let pipeline = CutoutPipeline()
    @ObservationIgnored private var latestCutouts: [UUID: CIImage] = [:]
    @ObservationIgnored private var stills: [Int: [UUID: CIImage]] = [:]
    @ObservationIgnored private var chunks = ChunkAssembler()
    /// Dragged positions (§6). The host owns them and sends them to everyone so name tags line up on every phone.
    private(set) var pins: [UUID: (x: Double?, front: Bool?)] = [:]
    @ObservationIgnored private var ticker: Task<Void, Never>?
    var rakugakiOps: (([RakugakiDocument.Op]) -> Void)?
    /// The sheet template each friend is looking at in the chooser (boards 7.5), by person.
    private(set) var sheetChoices: [UUID: String] = [:]
    /// When group rakugaki began on this phone's wall clock (from the host's clock), and whether the host added +30 s.
    private(set) var rakugakiStartedAt: Date?
    @ObservationIgnored private var rakugakiStartHost: Double?
    private(set) var rakugakiExtended = false
    /// Passed to the session as they arrive: the shared start, and the host's +30 s.
    var rakugakiBegan: ((Date) -> Void)?
    var rakugakiExtend: (() -> Void)?
    /// Group rakugaki markers (presence, strokes in progress, holds), passed to the session as they arrive.
    var rakugakiLive: ((BoothWire) -> Void)?
    /// Catching up during rakugaki: a group shot that arrived (guest), the link to the host coming back (guest), and
    /// a guest asking for everything so far, by peer id (host).
    var rakugakiShot: ((Int, Data) -> Void)?
    var rakugakiLinkUp: (() -> Void)?
    var rakugakiCatchUp: ((String) -> Void)?

    /// Shots taken in Solo before this booth opened (boards "Solo becomes a booth"): they stay as the host alone.
    private(set) var soloShotCount = 0

    func adoptSoloShots(_ photos: [Int: Data]) {
        guard isHost else { return }
        for (index, photo) in photos where index < settings.shotCount { shots[index] = Self.fitted(photo) ?? photo }
        soloShotCount = photos.keys.filter { $0 < settings.shotCount }.count
    }

    /// A Solo photo brought down to the group shots' size, so it travels in a reasonable number of chunks.
    private static func fitted(_ jpeg: Data) -> Data? {
        guard let image = UIImage(data: jpeg), let cg = image.cgImage else { return nil }
        let source = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(image.imageOrientation))
        let scale = min(1, 2000 / max(source.extent.width, source.extent.height))
        let small = source.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        guard let out = GPU.context.createCGImage(small, from: small.extent) else { return nil }
        return UIImage(cgImage: out).jpegData(compressionQuality: 0.9)
    }

    /// A sheet, or a postcard (boards: Postcard → Start or Join a booth): one shot, then the postcard designer.
    private(set) var output: BoothSession.Output = .sheet

    init(role: Role, me: Participant, camera: CameraController, theme: ThemePack, output: BoothSession.Output = .sheet) {
        self.role = role
        self.me = me
        self.camera = camera
        self.theme = theme
        roster = [me]
        if role == .host { hostPerson = me.id }
        self.output = output
        if output == .postcard { settings.shotCount = 1 }
    }

    var isHost: Bool { role == .host }

    // MARK: Connecting

    func host() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        signal.onMessage = { [weak self] in self?.handle($0) }
        signal.onClosed = { [weak self] in self?.socketClosed() }
        signal.connect(first: .create)
        startCutoutStream()
        watchAudio()
        watchFirstConnection()
    }

    func join(code: String, typed: Bool = true) {
        typedCode = typed
        triedCode = JoinCode.normalise(code) ?? code
        signal.onMessage = { [weak self] in self?.handle($0) }
        signal.onClosed = { [weak self] in self?.socketClosed() }
        signal.connect(first: .join(code: code))
        startCutoutStream()
        watchAudio()
        watchFirstConnection()
    }

    /// The socket closed. Before we were ever in, that means no network (or the service refused us, already handled
    /// by its error); once in, come back with `resume` (§8).
    private func socketClosed() {
        guard signal.token != nil else {
            if status == .connecting { fail(.offline, code: "offline") }
            return
        }
        guard !isOver else { return }
        reconnecting = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.reconnecting, !self.isOver else { return }
            self.signal.resume()
        }
    }

    private var isOver: Bool {
        if case .ended = status { return true }
        return false
    }

    /// The host names a slow friend to everyone, and fades them in the scene.
    private func setSlow(_ person: UUID, _ on: Bool) {
        guard isHost, person != me.id, slowPeople.contains(person) != on else { return }
        if on { slowPeople.insert(person) } else { slowPeople.remove(person) }
        broadcast(.slow(person, on))
    }

    /// No answer within 12 seconds of opening reads as no network (boards "Invite with no network").
    private func watchFirstConnection() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if let self, self.status == .connecting { self.fail(.offline, code: "offline") }
        }
    }

    /// The service no longer has our session (a resume after a drop came too late): the code on screen is dead, so
    /// stop showing it and stop retrying. The host's lobby then offers Keep shooting solo; a guest's says the booth ended.
    private func sessionLost() {
        reconnecting = false
        code = nil
        joinURL = nil
        if isHost { fail(.ended, code: "resume_unavailable") } else { status = .ended("resume_unavailable") }
        signal.close()
    }

    private func fail(_ problem: JoinProblem, code: String) {
        joinProblem = problem
        status = .failed(code)
    }

    func leave() {
        broadcast(.leaving(me.id))
        signal.close()
        for peer in peers.values { peer.close() }
        peers = [:]
        camera.frameTap = nil
        ticker?.cancel()
        meter?.cancel()
        for observer in audioObservers { NotificationCenter.default.removeObserver(observer) }
        audioObservers = []
        reconnecting = false
        PurikuraActivity.end()
        status = .ended("left")
    }

    private func handle(_ message: SignalIn) {
        switch message {
        case .created(_, let token, let code, let url, _, let turn):
            signal.remember(token: token)
            self.code = code
            joinURL = URL(string: url)
            self.turn = turn
            status = .lobby
        case .joined(_, let token, let hostId, let turn):
            signal.remember(token: token)
            self.turn = turn
            hostPeer = hostId
            connect(to: hostId, offer: false)
            status = .lobby
        case .resumed(_, _, let hostId, _, let code, let turn):
            reconnecting = false
            self.turn = turn
            if let code { self.code = code }
            if !isHost { hostPeer = hostId }
            status = .lobby
        case .peerJoined(let id, _):
            guard isHost else { return }
            peers[id]?.close()
            connect(to: id, offer: true)
        case .peerAway(let id):
            peerStates[id] = .slow
            if let person = peerPeople[id] { setSlow(person, true) }
        case .peerLeft(let id, _):
            peers[id]?.close()
            peers[id] = nil
            peerStates[id] = nil
            if let person = peerPeople[id] { removePerson(person) }
        case .hostAway:
            peerStates[hostPeer ?? ""] = .slow
            startHostHold()
        case .hostBack:
            peerStates[hostPeer ?? ""] = .connected
            hostHold = nil
        case .signal(let from, let data):
            if peers[from] == nil, !isHost, from == hostPeer { connect(to: from, offer: false) }
            peers[from]?.handle(data)
        case .turnCredentials(let t): turn = t
        case .code(let c, let url): code = c; joinURL = URL(string: url)
        case .codeExpired: code = nil
        case .locked: break
        case .sessionEnded(let reason):
            if status == .connecting { joinProblem = .from(endReason: reason) }
            status = .ended(reason); leave()
        case .error(let code, _):
            if status == .connecting { fail(.from(errorCode: code, typed: typedCode), code: code) }
            else if code == "resume_unavailable" { sessionLost() }
        }
    }

    private func connect(to peerId: String, offer: Bool) {
        let link = PeerLinks.make(peerId: peerId, turn: turn)
        link.onSignal = { [weak self] data in self?.signal.send(.signal(to: peerId, data: data)) }
        link.onState = { [weak self] state in
            guard let self else { return }
            self.peerStates[peerId] = state
            if let person = self.peerPeople[peerId] { self.setSlow(person, state == .slow) }
            if state == .connected, !self.isHost { link.send(.hello(self.me)); self.startClockPings(link); self.rakugakiLinkUp?() }
            if state == .connected { self.applyVoice() }
        }
        link.onWire = { [weak self] wire in self?.receive(wire, from: peerId) }
        link.onFrame = { [weak self] buffer in self?.receiveFrame(buffer, from: peerId) }
        peers[peerId] = link
        link.start(asOfferer: offer)
    }

    // MARK: Booth messages

    private func receive(_ wire: BoothWire, from peerId: String) {
        switch wire {
        case .ping(let sent):
            guard isHost else { return }
            let now = Self.now
            peers[peerId]?.send(.pong(sent: sent, hostReceived: now, hostSent: Self.now))
        case .pong(let sent, let received, let hostSent):
            clock.add(.init(sent: sent, hostReceived: received, hostSent: hostSent, received: Self.now))
        case .hello(let person):
            guard isHost, roster.count < BoothSession.maxParticipants else { return }
            peerPeople[peerId] = person.id
            if !roster.contains(where: { $0.id == person.id }) {
                let old = roster
                roster.append(person)
                announceRoster(from: old, to: roster)
            }
            broadcast(.roster(roster))
            broadcast(.output(output.rawValue))
            if hostWarm { broadcast(.warm(true)) }
            broadcast(.settings(settings))
            broadcast(.theme(theme.rawValue))
            broadcast(.phase(phase, shot: shot))
            for (id, pin) in pins { broadcast(.place(id: id, x: pin.x, front: pin.front)) }
            if let start = rakugakiStartHost { broadcast(.rakugakiStart(at: start)) }
            if rakugakiExtended { broadcast(.extend) }
        case .roster(let people):
            announceRoster(from: roster, to: people)
            roster = people
            if !isHost, let first = people.first { hostPerson = first.id } // the host sends itself first
        case .settings(let s): settings = s
        case .theme(let raw): theme = ThemePack(rawValue: raw) ?? theme
        case .phase(let name, let index):
            phase = name
            shot = index
            awaitingShutter = name == "shooting" && settings.shutter != .auto
            if name == "rakugaki" {
                PurikuraActivity.update(name: String(localized: "pk.appName"), phase: .decorating, taken: settings.shotCount, total: settings.shotCount)
            }
        case .shutter(let p):
            plan = p
            awaitingShutter = false
            looking = nil
            runCountdown()
            activity(for: p)
        case .stillChunk(let index, let part, let count, let data):
            guard isHost, let person = peerPeople[peerId],
                  let whole = chunks.add(key: "\(peerId)-\(index)", index: part, count: count, data: data),
                  let image = CIImage(data: whole) else { return }
            stills[index, default: [:]][person] = image
            // Already made without them: patch the late friend in when their photo lands (§8).
            if shots[index] != nil { patchShot(index) } else { finishShotIfReady(index) }
        case .shotChunk(let index, let part, let count, let data):
            if let whole = chunks.add(key: "shot-\(index)", index: part, count: count, data: data) {
                shots[index] = whole
                // The look for the shot just taken (a late friend patched into an earlier shot doesn't reopen it).
                if plan?.shot == index, phase == "shooting", looking != index { startLook(index, advanceAfter: false) }
                rakugakiShot?(index, whole)
            }
        case .rakugaki(let ops):
            rakugakiOps?(ops)
            if isHost { broadcast(.rakugaki(ops), except: peerId) }
        case .place(let id, let x, let front):
            guard isHost else { pins[id] = (x, front); return } // the host's word on where everyone stands
            guard SceneLayout.canMove(id, by: peerPeople[peerId] ?? UUID(), host: me.id) else { return }
            pins[id] = (x, front)
            broadcast(.place(id: id, x: x, front: front))
        case .redoRequest(let index):
            guard isHost, let person = peerPeople[peerId], let name = roster.first(where: { $0.id == person })?.displayName else { return }
            redoAsk = (name, index)
        case .extend:
            guard !isHost, !rakugakiExtended else { return }
            rakugakiExtended = true
            rakugakiExtend?()
        case .sheetChoice(let id, let template):
            guard id != me.id else { return }
            sheetChoices[id] = template
            if isHost { broadcast(wire, except: peerId) }
        case .warm(let on):
            guard !isHost else { return }
            hostWarm = on
        case .output(let raw):
            guard !isHost else { return }
            output = BoothSession.Output(rawValue: raw) ?? .sheet
        case .rakugakiStart(let at):
            guard !isHost else { return }
            // The host's moment, moved onto this phone's wall clock.
            let local = clock.localTime(fromHost: at) ?? Self.now
            let date = Date.now.addingTimeInterval(local - Self.now)
            rakugakiStartedAt = date
            rakugakiBegan?(date)
        case .mute(let id, let on):
            if on { muted.insert(id) } else { muted.remove(id) }
            if id == me.id, on { micOn = false } // the muted banner says who and how to talk again
            if isHost { broadcast(wire, except: peerId) }
        case .speaking(let id, let on):
            if on { speaking.insert(id) } else { speaking.remove(id) }
            if isHost { broadcast(wire, except: peerId) }
        case .sameRoom(let id, let on):
            if on { sameRoom.insert(id) } else { sameRoom.remove(id) }
            applyVoice()
        case .leaving(let id): removePerson(id)
        case .presence, .liveStroke, .hold, .imageChunk:
            rakugakiLive?(wire)
            if isHost { broadcast(wire, except: peerId) }
        case .slow(let id, let on):
            if on { slowPeople.insert(id) } else { slowPeople.remove(id) }
        case .stillWait(let index, let late, let seconds):
            stillWait = late.isEmpty ? nil : (index, late, seconds)
        case .guidance(let id, let hint):
            if let id, let hint { guidance = (id, hint) } else { guidance = nil }
        case .catchUp:
            // The shots first, then the session sends images and the decoration so far, all to this guest only.
            guard isHost else { return }
            for (index, jpeg) in shots.sorted(by: { $0.key < $1.key }) {
                for part in BoothWire.chunks(jpeg, shot: index, make: { .shotChunk(shot: $0, index: $1, count: $2, data: $3) }) {
                    send(part, to: peerId)
                }
            }
            rakugakiCatchUp?(peerId)
        case .rakugakiSnapshot, .rakugakiState:
            if !isHost { rakugakiLive?(wire) }
        }
    }

    func broadcast(_ wire: BoothWire, except: String? = nil) {
        if isHost {
            for (id, peer) in peers where id != except { peer.send(wire) }
        } else if let host = hostPeer {
            peers[host]?.send(wire)
        }
    }

    func sendRakugaki(_ ops: [RakugakiDocument.Op]) { broadcast(.rakugaki(ops)) }

    /// One message to one peer (the host catching a guest up).
    func send(_ wire: BoothWire, to peerId: String) { peers[peerId]?.send(wire) }

    private func removePerson(_ id: UUID) {
        let old = roster
        roster.removeAll { $0.id == id }
        announceRoster(from: old, to: roster)
        latestCutouts[id] = nil
        slowPeople.remove(id)
        if isHost { broadcast(.roster(roster)) }
    }

    // MARK: Host controls

    func update(settings: BoothSettings) {
        guard isHost else { return }
        var settings = settings
        if output == .postcard { settings.shotCount = 1 }
        self.settings = settings
        broadcast(.settings(settings))
    }

    func setTheme(_ pack: ThemePack) {
        guard isHost else { return }
        theme = pack
        broadcast(.theme(pack.rawValue))
    }

    func mute(_ id: UUID) {
        guard isHost else { return }
        muted.insert(id)
        broadcast(.mute(id, true))
    }

    func remove(_ id: UUID) {
        guard isHost, let peer = peerPeople.first(where: { $0.value == id })?.key else { return }
        signal.send(.remove(participantId: peer))
    }

    func setSameRoom(_ id: UUID, _ on: Bool) {
        if on { sameRoom.insert(id) } else { sameRoom.remove(id) }
        broadcast(.sameRoom(id, on))
        applyVoice()
    }

    /// Tells friends which sheet template this person is looking at.
    func shareSheetChoice(_ template: String) { broadcast(.sheetChoice(id: me.id, template: template)) }

    /// The host's one +30 s for group rakugaki, on every phone.
    func extendRakugaki() {
        guard isHost, !rakugakiExtended else { return }
        rakugakiExtended = true
        broadcast(.extend)
    }

    /// Start the guided shoot: the host announces each shot's fire time on its own clock.
    func startShoot() {
        guard isHost else { return }
        // Nobody new joins mid-shoot: the service refuses joins with session_locked ("already shooting").
        signal.send(.lock(true))
        // Shots already taken in Solo go to everyone as they are; the rest are taken together.
        for index in shots.keys.sorted() where index < soloShotCount {
            guard let jpeg = shots[index] else { continue }
            for part in BoothWire.chunks(jpeg, shot: index, make: { .shotChunk(shot: $0, index: $1, count: $2, data: $3) }) { broadcast(part) }
        }
        advance(to: soloShotCount)
    }

    private func advance(to index: Int) {
        guard index < settings.shotCount else {
            PurikuraActivity.update(name: String(localized: "pk.appName"), phase: .decorating, taken: settings.shotCount, total: settings.shotCount)
            phase = "rakugaki"; shot = nil
            broadcast(.phase("rakugaki", shot: nil))
            // Everyone's rakugaki timer starts from this moment on the host's clock.
            rakugakiStartHost = Self.now
            rakugakiStartedAt = .now
            broadcast(.rakugakiStart(at: Self.now))
            return
        }
        phase = "shooting"; shot = index
        broadcast(.phase("shooting", shot: index))
        switch settings.shutter {
        case .auto:
            schedule(index)
        case .tap:
            awaitingShutter = true
        case .pose, .smile:
            awaitingShutter = true
            waitForCue(index)
        }
    }

    /// Everyone's countdown to this shot on the shared clock.
    private func schedule(_ index: Int) {
        awaitingShutter = false
        let p = ShutterPlan.schedule(shot: index, hostNow: Self.now, countdown: settings.countdown, lead: 1.5)
        plan = p
        broadcast(.shutter(p))
        runCountdown()
        activity(for: p)
    }

    /// Tap shutter: the host taps (or presses a volume button / Camera Control); a hands-free wait ends early too.
    func shutterTapped() {
        guard isHost, awaitingShutter, phase == "shooting", let shot else { return }
        if settings.shutter == .tap { schedule(shot) } else { cueSeen = true }
    }

    /// ✌️ or smile shutter: watch the group scene for the cue, or 8 seconds, whichever is first (as in Solo).
    private func waitForCue(_ index: Int) {
        cueSeen = false
        Task { [weak self] in
            let deadline = Date.now.addingTimeInterval(8)
            while let self, !self.cueSeen, Date.now < deadline, self.awaitingShutter, self.shot == index { try? await Task.sleep(for: .milliseconds(150)) }
            guard let self, self.awaitingShutter, self.shot == index, self.phase == "shooting" else { return }
            self.schedule(index)
        }
    }

    /// Looks for the cue in the host's composite a few times a second, off the main actor.
    private func checkCue(in scene: CIImage) {
        let now = CFAbsoluteTimeGetCurrent()
        guard isHost, awaitingShutter, settings.shutter == .pose || settings.shutter == .smile,
              !cueChecking, now - lastCue > 0.25 else { return }
        lastCue = now
        cueChecking = true
        let wanted = settings.shutter
        nonisolated(unsafe) let frame = scene
        Task.detached { [weak self] in
            let seen = wanted == .pose ? Cues.peace(in: frame) : Cues.smile(in: frame)
            await MainActor.run {
                self?.cueChecking = false
                if seen { self?.cueSeen = true }
            }
        }
    }

    /// Lock Screen and Dynamic Island: the countdown to this shot and how many are done.
    private func activity(for plan: ShutterPlan) {
        let wall = Date.now.addingTimeInterval(plan.fireAt - (isHost ? Self.now : (clock.hostTime(fromLocal: Self.now) ?? Self.now)))
        PurikuraActivity.update(name: String(localized: "pk.appName"), phase: .countdown, taken: plan.shot, total: settings.shotCount, nextShotAt: wall)
    }

    func askRedo(_ index: Int) { broadcast(.redoRequest(shot: index)) }

    /// The host redoes a shot: everyone shoots it again on the shared clock.
    func redo(_ index: Int) {
        guard isHost else { return }
        lookTask?.cancel()
        looking = nil
        redoAsk = nil
        shots[index] = nil
        stills[index] = nil
        advance(to: index)
    }

    func dismissRedo() { redoAsk = nil }

    /// Drag yourself across the scene, up to step forward or down to step back; the host can move anyone (§6).
    func place(_ id: UUID, x: Double, front: Bool?) {
        guard SceneLayout.canMove(id, by: me.id, host: hostPerson ?? UUID()) else { return }
        if isHost { pins[id] = (x, front) }
        broadcast(.place(id: id, x: x, front: front))
    }

    /// Where each person stands in the scene, for name tags and dragging. Left-to-right slots and rows don't depend on
    /// the cut-out's size, so every phone can work them out from the roster and the host's pins.
    struct ScenePerson: Identifiable {
        let person: Participant
        let place: SceneLayout.Placement
        var id: UUID { person.id }
    }

    var scenePlacements: [ScenePerson] {
        let people = roster.map { p in
            SceneLayout.Person(id: p.id, cutout: (width: 360, height: 640), faceHeight: nil, pinnedX: pins[p.id]?.x, pinnedFront: pins[p.id]?.front)
        }
        let byId = Dictionary(uniqueKeysWithValues: SceneLayout.place(people).map { ($0.id, $0) })
        return roster.compactMap { p in byId[p.id].map { ScenePerson(person: p, place: $0) } }
    }

    /// The host's display name, for "Aoi's booth" (the host is first in the roster).
    var hostName: String { knownHostName ?? roster.first?.displayName ?? "" }
    /// Only once the host is known: a guest still connecting has no host to name.
    var knownHostName: String? { hostPerson.flatMap { id in roster.first { $0.id == id }?.displayName } }

    // MARK: Shutter, on every phone

    private func runCountdown() {
        guard let plan else { return }
        ticker?.cancel()
        ticker = Task { [weak self] in
            while let self, !Task.isCancelled {
                let local = Self.now
                let clockForPlan = self.isHost ? ClockSync.identity : self.clock
                let shown = plan.displayed(atLocal: local, clock: clockForPlan)
                if shown != self.countdown {
                    self.countdown = shown
                    if let shown {
                        // The spoken 3-2-1 on every phone, through the call's audio session (boards 7.3).
                        BoothSounds.tick(); BoothAudio.tap()
                        BoothAudio.say(String(shown), keepSession: true)
                    }
                }
                let fire = self.isHost ? plan.fireAt : (clockForPlan.localTime(fromHost: plan.fireAt) ?? plan.fireAt)
                if local >= fire {
                    self.countdown = nil
                    await self.fire(plan.shot)
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    private func fire(_ index: Int) async {
        BoothSounds.shutter()
        BoothAudio.say(String(localized: "pk.sayCheese.spoken"), keepSession: true)
        flashing = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            self?.flashing = false
        }
        guard let raw = try? await SessionController.capture(camera, shot: index) else { return }
        // This person's own beauty and face effect on the full-resolution still, before it's cut out (as in Solo).
        let jpeg = SessionController.finish(raw, beauty: camera.beauty ?? BeautySettings.load(), faceSet: camera.faceSet,
                                            colours: camera.faceColours) ?? raw
        guard let cut = pipeline.stillCutout(jpeg) else { return }
        if isHost {
            if let image = CIImage(data: cut) { stills[index, default: [:]][me.id] = image }
            // Wait briefly for late stills, saying who for, then composite with whoever arrived (§8: patched in
            // when it lands).
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                for left in [2, 1] {
                    guard self.shots[index] == nil else { break }
                    let late = self.roster.map(\.id).filter { self.stills[index]?[$0] == nil }
                    if late.isEmpty { break }
                    self.setStillWait(index, late: late, seconds: left)
                    try? await Task.sleep(for: .seconds(1))
                }
                self.finishShot(index)
            }
        } else {
            for part in BoothWire.chunks(cut, shot: index, make: { .stillChunk(shot: $0, index: $1, count: $2, data: $3) }) { broadcast(part) }
        }
    }

    private func finishShotIfReady(_ index: Int) {
        if (stills[index]?.count ?? 0) >= roster.count { finishShot(index) }
    }

    private func setStillWait(_ index: Int, late: [UUID], seconds: Int) {
        stillWait = late.isEmpty ? nil : (index, late, seconds)
        broadcast(.stillWait(shot: index, late: late, seconds: seconds))
    }

    private func finishShot(_ index: Int) {
        guard isHost, shots[index] == nil, let jpeg = composeShot(index) else { return }
        if stillWait != nil { setStillWait(index, late: [], seconds: 0) }
        shots[index] = jpeg
        for part in BoothWire.chunks(jpeg, shot: index, make: { .shotChunk(shot: $0, index: $1, count: $2, data: $3) }) { broadcast(part) }
        startLook(index, advanceAfter: true)
    }

    /// A late friend's photo arrived after the shot was made: make it again with them in, without reopening the look.
    private func patchShot(_ index: Int) {
        guard isHost, let jpeg = composeShot(index) else { return }
        shots[index] = jpeg
        for part in BoothWire.chunks(jpeg, shot: index, make: { .shotChunk(shot: $0, index: $1, count: $2, data: $3) }) { broadcast(part) }
    }

    private func composeShot(_ index: Int) -> Data? {
        guard let pieces = stills[index], !pieces.isEmpty else { return nil }
        let size = CGSize(width: 1500, height: 2000)
        let people = roster.compactMap { p -> SceneLayout.Person? in
            guard let cut = pieces[p.id] else { return nil }
            return SceneLayout.Person(id: p.id, cutout: (cut.extent.width, cut.extent.height), faceHeight: nil,
                                      pinnedX: pins[p.id]?.x, pinnedFront: pins[p.id]?.front)
        }
        let image = GroupCompositor.compose(people.map { ($0.id, pieces[$0.id]!) }, placements: SceneLayout.place(people),
                                            background: GroupCompositor.background(theme, size: size), size: size)
        guard let cg = GPU.context.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.9)
    }

    /// Two seconds to look at the shot with the strip so far; then the host moves on to the next missing shot. A redo
    /// during the look cancels the move.
    private func startLook(_ index: Int, advanceAfter: Bool) {
        looking = index
        lookTask?.cancel()
        lookTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            if self.looking == index { self.looking = nil }
            guard advanceAfter, self.isHost else { return }
            let next = (0..<self.settings.shotCount).first { self.shots[$0] == nil } ?? self.settings.shotCount
            self.advance(to: next)
        }
    }

    // MARK: Live preview

    private func startCutoutStream() {
        let pipeline = self.pipeline
        camera.frameTap = { [weak self] frame in
            if let people = pipeline.peopleIfDue(frame) {
                Task { @MainActor in self?.sawPeople(people) }
            }
            guard let packed = pipeline.pack(frame) else { return }
            let time = Int64(Date.now.timeIntervalSince1970 * 1_000_000_000)
            Task { @MainActor in self?.ownFrame(packed, time: time) }
        }
    }

    /// The host dropped: keep going for 20 seconds, then end gracefully with every phone keeping its finished shots.
    private func startHostHold() {
        guard !isHost, hostHold == nil else { return }
        hostHold = 20
        Task { [weak self] in
            while let self, let left = self.hostHold, left > 0 {
                try? await Task.sleep(for: .seconds(1))
                if self.hostHold != nil { self.hostHold = left - 1 }
            }
            if let self, self.hostHold == 0 { self.status = .ended("host_left"); self.hostHold = nil }
        }
    }

    private func sawPeople(_ count: Int) {
        guard !extraDecided else { return }
        extraInFrame = count > 1 && !pipeline.onlyBiggest
    }

    /// "Hide them": only the biggest person in this phone's frame is cut out from now on, stills included.
    func hideOthersInFrame() {
        pipeline.onlyBiggest = true
        extraDecided = true
        extraInFrame = false
    }

    /// "They're with me": everyone in the frame stays in, and the booth doesn't ask again.
    func keepOthersInFrame() {
        extraDecided = true
        extraInFrame = false
    }

    /// When the host's phone gets hot or low on battery, the live preview drops from 30 to 20 a second; photos stay
    /// full quality (boards "Host phone hot or low battery").
    @ObservationIgnored private var lastComposite = CFAbsoluteTime.zero
    var hot: Bool { ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue }
    var lowBattery: Bool {
        let device = UIDevice.current
        return device.isBatteryMonitoringEnabled && device.batteryState == .unplugged && device.batteryLevel >= 0 && device.batteryLevel < 0.2
    }

    /// One composite at most every 1/30 s, or 1/20 s while warm; friends' frames count too.
    private func compositeIfDue(time: Int64) {
        let warm = hot || lowBattery
        if warm != hostWarm { hostWarm = warm; broadcast(.warm(warm)) }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastComposite >= (warm ? 1.0 / 20 : 1.0 / 30) else { return }
        lastComposite = now
        renderComposite(time: time)
    }

    private func ownFrame(_ packed: CVPixelBuffer, time: Int64) {
        if isHost {
            latestCutouts[me.id] = CutoutPipeline.unpack(packed)
            compositeIfDue(time: time)
        } else if let host = hostPeer {
            peers[host]?.sendFrame(packed, timeNs: time)
        }
    }

    private func receiveFrame(_ buffer: CVPixelBuffer, from peerId: String) {
        if isHost {
            guard let person = peerPeople[peerId] else { return }
            latestCutouts[person] = CutoutPipeline.unpack(buffer)
            compositeIfDue(time: Int64(Date.now.timeIntervalSince1970 * 1_000_000_000))
        } else {
            // The host's composite: show it.
            let image = CIImage(cvPixelBuffer: buffer)
            composite = GPU.context.createCGImage(image, from: image.extent)
        }
    }

    @ObservationIgnored private var compositeBuffer: CVPixelBuffer?

    private func renderComposite(time: Int64) {
        let size = CGSize(width: 540, height: 720)
        let people = roster.compactMap { p -> SceneLayout.Person? in
            guard let cut = latestCutouts[p.id] else { return nil }
            return SceneLayout.Person(id: p.id, cutout: (cut.extent.width, cut.extent.height), faceHeight: nil,
                                      pinnedX: pins[p.id]?.x, pinnedFront: pins[p.id]?.front)
        }
        // A slow friend is faded until their picture catches up (boards "Slow connection").
        let cuts = people.map { p -> (id: UUID, image: CIImage) in
            let cut = latestCutouts[p.id]!
            guard slowPeople.contains(p.id) else { return (p.id, cut) }
            return (p.id, cut.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.45)]))
        }
        let image = GroupCompositor.compose(cuts, placements: SceneLayout.place(people),
                                            background: GroupCompositor.background(theme, size: size), size: size, speaking: speaking)
        composite = GPU.context.createCGImage(image, from: image.extent)
        updateGuidance()
        checkCue(in: image)
        if compositeBuffer == nil {
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &compositeBuffer)
        }
        guard let compositeBuffer else { return }
        GPU.context.render(image, to: compositeBuffer)
        for peer in peers.values { peer.sendFrame(compositeBuffer, timeNs: time) }
    }

    /// Twice a second while shooting, the host names whoever is furthest off in their own frame and tells everyone.
    private func updateGuidance() {
        let now = CFAbsoluteTimeGetCurrent()
        guard isHost, now - lastGuidance > 0.5 else { return }
        lastGuidance = now
        var next: (person: UUID, hint: FramingHint)?
        if phase == "shooting", roster.count > 1 {
            let framings = roster.compactMap { p in latestCutouts[p.id].map { (id: p.id, framing: CutoutPipeline.framing(of: $0)) } }
            next = FramingHint.pick(framings).map { (person: $0.id, hint: $0.hint) }
        }
        guard next?.person != guidance?.person || next?.hint != guidance?.hint else { return }
        guidance = next
        broadcast(.guidance(next?.person, next?.hint))
    }

    // MARK: Voice (§5)

    /// Voice runs only after "I'm in" with the microphone allowed, never to friends in the same room, never when muted.
    @ObservationIgnored private var meter: Task<Void, Never>?

    /// Every 300 ms, read the microphone level and flag speaking (with a little hold so the glow doesn't flicker).
    private func startMeter() {
        guard meter == nil else { return }
        meter = Task { [weak self] in
            var quietFor = 0
            while let self, !Task.isCancelled {
                if self.micOn, let link = self.peers.values.first {
                    let level = await withCheckedContinuation { (c: CheckedContinuation<Double, Never>) in link.microphoneLevel { c.resume(returning: $0) } }
                    if level > 0.06 { quietFor = 0; self.setSpeaking(true) } else { quietFor += 1; if quietFor > 3 { self.setSpeaking(false) } }
                } else {
                    self.setSpeaking(false)
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    private func applyVoice() {
        startMeter()
        for (peerId, link) in peers {
            let person = peerPeople[peerId] ?? (peerId == hostPeer ? hostPerson : nil)
            let together = person.map { sameRoom.contains($0) && !voiceAnyway.contains($0) } ?? false
            link.setVoice(sending: micOn && !muted.contains(me.id) && !together && !voicePaused, hearing: !together && !voicePaused)
        }
    }

    /// Listening only (boards "Listening only and same room"): the microphone was declined or never allowed.
    var listeningOnly: Bool { AVAudioApplication.shared.recordPermission != .granted }

    /// The mic button: after the host muted you it talks again (boards "Muted by the host"); with no permission yet it
    /// asks; otherwise it mutes and unmutes.
    func toggleMic() {
        if muted.contains(me.id) {
            muted.remove(me.id)
            broadcast(.mute(me.id, false))
            if !listeningOnly { micOn = true }
            return
        }
        if !micOn, listeningOnly {
            Task { [weak self] in
                let granted = await Self.requestMicrophone()
                self?.micOn = granted
            }
            return
        }
        micOn.toggle()
    }

    /// Voice on with a same-room friend anyway, for headphones (boards "Two in one room, one elsewhere"). This phone only.
    private(set) var voiceAnyway: Set<UUID> = []

    func setVoiceAnyway(_ id: UUID, _ on: Bool) {
        if on { voiceAnyway.insert(id) } else { voiceAnyway.remove(id) }
        applyVoice()
    }

    // MARK: Calls and audio route (boards "Phone call, and AirPods")

    /// A phone or FaceTime call took the audio; voice comes back by itself when it ends and the booth keeps going.
    private(set) var voicePaused = false
    /// The headphones or AirPods in use, by name, or the last ones while switched to the speaker.
    private(set) var headphones: String?
    private(set) var onSpeakerOverride = false
    @ObservationIgnored private var audioObservers: [NSObjectProtocol] = []

    private func watchAudio() {
        guard audioObservers.isEmpty else { return }
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main,
                                                 using: Self.interruptionHandler { [weak self] began in
                                                     self?.voicePaused = began
                                                     self?.applyVoice()
                                                 }))
        audioObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main,
                                                 using: Self.routeHandler { [weak self] in self?.readRoute() }))
        readRoute()
    }

    nonisolated private static func interruptionHandler(_ apply: @escaping @MainActor @Sendable (Bool) -> Void) -> @Sendable (Notification) -> Void {
        { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in apply(began) }
        }
    }

    nonisolated private static func routeHandler(_ apply: @escaping @MainActor @Sendable () -> Void) -> @Sendable (Notification) -> Void {
        { _ in Task { @MainActor in apply() } }
    }

    private func readRoute() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let phones: [AVAudioSession.Port] = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .usbAudio]
        if let port = outputs.first(where: { phones.contains($0.portType) }) {
            headphones = port.portName
            onSpeakerOverride = false
        } else if !onSpeakerOverride {
            headphones = nil
        }
    }

    /// Tap the route pill: AirPods → speaker, and back.
    func switchAudioRoute() {
        let session = AVAudioSession.sharedInstance()
        if onSpeakerOverride {
            try? session.overrideOutputAudioPort(.none)
            onSpeakerOverride = false
        } else {
            try? session.overrideOutputAudioPort(.speaker)
            onSpeakerOverride = true
        }
        readRoute()
    }

    /// Called by the voice meter when this person starts or stops speaking.
    func setSpeaking(_ on: Bool) {
        guard on != speaking.contains(me.id) else { return }
        if on { speaking.insert(me.id) } else { speaking.remove(me.id) }
        broadcast(.speaking(me.id, on))
    }

    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: Clock

    private func startClockPings(_ link: PeerLink) {
        Task { [weak self] in
            for k in 0..<40 {
                guard let self, !Task.isCancelled else { return }
                link.send(.ping(sent: Self.now))
                try? await Task.sleep(for: .milliseconds(k < 10 ? 150 : 2000))
            }
        }
    }

    static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
}

extension ClockSync {
    /// The host's own clock: offset zero.
    static var identity: ClockSync {
        var c = ClockSync()
        c.add(.init(sent: 0, hostReceived: 0, hostSent: 0, received: 0))
        return c
    }
}
