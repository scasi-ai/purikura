import AVFoundation
import Photos
import PirikuraCore
import SwiftUI
import UIKit

/// The animated sheet (boards 7.6 "Animated sheet"): each shot pops out and wiggles in turn over the finished sheet,
/// as a short looping video. It is drawn from the finished sheet image and its layout, so a past session in the album
/// animates too.
enum SheetAnimator {
    static let fps: Int32 = 24
    /// Seconds each shot has the spotlight.
    static let beat = 0.6
    /// Frames per second of the animated stickers' sheet pictures (see `SessionController.renderStickerFrames`).
    static let stickerFPS = 10

    enum Failure: Error { case encoding }

    /// The shot windows for a saved layout key: a `SheetTemplate` raw value, or "postcard.<PostcardSize>".
    static func slots(_ key: String?) -> [NormalizedRect] {
        if let key, let template = SheetTemplate(rawValue: key) { return template.layout.slots }
        if let key, key.hasPrefix("postcard."), let size = PostcardSize(rawValue: String(key.dropFirst(9))) { return [size.photo] }
        return SheetTemplate.spotlight.layout.slots
    }

    /// Which shot has its turn at `time`, and its scale and tilt (degrees). Reduce Motion keeps a small pop, no tilt.
    static func pose(at time: Double, count: Int, reduceMotion: Bool = false) -> (index: Int, scale: Double, degrees: Double) {
        guard count > 0 else { return (0, 1, 0) }
        let position = time / beat
        let t = position - position.rounded(.down)
        let index = Int(position.rounded(.down)) % count
        if reduceMotion { return (index, 1 + 0.03 * sin(.pi * t), 0) }
        return (index, 1 + 0.07 * sin(.pi * t), 3 * sin(2 * .pi * t))
    }

    /// Each shot window cut out of the finished sheet.
    static func crops(_ sheet: CGImage, slots: [NormalizedRect]) -> [CGImage] {
        let w = Double(sheet.width), h = Double(sheet.height)
        return slots.compactMap { r in
            sheet.cropping(to: CGRect(x: r.x * w, y: r.y * h, width: r.width * w, height: r.height * h).integral)
        }
    }

    /// One frame of the animation at `size`.
    /// `moments` are each window's Live Photo pictures (see `LivePhoto.frames`); a window that has them plays its
    /// moment during its turn instead of the still crop.
    static func frame(_ sheet: CGImage, crops: [CGImage], slots: [NormalizedRect], time: Double, size: CGSize,
                      moments: [Int: [CGImage]] = [:]) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIImage(cgImage: sheet).draw(in: CGRect(origin: .zero, size: size))
            guard !crops.isEmpty, crops.count == slots.count else { return }
            let p = Self.pose(at: time, count: crops.count)
            let r = slots[p.index]
            let rect = CGRect(x: r.x * size.width, y: r.y * size.height, width: r.width * size.width, height: r.height * size.height)
            let cg = context.cgContext
            cg.saveGState()
            cg.translateBy(x: rect.midX, y: rect.midY)
            cg.rotate(by: p.degrees * .pi / 180)
            cg.scaleBy(x: p.scale, y: p.scale)
            cg.setShadow(offset: CGSize(width: 0, height: size.width * 0.01), blur: size.width * 0.03,
                         color: UIColor.black.withAlphaComponent(0.35).cgColor)
            let box = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
            if let moment = moments[p.index], !moment.isEmpty {
                let turn = time / beat - (time / beat).rounded(.down)
                let picture = moment[min(moment.count - 1, Int(turn * Double(moment.count)))]
                // Aspect-fill the window with the moment.
                let fill = max(box.width / CGFloat(picture.width), box.height / CGFloat(picture.height))
                let drawn = CGSize(width: CGFloat(picture.width) * fill, height: CGFloat(picture.height) * fill)
                // The still first keeps the window's drop shadow (the clip below would cut it off).
                UIImage(cgImage: crops[p.index]).draw(in: box)
                cg.setShadow(offset: .zero, blur: 0, color: nil)
                cg.clip(to: box)
                UIImage(cgImage: picture).draw(in: CGRect(x: -drawn.width / 2, y: -drawn.height / 2, width: drawn.width, height: drawn.height))
            } else {
                UIImage(cgImage: crops[p.index]).draw(in: box)
            }
            cg.restoreGState()
        }.cgImage
    }

    /// Writes the animation as an H.264 video in the temporary folder: every shot gets its turn twice (at least 4 s).
    /// `stickers` are the sheet at `stickerFPS` through one loop of the sticker motions; when given, the video plays
    /// them under the pop-and-wiggle and lasts whole loops.
    static func makeVideo(sheet: CGImage, slots: [NormalizedRect], stickers: [CGImage] = [], moments: [URL?] = []) async throws -> URL {
        let width = 720
        let height = Int((Double(width) * Double(sheet.height) / Double(max(1, sheet.width)) / 2).rounded()) * 2
        let size = CGSize(width: width, height: height)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Pirikura-animated-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw Failure.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.encoding }
        writer.startSession(atSourceTime: .zero)
        let cut = crops(sheet, slots: slots)
        var pictures: [Int: [CGImage]] = [:]
        for (index, movie) in moments.enumerated() {
            guard let movie, index < slots.count else { continue }
            let made = await LivePhoto.frames(movie, seconds: beat, fps: Int(fps))
            if !made.isEmpty { pictures[index] = made }
        }
        var duration = max(4, 2 * Double(max(1, slots.count)) * beat)
        if !stickers.isEmpty { duration = (duration / StickerMotion.loop).rounded(.up) * StickerMotion.loop }
        let frames = Int(duration * Double(fps))
        do {
            for index in 0..<frames {
                var retries = 0
                while !input.isReadyForMoreMediaData && writer.status == .writing && retries < 1000 {
                    try await Task.sleep(for: .milliseconds(4))
                    retries += 1
                }
                guard let pool = adaptor.pixelBufferPool else { throw Failure.encoding }
                var made: CVPixelBuffer?
                let time = Double(index) / Double(fps)
                let moving = stickers.isEmpty ? nil : stickers[Int((time * Double(stickerFPS)).rounded(.down)) % stickers.count]
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made,
                      let picture = frame(moving ?? sheet, crops: moving.map { crops($0, slots: slots) } ?? cut, slots: slots,
                                          time: time, size: size, moments: pictures)
                else { throw Failure.encoding }
                CVPixelBufferLockBaseAddress(buffer, [])
                let destination = CGContext(
                    data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
                )
                destination?.draw(picture, in: CGRect(origin: .zero, size: size))
                CVPixelBufferUnlockBaseAddress(buffer, [])
                guard destination != nil, writer.status == .writing,
                      adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: fps))
                else { throw writer.error ?? Failure.encoding }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: fps))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? Failure.encoding }
            return url
        } catch {
            writer.cancelWriting()
            throw error
        }
    }

    /// Saves a video to Photos (add-only). Nil means saved; otherwise the reason it wasn't.
    static func saveVideo(_ url: URL) async -> LocalizedStringKey? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return "pk.saveDenied" }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return nil
        } catch {
            return "pk.saveFailed"
        }
    }
}

/// The animated sheet on screen: the same pop-and-wiggle as the video, drawn live over the finished sheet.
struct AnimatedSheetView: View {
    let sheet: UIImage
    let layout: String?
    /// Each window's Live Photo moment, in window order (nil where there's none); it plays during that window's turn.
    var moments: [URL?] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var crops: [UIImage] = []

    var body: some View {
        let slots = SheetAnimator.slots(layout)
        TimelineView(.animation) { context in
            let pose = SheetAnimator.pose(at: context.date.timeIntervalSinceReferenceDate, count: crops.count, reduceMotion: reduceMotion)
            Image(uiImage: sheet).resizable().scaledToFit()
                .overlay {
                    GeometryReader { box in
                        if crops.indices.contains(pose.index), slots.indices.contains(pose.index) {
                            let r = slots[pose.index]
                            Image(uiImage: crops[pose.index]).resizable()
                                .overlay {
                                    // Reduce Motion keeps the still shot.
                                    if !reduceMotion, moments.indices.contains(pose.index), let movie = moments[pose.index] {
                                        LiveMomentView(movie: movie).clipped()
                                    }
                                }
                                .frame(width: r.width * box.size.width, height: r.height * box.size.height)
                                .shadow(color: .black.opacity(0.35), radius: box.size.width * 0.02, y: box.size.width * 0.01)
                                .scaleEffect(pose.scale)
                                .rotationEffect(.degrees(pose.degrees))
                                .position(x: (r.x + r.width / 2) * box.size.width, y: (r.y + r.height / 2) * box.size.height)
                        }
                    }
                }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("pk.animated"))
        .onAppear {
            guard crops.isEmpty, let cg = sheet.cgImage else { return }
            crops = SheetAnimator.crops(cg, slots: slots).map { UIImage(cgImage: $0) }
        }
    }
}

/// ▶︎ Animated (boards 7.6): the moving sheet with Save video and Share.
struct AnimatedSheetSheet: View {
    let sheet: UIImage
    let layout: String?
    /// The live sheet's animated-sticker pictures, made when the video is (empty or nil: nothing moves).
    var stickerFrames: (@MainActor () -> [CGImage])? = nil
    /// Each window's Live Photo moment (see `SessionController.slotMoments`).
    var moments: [URL?] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var video: URL?
    @State private var working = false
    @State private var note: LocalizedStringKey?
    @State private var sharing = false
    @State private var askingPhotos = false

    var body: some View {
        NavigationStack { Group {
            // Board 7.6 "Animated sheet and spatial": the moving sheet at the top with a Live pill on its corner, the
            // note and the two buttons in one glass panel at the bottom.
            VStack(spacing: PKSpace.s) {
                AnimatedSheetView(sheet: sheet, layout: layout, moments: moments)
                    .shadow(radius: 8)
                    .overlay(alignment: .topLeading) {
                        Label("pk.camera.chip.live", glyph: "◎")
                            .pkChip()
                            .padding(PKSpace.xs)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                VStack(alignment: .leading, spacing: PKSpace.xs) {
                    Text("pk.animated.hint").pkFont(.bodyStrong).fixedSize(horizontal: false, vertical: true)
                    if let note { Label(note, systemImage: "info.circle").pkFont(.label).pkSecondaryInk() }
                    HStack(spacing: PKSpace.xs) {
                        Button { if PhotosAsk.needed { askingPhotos = true } else { Task { await save() } } } label: {
                            Label("pk.animated.save", glyph: "▶︎").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("animated.save")
                        Button { Task { if await makeVideo() != nil { sharing = true } } } label: {
                            Label("pk.share", glyph: "⇪").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pkSecondary)
                    }
                    .disabled(working)
                    .overlay { if working { ProgressView() } }
                }
                .pkPanel(padding: PKSpace.s, radius: PKRadius.l)
            }
            .padding(.horizontal, PKSpace.s)
            .padding(.vertical, PKSpace.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(Text("pk.animated")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } } }
            .photosAddOnlyAsk(isPresented: $askingPhotos) { Task { await save() } }
            .sheet(isPresented: $sharing) {
                if let video { ActivitySheet(items: [video]).presentationDetents([.medium, .large]) }
            }
        }.pkBackdrop() }
    }

    private func makeVideo() async -> URL? {
        if let video { return video }
        guard let cg = sheet.cgImage else { return nil }
        working = true
        defer { working = false }
        let slots = SheetAnimator.slots(layout)
        let stickers = stickerFrames?() ?? []
        let moments = moments
        let made = try? await Task.detached(priority: .userInitiated) {
            try await SheetAnimator.makeVideo(sheet: cg, slots: slots, stickers: stickers, moments: moments)
        }.value
        if made == nil { note = "pk.animated.failed" }
        video = made
        return made
    }

    private func save() async {
        guard let url = await makeVideo() else { return }
        if let problem = await SheetAnimator.saveVideo(url) {
            note = problem
        } else {
            note = "pk.animated.saved"
            BoothAudio.tap()
        }
    }
}
