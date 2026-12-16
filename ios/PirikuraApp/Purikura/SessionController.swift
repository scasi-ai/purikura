import AudioToolbox
import CoreImage
import Photos
import Vision
import PirikuraCore
import SwiftUI
import UIKit

/// Runs one booth session on this phone: wraps the core `BoothSession`, drives the guided shoot (pose prompt,
/// countdown, flash, two-second look) and keeps each shot's photo. Solo is this with one participant.
@Observable @MainActor
final class SessionController {
    struct Pose: Equatable {
        /// The pose's string key, so it can be spoken as well as shown.
        let titleKey: String
        let piri: Pino.Pose
        let framingKey: String

        init(title: String, piri: Pino.Pose, framing: String) {
            titleKey = title
            self.piri = piri
            framingKey = framing
        }

        var title: LocalizedStringKey { LocalizedStringKey(titleKey) }
        /// Framing guidance shown under the prompt.
        var framing: LocalizedStringKey { LocalizedStringKey(framingKey) }
        /// Close-up (head and shoulders) or half-body, for the dashed outline.
        var close: Bool { framingKey == "pk.frame.close" }
        /// What VoiceOver says as the shot comes up: the pose, then "Copy Pino!".
        func spoken(shot: Int, of count: Int) -> String {
            [String(localized: "pk.poseOf \(shot + 1) \(count)"),
             String(localized: String.LocalizationValue(titleKey)),
             String(localized: "pk.copyPiri")].joined(separator: ". ")
        }
    }

    /// Classic single poses (§7.3), cycled through the shots, with framing varying between close and half-body.
    static let soloPoses: [Pose] = [
        Pose(title: "pk.pose.peace", piri: .peace, framing: "pk.frame.close"),
        Pose(title: "pk.pose.heart", piri: .heart, framing: "pk.frame.half"),
        Pose(title: "pk.pose.surprised", piri: .wave, framing: "pk.frame.close"),
        Pose(title: "pk.pose.free", piri: .wave, framing: "pk.frame.half"),
        Pose(title: "pk.pose.cheek", piri: .peace, framing: "pk.frame.close"),
        Pose(title: "pk.pose.wink", piri: .heart, framing: "pk.frame.half"),
        Pose(title: "pk.pose.jump", piri: .wave, framing: "pk.frame.half"),
        Pose(title: "pk.pose.cute", piri: .heart, framing: "pk.frame.close"),
    ]

    private(set) var session: BoothSession
    /// This person's beauty and live face effect; applied on this phone only.
    var beauty = BeautySettings.load()
    var faceSet: FaceStickerSet?
    var faceColours = FaceColours()
    private(set) var photos: [Int: Data] = [:]
    /// Each shot's Live Photo moment (boards "Animated sheet"), when Live Photo was on for it.
    private(set) var liveMovies: [Int: URL] = [:]
    /// Each shot's stereo-pair HEIC (opens in 3D on Apple Vision Pro), when it was taken as a spatial photo.
    private(set) var spatialPhotos: [Int: Data] = [:]
    /// Each shot's slow-motion moment (Motion on), filmed just after the shutter.
    private(set) var motionClips: [Int: URL] = [:]
    /// Each shot's burst (Burst on): JPEG files of the frames as the camera made them, before beauty and effects,
    /// the shot first. Deleted on a retake and when the session goes into the album.
    private(set) var bursts: [Int: [URL]] = [:]
    /// The burst frame each shot uses (0, the shot itself, until another is picked).
    private(set) var burstPicks: [Int: Int] = [:]
    /// Shots where Vision found more than one person (boards "No clean cut-out").
    private(set) var extraPeople: Set<Int> = []
    private(set) var countdown: Int?
    private(set) var flashing = false
    private(set) var lastError: LocalizedStringKey?
    let me: Participant
    let camera: CameraController
    /// Solo can change it from the ⚙︎ chip mid-session.
    var theme: ThemePack
    private var shooting: Task<Void, Never>?
    /// Solo becomes a booth (boards "Solo becomes a booth"): set by the root, called by Invite friends.
    @ObservationIgnored var inviteFriends: (() -> Void)?

    init(session: BoothSession, me: Participant, camera: CameraController, theme: ThemePack) {
        self.session = session
        self.me = me
        self.camera = camera
        self.theme = theme
    }

    var settings: BoothSettings { session.settings }
    var isGroup: Bool { session.isGroup }

    /// The Solo timer chip: 3, 5 or 10 seconds before each shot (Shoot Together keeps the host's shared clock).
    private(set) var timerOverride: Int?
    var timerSeconds: Int { session.isGroup ? settings.countdown : (timerOverride ?? settings.countdown) }
    func cycleTimer() {
        let all = BoothSettings.countdowns
        let next = all[((all.firstIndex(of: timerSeconds) ?? 0) + 1) % all.count]
        timerOverride = next
    }
    var phase: BoothSession.Phase { session.phase }

    func pose(for shot: Int) -> Pose { Self.soloPoses[shot % Self.soloPoses.count] }

    // MARK: Shoot

    func start() {
        do { try session.start(by: me.id) } catch { return }
        BurstFiles.removeAll() // frames left by a session that never reached the album
        runShoot()
    }

    /// Auto shutter runs every shot through on its own; tap shutter waits for `shutterTapped()`.
    func runShoot() {
        shooting?.cancel()
        shooting = Task { [weak self] in
            while let self, !Task.isCancelled, case .shooting(let shot) = self.session.phase {
                if self.settings.shutter == .tap { return }
                if self.settings.shutter == .pose || self.settings.shutter == .smile {
                    await self.waitForCue()
                    guard !Task.isCancelled else { return }
                }
                await self.takeShot(shot)
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(2)) // the two-second look
                guard !Task.isCancelled, case .reviewing = self.session.phase else { return }
                try? self.session.next()
            }
        }
    }

    /// Hands-free shutter: waits for a ✌️ or a smile in the camera, or 8 seconds, whichever is first.
    private(set) var waitingForCue = false
    @ObservationIgnored private var cueSeen = false

    private func waitForCue() async {
        cueSeen = false
        waitingForCue = true
        let wanted = settings.shutter
        camera.frameTap = { [weak self] frame in
            let seen = wanted == .pose ? Cues.peace(in: frame) : Cues.smile(in: frame)
            if seen { Task { @MainActor in self?.cueSeen = true } }
        }
        let deadline = Date.now.addingTimeInterval(8)
        while !cueSeen, Date.now < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
        camera.frameTap = nil
        waitingForCue = false
    }

    /// Volume buttons and Camera Control (boards "Camera Control and buttons"): take the shot in tap mode, end the
    /// wait in hands-free modes, or move on from the two-second look.
    func hardwareShutter() {
        switch session.phase {
        case .shooting:
            if settings.shutter == .tap { shutterTapped() } else if waitingForCue { cueSeen = true }
        case .reviewing:
            continueShoot()
        default: break
        }
    }

    func shutterTapped() {
        guard case .shooting(let shot) = session.phase, countdown == nil else { return }
        Task { await takeShot(shot) }
    }

    /// Stops the Solo shoot for Invite friends and hands over the shots taken so far; they stay as you, solo.
    func handOverForBooth() -> [Int: Data] {
        try? session.convertToLive(by: me.id)
        shooting?.cancel()
        countdown = nil
        waitingForCue = false
        camera.frameTap = nil
        // Only finished shots, from the first: a shot half-way through is taken again together.
        var kept: [Int: Data] = [:]
        var index = 0
        while let photo = photos[index] { kept[index] = photo; index += 1 }
        return kept
    }

    /// Keep going after the look (tap shutter mode, or after a redo).
    func continueShoot() {
        guard case .reviewing = session.phase else { return }
        try? session.next()
        if settings.shutter != .tap { runShoot() }
    }

    func redo(_ shot: Int) {
        shooting?.cancel()
        do { try session.redo(shot, by: me.id) } catch { return }
        if settings.shutter != .tap { runShoot() }
    }

    private func takeShot(_ shot: Int) async {
        if UIAccessibility.isVoiceOverRunning {
            // The pose and "Copy Pino!" first, with time to hear them before the countdown starts.
            let pose = self.pose(for: shot)
            AccessibilityNotification.Announcement(pose.spoken(shot: shot, of: settings.shotCount)).post()
            try? await Task.sleep(for: .seconds(2.5))
            if Task.isCancelled { return }
        }
        for second in stride(from: timerSeconds, through: 1, by: -1) {
            countdown = second
            if UIAccessibility.isVoiceOverRunning {
                AccessibilityNotification.Announcement(String(second)).post()
            }
            BoothSounds.tick()
            BoothAudio.say(String(second))
            BoothAudio.tap()
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { countdown = nil; return }
        }
        countdown = nil
        do {
            flashing = true
            BoothAudio.say(String(localized: "pk.sayCheese.spoken"))
            BoothSounds.shutter()
            BoothAudio.tap(.medium)
            let data = try await Self.capture(camera, shot: shot)
            flashing = false
            BurstFiles.remove(bursts[shot] ?? [])
            bursts[shot] = camera.lastBurst.count > 1 ? camera.lastBurst : nil
            burstPicks[shot] = nil
            // Motion: a second of slow motion straight after the shutter, once the flash has gone.
            motionClips[shot] = await camera.recordMotion()
            let finished = Self.finish(data, beauty: beauty, faceSet: faceSet, colours: faceColours) ?? data
            photos[shot] = finished
            liveMovies[shot] = camera.lastLiveMovie
            spatialPhotos[shot] = camera.lastSpatial
            if let look = ShotLook.encode(liveLook) { doc.setStyle(look, on: shot, by: me.id) }
            if !session.isGroup, Self.peopleCount(finished) > 1 { extraPeople.insert(shot) } else { extraPeople.remove(shot) }
            try session.captured(at: shot)
        } catch {
            flashing = false
            lastError = "pk.error.capture"
        }
    }

    /// The camera's photo, or in debug runs with -PirikuraFixtureShots YES a stock portrait (the Simulator has no camera).
    static func capture(_ camera: CameraController, shot: Int) async throws -> Data {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "PirikuraFixtureShots") {
            let fixtures = FixtureShots.make()
            return fixtures[shot % max(1, fixtures.count)]
        }
        #endif
        return try await camera.capture()
    }

    /// Full beauty and the face effect on the full-resolution still, on this phone.
    nonisolated static func finish(_ data: Data, beauty: BeautySettings, faceSet: FaceStickerSet?,
                                   colours: FaceColours = FaceColours()) -> Data? {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return nil }
        var ci = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(image.imageOrientation))
        // Same contract as the live preview (Beauty.apply): a fresh, full-resolution detection here, not a
        // reused preview-frame cache, so export matches whatever the shooter last saw on screen.
        let v = beauty.resolved
        let faces = (v.skin > 0 || v.eyes > 0 || v.face > 0) ? Beauty.faces(in: ci) : []
        ci = Beauty.apply(ci, beauty, faces: faces)
        if colours.isOn {
            let person = colours.hair != nil ? CameraLooks.personMask(ci, accurate: true) : nil
            ci = FaceColourFX.apply(ci, colours, person: person)
        }
        if let faceSet { ci = FaceStickers.overlayLive(faceSet, on: ci) }
        guard let out = GPU.context.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: out).jpegData(compressionQuality: 0.92)
    }

    nonisolated static func peopleCount(_ jpeg: Data) -> Int {
        guard let cg = UIImage(data: jpeg)?.cgImage else { return 0 }
        let request = VNGeneratePersonInstanceMaskRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return request.results?.first?.allInstances.count ?? 0
    }

    /// "Hide them": blur everyone except the biggest person in the shot. Hidden people never leave the phone.
    func hideOthers(in shot: Int) {
        defer { extraPeople.remove(shot) }
        guard let data = photos[shot], let image = UIImage(data: data), let cg = image.cgImage else { return }
        let request = VNGeneratePersonInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        try? handler.perform([request])
        guard let result = request.results?.first, result.allInstances.count > 1 else { return }
        // The biggest instance is the owner; everything else gets blurred out.
        var sizes: [(Int, Int)] = []
        for instance in result.allInstances {
            if let mask = try? result.generateScaledMaskForImage(forInstances: [instance], from: handler) {
                CVPixelBufferLockBaseAddress(mask, .readOnly)
                let area = CVPixelBufferGetWidth(mask) * CVPixelBufferGetHeight(mask)
                let base = CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to: Float32.self)
                var on = 0
                for i in stride(from: 0, to: area, by: 16) where base[i] > 0.5 { on += 1 }
                CVPixelBufferUnlockBaseAddress(mask, .readOnly)
                sizes.append((instance, on))
            }
        }
        let others = IndexSet(sizes.sorted { $0.1 > $1.1 }.dropFirst().map(\.0))
        guard let otherMask = try? result.generateScaledMaskForImage(forInstances: others, from: handler) else { return }
        let source = CIImage(cgImage: cg)
        let blurred = source.clampedToExtent().applyingGaussianBlur(sigma: 40).cropped(to: source.extent)
        let out = blurred.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: source, kCIInputMaskImageKey: CIImage(cvPixelBuffer: otherMask)])
        if let made = GPU.context.createCGImage(out, from: source.extent), let jpeg = UIImage(cgImage: made, scale: 1, orientation: image.imageOrientation).jpegData(compressionQuality: 0.92) {
            photos[shot] = jpeg
            composites = composites.filter { !$0.key.hasPrefix("\(shot)-") }
        }
    }

    func keepOthers(in shot: Int) { extraPeople.remove(shot) }

    /// Burst: use another frame for this shot. Beauty and the face effects are applied to it as to the shot.
    func pickBurst(_ index: Int, for shot: Int) {
        guard let frames = bursts[shot], frames.indices.contains(index), (burstPicks[shot] ?? 0) != index else { return }
        burstPicks[shot] = index
        let file = frames[index]
        let (beauty, faceSet, colours) = (beauty, faceSet, faceColours)
        Task {
            let made: Data? = await Task.detached(priority: .userInitiated) {
                guard let frame = try? Data(contentsOf: file) else { return nil }
                return Self.finish(frame, beauty: beauty, faceSet: faceSet, colours: colours) ?? frame
            }.value
            guard let finished = made, (burstPicks[shot] ?? 0) == index else { return }
            photos[shot] = finished
            composites = composites.filter { !$0.key.hasPrefix("\(shot)-") }
            if !session.isGroup, Self.peopleCount(finished) > 1 { extraPeople.insert(shot) } else { extraPeople.remove(shot) }
        }
    }

    // MARK: Rakugaki

    private(set) var doc = RakugakiDocument()
    private(set) var images: [String: UIImage] = [:]
    @ObservationIgnored private var composites: [String: UIImage] = [:]

    var shotIndices: [Int] { session.shots.map(\.index).sorted() }
    func items(on shot: Int) -> [RakugakiDocument.Item] { doc.items(on: shot) }
    var canUndo: Bool { doc.canUndo(me.id) }
    var canRedo: Bool { doc.canRedo(me.id) }

    /// The shot's photo with its background swap and AI style, both made on the phone. Backgrounds are a theme pack,
    /// "world.<scene>" or "img.<ref>" (an AI background); styles are ArtStyle raw values.
    func photo(_ shot: Int) -> UIImage? {
        _ = styleImagesVersion
        guard let data = photos[shot], let original = UIImage(data: data) else { return nil }
        let background = doc.backgrounds[shot]
        let style = previewStyle?.shot == shot ? previewStyle?.style : doc.styles[shot]
        guard background != nil || style != nil else { return original }
        let key = "\(shot)-\(background ?? "")-\(style ?? "")"
        if let cached = composites[key] { return cached }
        var result = original
        if let background, let backdrop = backdropImage(background, size: original.size) {
            result = BackgroundSwap.render(result, onto: backdrop) ?? result
        }
        if let look = ShotLook.decode(style), let cg = result.cgImage {
            let input = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(result.imageOrientation))
            let styled = NativeFilters.apply(look, to: input)
            if let out = GPU.context.createCGImage(styled, from: input.extent) { result = UIImage(cgImage: out) }
        } else if let style, let art = ArtStyle(rawValue: style) {
            if art.needsPlayground, let image = styleImages["\(shot)-\(style)"] {
                result = image
            } else if let cg = result.cgImage {
                let styled = art.apply(CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(result.imageOrientation)))
                if let out = GPU.context.createCGImage(styled, from: styled.extent) { result = UIImage(cgImage: out) }
            }
        }
        composites[key] = result
        return result
    }

    @ObservationIgnored private var styleImages: [String: UIImage] = [:]
    /// Bumped when a style picture arrives, so shots drawn before it redraw (photo(_:) reads it).
    private var styleImagesVersion = 0

    /// "Applying Anime…" on the shot while an AI tool works (boards 7.4+ "AI working").
    var aiWorking: LocalizedStringKey?

    /// Sheet customising (boards 7.5): title, frame colour and lettering, shared by preview and saved sheet.
    var sheetTitle = String(localized: "pk.sheetTitle")
    var sheetFrame = 0
    /// Pop, Rounded, Handwritten or Neon (SheetLettering raw values).
    var sheetLettering = "pop"

    /// The shot exactly as taken (no look or background), for cut-outs.
    func originalPhoto(_ shot: Int) -> Data? { photos[shot] }

    /// A look being tried in the Filters sheet: shown on the canvas, not yet in the document.
    var previewStyle: (shot: Int, style: String?)?

    /// The shot as taken, small, for filter thumbnails.
    func baseThumbnail(_ shot: Int) -> CGImage? {
        guard let data = photos[shot], let image = UIImage(data: data) else { return nil }
        let side: CGFloat = 400
        let scale = side / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }

    /// The live camera filter (Shoot → ⚙︎ → Filters). Each shot taken with it keeps it as that shot's look.
    var liveLook = LookRecipe(intensity: 1) { didSet { camera.look(liveLook) } }

    /// Keeps an AI style's picture of a shot, and in Shoot Together sends it to friends so the style shows there too.
    func storeStyleImage(_ data: Data, for shot: Int, style: String) {
        keepStyleImage(data, shot: shot, style: style)
        if let live {
            for part in BoothWire.imageChunks(data, ref: BoothWire.styleImageRef(shot: shot, style: style)) { live.broadcast(part) }
        }
    }

    private func keepStyleImage(_ data: Data, shot: Int, style: String) {
        styleImages["\(shot)-\(style)"] = UIImage(data: data)
        imageData[BoothWire.styleImageRef(shot: shot, style: style)] = data
        // A new picture for this shot's style replaces any composite made before it arrived, and redraws the shot.
        composites = composites.filter { !$0.key.hasPrefix("\(shot)-") }
        styleImagesVersion += 1
    }

    /// Keeps an image for decorations and backgrounds, and in Shoot Together sends it to friends so they can draw it.
    func storeImage(_ data: Data) -> String {
        let ref = UUID().uuidString
        images[ref] = UIImage(data: data)
        imageData[ref] = data
        if let live { for part in BoothWire.imageChunks(data, ref: ref) { live.broadcast(part) } }
        return ref
    }

    private func backdropImage(_ id: String, size: CGSize) -> UIImage? {
        if id.hasPrefix("img."), let image = images[String(id.dropFirst(4))] { return image }
        let pack = ThemePack(rawValue: id) ?? theme
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let base = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colours = pack.backgroundStops.map { UIColor($0).cgColor } as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: nil) {
                context.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
        if id.hasPrefix("world."), let scene = WorldScene(rawValue: String(id.dropFirst(6))) {
            return WorldScene.compose(base, under: scene.render(size: size), size: size) ?? base
        }
        return base
    }

    /// Name tags over each person from their join name (§7.4), spread across the shot.
    func addNameTags(on shot: Int) {
        let people = session.participants
        for (k, person) in people.enumerated() {
            let x = (Double(k) + 0.5) / Double(max(1, people.count))
            doc.add(.nameTag(person.id), to: shot, at: Point(x: x, y: 0.2), by: me.id)
            share()
        }
    }

    var names: [UUID: String] { Dictionary(uniqueKeysWithValues: session.participants.map { ($0.id, $0.displayName) }) }

    @discardableResult
    func decorate(_ content: RakugakiDocument.Content, on shot: Int, motion: String? = nil) -> RakugakiDocument.Item {
        defer { share() }
        return doc.add(content, to: shot, by: me.id, motion: motion)
    }

    @discardableResult
    func decorate(image data: Data, on shot: Int, motion: String? = nil, art: String? = nil) -> RakugakiDocument.Item {
        let ref = storeImage(data)
        defer { share() }
        return doc.add(.image(ref), to: shot, by: me.id, motion: motion, art: art)
    }

    /// Whether any sticker on these shots moves (animated stickers).
    func hasMotion(on shots: [Int]) -> Bool { shots.contains { items(on: $0).contains { $0.motion != nil || $0.isAnimated3D } } }

    /// The finished sheet at every tenth of a second through one loop of the sticker motions, for the animated sheet
    /// video. Empty when nothing moves (the video then animates the printed sheet as before) or for postcards.
    func renderStickerFrames(width: CGFloat = 720) -> [CGImage] {
        guard postcardChoice == nil, let choice = sheetChoice, hasMotion(on: choice.shots) else { return [] }
        let height = width * CGFloat(SheetTemplate.pixelSize.height) / CGFloat(SheetTemplate.pixelSize.width)
        let count = Int((StickerMotion.loop * Double(SheetAnimator.stickerFPS)).rounded())
        return (0..<count).compactMap { k in
            let view = SheetView(template: choice.template, shots: choice.arranged, controller: self,
                                 time: Double(k) / Double(SheetAnimator.stickerFPS))
                .frame(width: width, height: height)
                .environment(\.themePack, theme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            return renderer.cgImage
        }
    }

    func edit(_ change: (inout RakugakiDocument, UUID) -> Void) { change(&doc, me.id); share() }
    func undo() { doc.undo(me.id); share() }
    func redoEdit() { doc.redo(me.id); share() }

    // MARK: Live

    /// In Shoot Together, every edit goes to friends and theirs come back (§4: strokes appear live).
    @ObservationIgnored weak var live: LiveBooth?

    func attach(_ live: LiveBooth) {
        self.live = live
        live.rakugakiOps = { [weak self] ops in
            self?.doc.applyRemote(ops)
            self?.presence.finished(ops)
        }
        live.rakugakiLive = { [weak self] wire in self?.receiveLive(wire) }
        // Group rakugaki runs on the host's timer: its start time and its +30 s reach every phone.
        live.rakugakiBegan = { [weak self] date in self?.beginRakugaki(at: date) }
        live.rakugakiExtend = { [weak self] in
            guard let self else { return }
            try? self.session.extend(by: self.session.host.id)
        }
        if let start = live.rakugakiStartedAt { beginRakugaki(at: start) }
        if live.rakugakiExtended { try? session.extend(by: session.host.id) }
        live.rakugakiShot = { [weak self] index, data in self?.receiveShot(index, data) }
        live.rakugakiLinkUp = { [weak self] in self?.askToCatchUp() }
        live.rakugakiCatchUp = { [weak self] peer in self?.catchUp(peer) }
        startPresence()
        // Arriving late (shots still missing): ask the host for everything so far.
        if !live.isHost, live.shots.count < live.settings.shotCount { askToCatchUp() }
    }

    func adoptLiveShots(_ shots: [Int: Data], roster: [Participant]) {
        photos = shots
        session.adoptShots(Array(shots.keys), roster: roster)
    }

    private func share() {
        let ops = doc.takeLastOps()
        if let live, !ops.isEmpty { live.sendRakugaki(ops) }
    }
    /// Picks an object up; fails while a friend holds it. Friends see "✋ name" on it until it's let go.
    func grab(_ id: UUID) -> Bool {
        let had = doc.held[id] == me.id
        guard doc.grab(id, by: me.id) else { return false }
        if !had { live?.broadcast(.hold(id: me.id, item: id, holding: true)) }
        return true
    }

    func release(_ id: UUID) {
        guard doc.held[id] == me.id else { return }
        doc.release(id, by: me.id)
        live?.broadcast(.hold(id: me.id, item: id, holding: false))
    }

    /// The eraser removes the topmost stroke passing near the finger.
    func erase(near point: Point, on shot: Int) {
        let hit = doc.items(on: shot).reversed().first { item in
            guard case .stroke(let pen, _, let width, let points) = item.content else { return false }
            // A roll stamp's pattern is much taller than its line.
            let reach = max(0.02, width / 400 * (pen == .heartRoll ? HeartRoll.height / 2 : 1))
            return points.contains { abs($0.x - point.x) < reach && abs($0.y - point.y) < reach }
        }
        if let hit { doc.delete(hit.id, on: shot, by: me.id); share() }
    }

    // MARK: Decorating together (boards 7.4 "Rakugaki (group)")

    /// Friends' markers: the shot each is on, their finger, and strokes they're drawing right now.
    private(set) var presence = RakugakiPresence()
    @ObservationIgnored private var presenceThrottle = SendThrottle(interval: 0.1)
    @ObservationIgnored private var myPresence: (shot: Int, point: Point?) = (0, nil)
    @ObservationIgnored private var presenceTask: Task<Void, Never>?
    @ObservationIgnored private var lastHeartbeat = 0.0

    var isTogether: Bool { live != nil }
    static var presenceClock: Double { Date.now.timeIntervalSinceReferenceDate }

    /// Each person's colour, the same on every phone (their place in the roster).
    func colourIndex(of person: UUID) -> Int { RakugakiPresence.colourIndex(of: person, in: session.participants.map(\.id)) }

    /// The friend holding an object right now, for "✋ Mei" on it (nil when no one, or only this person, holds it).
    func holder(of item: UUID) -> UUID? { doc.held[item].flatMap { $0 == me.id ? nil : $0 } }

    /// Where this person is decorating, sent about 10 times a second while the finger moves, and at once on a shot
    /// change or when the finger goes down or lifts.
    func movePresence(shot: Int, point: Point?) {
        guard let live else { return }
        let changed = shot != myPresence.shot || (point == nil) != (myPresence.point == nil)
        myPresence = (shot, point)
        let now = Self.presenceClock
        if changed { presenceThrottle.reset() }
        guard presenceThrottle.ready(at: now) else { return }
        lastHeartbeat = now
        live.broadcast(.presence(id: me.id, shot: shot, x: point?.x, y: point?.y))
    }

    private func receiveLive(_ wire: BoothWire) {
        let now = Self.presenceClock
        switch wire {
        case .presence(let id, let shot, let x, let y):
            guard id != me.id else { return }
            let point = x.flatMap { x in y.map { Point(x: x, y: $0) } }
            presence.update(id, shot: shot, point: point, at: now)
        case .imageChunk(let ref, let index, let count, let data):
            guard let whole = imageParts.add(key: ref, index: index, count: count, data: data) else { return }
            if let found = BoothWire.styleImage(from: ref) {
                keepStyleImage(whole, shot: found.shot, style: found.style)
            } else if images[ref] == nil {
                images[ref] = UIImage(data: whole)
                imageData[ref] = whole
            }
        case .rakugakiSnapshot(let part, let count, let ops):
            snapshotParts[part] = ops
            guard snapshotParts.count >= count else { return }
            let all = (0..<count).flatMap { snapshotParts[$0] ?? [] }
            doc.adopt(all)
            presence.finished(all)
            snapshotParts = [:]
        case .rakugakiState(let elapsed, let extended, let holds):
            session.adoptRakugakiClock(startedAt: elapsed.map { Date.now.addingTimeInterval(-$0) }, extended: extended)
            doc.adoptHolds(holds, keeping: me.id)
        case .extend:
            try? session.extend(by: session.host.id)
        case .hold(let person, let item, let holding):
            guard person != me.id else { return }
            doc.remoteHold(item, by: person, holding: holding)
        case .liveStroke(let id, let author, let shot, let pen, let colour, let width, let from, let points):
            guard author != me.id, !doc.items(on: shot).contains(where: { $0.id == id }) else { return }
            presence.stroke(id, author: author, shot: shot, pen: pen, colour: colour, width: width, from: from, points: points, at: now)
        default: break
        }
    }

    @ObservationIgnored private var imageParts = ChunkAssembler()
    /// Every image's bytes by ref (style pictures under their style ref), so the host can catch a late guest up.
    @ObservationIgnored private var imageData: [String: Data] = [:]
    @ObservationIgnored private var snapshotParts: [Int: [RakugakiDocument.Op]] = [:]

    // MARK: Catching up (joining late, or coming back after a drop)

    private func askToCatchUp() {
        guard let live, !live.isHost, case .rakugaki = session.phase else { return }
        snapshotParts = [:]
        live.broadcast(.catchUp(me.id))
    }

    /// Host: after LiveBooth has resent the shots, send this guest every image and then the decoration so far.
    private func catchUp(_ peer: String) {
        guard let live else { return }
        for (ref, data) in imageData {
            for part in BoothWire.imageChunks(data, ref: ref) { live.send(part, to: peer) }
        }
        for part in BoothWire.snapshot(doc.snapshot()) { live.send(part, to: peer) }
        let elapsed = session.rakugakiStartedAt.map { Date.now.timeIntervalSince($0) }
        live.send(.rakugakiState(elapsed: elapsed, extended: session.extended, holds: doc.held), to: peer)
    }

    /// Guest: a group shot that arrived while decorating (catching up), added to the shots being decorated.
    private func receiveShot(_ index: Int, _ data: Data) {
        guard case .rakugaki = session.phase else { return }
        photos[index] = data
        composites = composites.filter { !$0.key.hasPrefix("\(index)-") }
        if !shotIndices.contains(index) {
            session.adoptShots(Array(photos.keys), roster: live?.roster ?? session.participants)
        }
    }
    @ObservationIgnored private var strokeThrottle = SendThrottle(interval: 0.1)
    @ObservationIgnored private var streamed: (id: UUID, count: Int)?

    /// The stroke under the finger, sent to friends about 10 times a second so it appears while it's drawn (boards
    /// 7.4a step 2). Only the new points go each time.
    func streamStroke(_ id: UUID, points: [Point], on shot: Int, pen: RakugakiDocument.Pen, colour: UInt32, width: Double) {
        guard let live, pen != .eraser else { return }
        if streamed?.id != id { streamed = (id, 0); strokeThrottle.reset() }
        let sent = streamed?.count ?? 0
        guard points.count > 1, points.count > sent, strokeThrottle.ready(at: Self.presenceClock) else { return }
        live.broadcast(.liveStroke(id: id, author: me.id, shot: shot, pen: pen, colour: colour, width: width,
                                   from: sent, points: Array(points[sent...])))
        streamed = (id, points.count)
    }

    /// The finished stroke, with the id it streamed under so friends swap the live copy for it.
    func finishStroke(_ id: UUID, points: [Point], on shot: Int, pen: RakugakiDocument.Pen, colour: UInt32, width: Double) {
        defer { share() }
        if streamed?.id == id { streamed = nil }
        doc.add(.stroke(pen: pen, colour: colour, width: width, points: points), to: shot, by: me.id, id: id)
    }

    /// Once a second: forget friends who went quiet, and send a heartbeat so markers recover from a lost message.
    private func startPresence() {
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.tickPresence()
            }
        }
    }

    private func tickPresence() {
        let now = Self.presenceClock
        var next = presence
        let gone = next.prune(at: now)
        if next != presence { presence = next }
        // A friend who went quiet lets go of whatever they held.
        for person in gone { doc.releaseAll(by: person) }
        // Someone who joined during rakugaki gets a name and colour here too.
        if let live, !live.roster.isEmpty, live.roster != session.participants { session.adoptRoster(live.roster) }
        guard case .rakugaki = session.phase else { return }
        if now - lastHeartbeat >= 2, let live {
            lastHeartbeat = now
            live.broadcast(.presence(id: me.id, shot: myPresence.shot, x: myPresence.point?.x, y: myPresence.point?.y))
        }
    }

    // MARK: Sheets and reveal

    struct SheetChoice: Equatable {
        let template: SheetTemplate; let hero: Int; let shots: [Int]
        /// The shots slot by slot after Drag to swap (boards 7.5 customise); nil is the template's own order.
        var order: [Int]? = nil
        var arranged: [Int] { order ?? SheetTemplate.arrange(shots: shots, hero: hero) }
    }
    private(set) var sheetChoice: SheetChoice?

    func chooseSheet(template: SheetTemplate, hero: Int, shots: [Int], order: [Int]? = nil) {
        if shots.count == 6, shotIndices.count > 6 { try? session.pick(shots, for: me.id) }
        sheetChoice = SheetChoice(template: template, hero: hero, shots: shots, order: order)
        try? session.reveal()
    }

    @ObservationIgnored private(set) var postcardChoice: PostcardChoice?
    /// The greeting picked while decorating a postcard (boards "Decorate and greet"); the designer starts from it.
    var postcardGreeting: String?

    func choosePostcard(_ choice: PostcardChoice) {
        postcardChoice = choice
        sheetChoice = SheetChoice(template: .spotlight, hero: shotIndices.first ?? 0, shots: shotIndices)
        try? session.reveal()
    }

    /// Print chosen in the postcard designer: the reveal opens Print as soon as its buttons come in.
    @ObservationIgnored var printWhenRevealed = false

    func renderPostcardBack() -> UIImage? { postcardChoice.flatMap { Self.renderBack($0) } }

    /// The hagaki address side for a postcard with an address back, at print size.
    static func renderBack(_ choice: PostcardChoice) -> UIImage? {
        guard let back = choice.back else { return nil }
        let size = PostcardSize.hagaki.pixelSize
        let renderer = ImageRenderer(content: PostcardBack(name: back.name, address: back.address, postalCode: back.postalCode)
            .frame(width: CGFloat(size.width), height: CGFloat(size.height)))
        renderer.scale = 1
        return renderer.uiImage
    }

    /// A postcard front at print size, for the postcard session or for Add a postcard at the reveal.
    func renderPostcard(_ card: PostcardChoice) -> UIImage? {
        let size = card.size.pixelSize
        let colours: [Color] = [theme.pop, theme.pop2, Color(hex: 0xFFD23F), .white]
        let view = PostcardView(controller: self, shot: card.shot ?? shotIndices.first ?? 0, greeting: card.greeting,
                                frameColour: colours[min(max(card.frame, 0), 3)])
            .frame(width: CGFloat(size.width), height: CGFloat(size.height))
            .environment(\.themePack, theme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.uiImage
    }

    /// The finished output's layout, for the animated sheet: a template raw value or "postcard.<size>".
    var layoutKey: String? {
        if let card = postcardChoice { return "postcard." + card.size.rawValue }
        return sheetChoice?.template.rawValue
    }

    /// Renders the sheet (or the postcard front) at full size through the same SwiftUI views used on screen.
    func renderSheet() -> UIImage? {
        if let card = postcardChoice { return renderPostcard(card) }
        guard let choice = sheetChoice else { return nil }
        let view = SheetView(template: choice.template, shots: choice.arranged, controller: self)
            .frame(width: CGFloat(SheetTemplate.pixelSize.width), height: CGFloat(SheetTemplate.pixelSize.height))
            .environment(\.themePack, theme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.uiImage
    }

    func renderShot(_ shot: Int) -> UIImage? {
        let view = ShotCanvas(photo: photo(shot), items: items(on: shot), images: images)
            .frame(width: 1200, height: 1600)
            .environment(\.themePack, theme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.uiImage
    }

    /// The sheet placed on its theme background at a share size; never cropped.
    func renderShare(_ size: ShareSize) -> UIImage? {
        guard let sheet = renderSheet() else { return nil }
        return Self.renderShare(sheet, size: size, theme: theme)
    }

    /// Any finished sheet (also one from the album) placed on a theme background at a share size.
    static func renderShare(_ sheet: UIImage, size: ShareSize, theme: ThemePack) -> UIImage {
        if size == .sheet { return sheet }
        let (w, h) = (CGFloat(size.pixelSize.width), CGFloat(size.pixelSize.height))
        let frame = size.sheetFrame()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { context in
            let colours = theme.backgroundStops.map { UIColor($0).cgColor } as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: nil) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            }
            sheet.draw(in: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height))
        }
    }

    /// Saves the sheet and every decorated shot (add-only permission; raw shots are not kept).
    /// How a save to Photos went (boards 7.5–7.6+ "Saved" and "Photos not allowed", plus low storage).
    enum SaveOutcome: Equatable {
        case saved(shots: Int)
        case denied
        /// Not enough free space; about this many MB need freeing.
        case lowSpace(megabytes: Int)
        case failed
    }

    /// Each sheet window's Live Photo moment, in window order (nil where that shot has none).
    var slotMoments: [URL?] {
        let order: [Int]
        if let card = postcardChoice {
            order = [card.shot ?? shotIndices.first ?? 0]
        } else if let choice = sheetChoice {
            order = SheetTemplate.arrange(shots: choice.shots, hero: choice.hero)
        } else {
            return []
        }
        // Slow motion, where it was filmed, is the livelier moment.
        return order.map { motionClips[$0] ?? liveMovies[$0] }
    }

    /// The sheet, then each decorated shot: a real Live Photo where the shot has a Live Photo moment.
    func saveToPhotos() async -> SaveOutcome {
        var items: [PhotoItem] = []
        if let sheet = renderSheet() { items.append(.picture(sheet)) }
        for index in shotIndices {
            guard let shot = renderShot(index) else { continue }
            if let movie = liveMovies[index], let key = await LivePhoto.contentIdentifier(of: movie),
               let still = LivePhoto.pairedStill(shot, identifier: key) {
                items.append(.live(still: still, movie: movie))
            } else {
                items.append(.picture(shot))
            }
            // The spatial photo goes in alongside, as its own picture (3D on Apple Vision Pro).
            if let spatial = spatialPhotos[index] { items.append(.spatial(spatial)) }
            if let clip = motionClips[index] { items.append(.video(clip)) }
        }
        return await Self.save(items)
    }

    /// One thing to add to Photos.
    enum PhotoItem: Sendable {
        case picture(UIImage)
        /// A still and its movie, joined as one Live Photo.
        case live(still: Data, movie: URL)
        /// A stereo-pair HEIC, saved as a spatial photo.
        case spatial(Data)
        /// A slow-motion moment, saved as a video.
        case video(URL)
    }

    /// The spatial photos taken this session, in shot order.
    var spatialShots: [Data] { shotIndices.compactMap { spatialPhotos[$0] } }

    /// Saves pictures to Photos with add-only access; `.saved(shots:)` counts all but the first.
    static func save(_ images: [UIImage]) async -> SaveOutcome {
        await save(images.map(PhotoItem.picture))
    }

    static func save(_ items: [PhotoItem]) async -> SaveOutcome {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        // Roughly 3 MB a picture in Photos (a Live Photo's movie about as much again), plus headroom.
        let movies = items.filter { if case .live = $0 { true } else { false } }.count
        let needed = Int64(items.count + movies) * 3_000_000 + 20_000_000
        if let short = spaceShortfall(needing: needed) { return .lowSpace(megabytes: short) }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for item in items {
                    switch item {
                    case .picture(let image): _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
                    case .live(let still, let movie): LivePhoto.addToLibrary(still: still, movie: movie)
                    case .spatial(let heic): SpatialLibrary.addToLibrary(heic)
                    case .video(let url):
                        let options = PHAssetResourceCreationOptions()
                        options.shouldMoveFile = false
                        PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
                    }
                }
            }
            let spatial = items.filter {
                switch $0 {
                case .spatial, .video: true
                default: false
                }
            }.count
            return .saved(shots: max(0, items.count - spatial - 1))
        } catch {
            return spaceShortfall(needing: needed).map { .lowSpace(megabytes: $0) } ?? .failed
        }
    }

    /// MB to free before `bytes` fit, or nil when there's room (or the free space can't be read).
    static func spaceShortfall(needing bytes: Int64) -> Int? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let available = values.volumeAvailableCapacityForImportantUsage, available < bytes else { return nil }
        return Int(((bytes - available) + 999_999) / 1_000_000)
    }

    /// Prints the sheet (or postcard, front then address back) with AirPrint; sticker paper adds a cut line around
    /// each shot (boards 7.6 "Print on sticker paper").
    func printSheet(stickerPaper: Bool = false) {
        guard let sheet = renderSheet() else { return }
        Self.presentPrint(sheet, back: renderPostcardBack(),
                          cutLines: stickerPaper && postcardChoice == nil ? SheetAnimator.slots(layoutKey) : nil)
    }

    /// AirPrint for any finished sheet or postcard, from the reveal or the album.
    static func presentPrint(_ front: UIImage, back: UIImage? = nil, cutLines: [PirikuraCore.NormalizedRect]? = nil) {
        let sheet = cutLines.map { withCutLines(front, slots: $0) } ?? front
        let info = UIPrintInfo.printInfo()
        info.outputType = .photo
        info.jobName = "Pirikura"
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        if let back {
            // Hagaki with an address side: front then back, printed double-sided where the printer can.
            info.duplex = .longEdge
            controller.printingItems = [sheet, back]
        } else {
            controller.printingItem = sheet
        }
        controller.present(animated: true)
    }

    /// The sheet with a thin dashed cut line just outside each shot, for 4×6 sticker paper.
    static func withCutLines(_ image: UIImage, slots: [PirikuraCore.NormalizedRect]) -> UIImage {
        let size = image.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            cg.setStrokeColor(UIColor(white: 0.5, alpha: 0.75).cgColor)
            cg.setLineWidth(max(2, size.width * 0.0025))
            cg.setLineDash(phase: 0, lengths: [size.width * 0.012, size.width * 0.008])
            let gap = size.width * 0.008
            for r in slots {
                let rect = CGRect(x: r.x * size.width, y: r.y * size.height, width: r.width * size.width, height: r.height * size.height)
                    .insetBy(dx: -gap, dy: -gap)
                cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: size.width * 0.02).cgPath)
            }
            cg.strokePath()
        }
    }

    /// Keeps the finished sheet and decorated shots in the album; raw shots and other people's pictures are dropped (§9).
    func archive(to album: AlbumStore) {
        guard let sheet = renderSheet() else { return }
        album.save(sheet: sheet, shots: shotIndices.compactMap(renderShot), names: session.participants.map(\.displayName),
                   theme: theme, output: session.output.rawValue, layout: layoutKey, spatial: spatialShots,
                   moments: slotMoments)
        photos = [:]
        composites = [:]
        BurstFiles.remove(bursts.values.flatMap { $0 })
        bursts = [:]
        burstPicks = [:]
    }

    // MARK: After rakugaki

    /// Solo starts its timer now; in Shoot Together every phone uses the host's start (until it arrives, the full time shows).
    func beginRakugaki() {
        if let live {
            if let start = live.rakugakiStartedAt { beginRakugaki(at: start) }
        } else {
            beginRakugaki(at: .now)
        }
    }

    private func beginRakugaki(at date: Date) {
        guard session.rakugakiStartedAt == nil else { return }
        try? session.beginRakugaki(at: date)
    }

    /// What friends are choosing in the sheet chooser, in roster order (boards 7.5).
    var friendsSheetChoices: [(name: String, template: SheetTemplate)] {
        guard let live else { return [] }
        return session.participants.compactMap { person in
            guard person.id != me.id, let raw = live.sheetChoices[person.id], let template = SheetTemplate(rawValue: raw) else { return nil }
            return (person.displayName, template)
        }
    }

    func shareSheetChoice(_ template: SheetTemplate) { live?.shareSheetChoice(template.rawValue) }

    /// Only the host can add +30 s to a group's rakugaki (Solo: the person themselves).
    var canExtend: Bool { live?.isHost ?? true }

    func extendRakugaki() {
        guard canExtend else { return }
        try? session.extend(by: me.id)
        live?.extendRakugaki()
    }
    func finishRakugaki() { try? session.finishRakugaki(at: .now, by: me.id) }
    func pick(_ shots: [Int]) throws { try session.pick(shots, for: me.id) }
    func reveal() { try? session.reveal() }
    func finish() { shooting?.cancel(); session.finish() }
}

/// Booth sounds play locally on each phone and respect the silent switch (owner ruling): system sounds are silenced by
/// the switch, and the countdown is always visual plus haptics.
enum BoothSounds {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "pk.musicOn") as? Bool ?? true }
    static func tick() { if enabled { AudioServicesPlaySystemSound(1104) } }
    static func shutter() { if enabled { AudioServicesPlaySystemSound(1108) } }
}

/// Per-shot background swap (§7.4): the person is cut out on the phone (Vision) and placed over the theme's background.
enum BackgroundSwap {
    static func render(_ photo: UIImage, onto backdrop: UIImage) -> UIImage? {
        guard let cg = photo.cgImage, let bg = backdrop.cgImage else { return nil }
        let source = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(photo.imageOrientation))
        guard let mask = Matting.person(source) else { return nil }
        let extent = source.extent
        var back = CIImage(cgImage: bg)
        back = back.transformed(by: CGAffineTransform(scaleX: extent.width / back.extent.width, y: extent.height / back.extent.height))
        let composed = source.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: back, kCIInputMaskImageKey: mask])
        guard let out = GPU.context.createCGImage(composed, from: extent) else { return nil }
        return UIImage(cgImage: out)
    }

    static func render(_ photo: UIImage, onto pack: ThemePack) -> UIImage? {
        guard let cg = photo.cgImage else { return nil }
        let source = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(photo.imageOrientation))
        guard let mask = Matting.person(source) else { return nil }
        let extent = source.extent
        let stops = pack.backgroundStops.map { UIColor($0) }
        let gradient = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: extent.height), "inputColor0": CIColor(color: stops.first ?? .white),
            "inputPoint1": CIVector(x: 0, y: 0), "inputColor1": CIColor(color: stops.last ?? .white),
        ])?.outputImage?.cropped(to: extent)
        guard let backdrop = gradient else { return nil }
        let composed = source.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: backdrop, kCIInputMaskImageKey: mask,
        ])
        guard let out = GPU.context.createCGImage(composed, from: extent) else { return nil }
        return UIImage(cgImage: out)
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
