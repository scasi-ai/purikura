import AVFoundation
import CoreVideo
import QuartzCore
import UIKit

enum MediaComposer {
    struct Segment {
        let image: UIImage
        let video: URL?
        let sound: URL?
        let carrySourceAudio: Bool
        let caption: String?
        var durationLimit: Double? = nil
        var startAt: Double = 0
        var requiresMotion = false
    }

    struct OverlaySound {
        let url: URL
        let at: Double
        var from: Double = 0
        var length: Double? = nil
        var required: Bool = false
    }

    struct SceneAccent {
        let colors: [UIColor]
        let pulse: Double
        let animate: Bool
    }

    enum Failure: Error { case noFrames, encoding, invalidVideo, invalidSoundPosition }

    static func player(for url: URL, duration: Double?, muted: Bool = false) -> AVPlayer {
        let item = AVPlayerItem(url: url)
        if let duration { item.forwardPlaybackEndTime = CMTime(seconds: duration, preferredTimescale: 600) }
        let player = AVPlayer(playerItem: item)
        player.isMuted = muted
        return player
    }

    static func makeFilm(
        _ scenes: [Segment], overlay: [OverlaySound] = [], size: CGSize = CGSize(width: 1080, height: 1920),
        stillDuration: Double = 3.75, accent: SceneAccent? = nil, decoration: UIImage? = nil,
        animateDecoration: Bool = false, sceneLabel: String? = nil
    ) async throws -> URL {
        guard !scenes.isEmpty else { throw Failure.noFrames }
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = folder.appendingPathComponent("Pirikura.mp4")
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Failure.encoding
        }
        let recipe = AVMutableVideoComposition()
        recipe.renderSize = size
        recipe.frameDuration = CMTime(value: 1, timescale: 30)
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        var offset = CMTime.zero
        var scratch: [URL] = []
        var finished = false
        defer {
            if finished {
                for url in scratch { try? FileManager.default.removeItem(at: url) }
            } else { try? FileManager.default.removeItem(at: folder) }
        }

        for (index, scene) in scenes.enumerated() {
            try Task.checkCancellation()
            let asset: AVURLAsset
            let isMotion: Bool
            if let url = scene.video, let available = await usable(url) {
                asset = available
                isMotion = true
            } else {
                if scene.requiresMotion { throw Failure.invalidVideo }
                let url = folder.appendingPathComponent("still-\(index).mp4")
                try await makeStill(scene.image, caption: scene.caption, size: size, duration: stillDuration, at: url)
                scratch.append(url)
                asset = AVURLAsset(url: url)
                isMotion = false
            }
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.invalidVideo }
            let individualLimit = isMotion ? (scene.durationLimit ?? 4) : stillDuration
            let range = try await sourceRange(track, from: isMotion ? scene.startAt : 0, limit: individualLimit)
            let duration = range.duration
            try video.insertTimeRange(range, of: track, at: offset)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: offset, duration: duration)
            let layer = try await videoLayer(track, on: video, in: CGRect(origin: .zero, size: size), at: offset, fill: true)
            instruction.layerInstructions = [layer]
            instructions.append(instruction)
            if let sound = scene.sound {
                let soundLimit = scene.durationLimit.map { CMTimeMinimum(duration, CMTime(seconds: $0, preferredTimescale: 600)) }
                try await insertAudio(AVURLAsset(url: sound), into: composition, at: offset, limit: soundLimit ?? duration)
            } else if isMotion && scene.carrySourceAudio {
                try await insertAudio(asset, into: composition, at: offset, limit: duration, from: scene.startAt)
            }
            offset = offset + duration
        }
        for item in overlay {
            guard (0..<offset.seconds).contains(item.at) else {
                if item.required { throw Failure.invalidSoundPosition }
                continue
            }
            let start = CMTime(seconds: item.at, preferredTimescale: 600)
            let capacity = offset - start
            let limit = item.length.map { CMTimeMinimum(capacity, CMTime(seconds: $0, preferredTimescale: 600)) } ?? capacity
            try await insertAudio(AVURLAsset(url: item.url), into: composition, at: start, limit: limit, from: item.from)
        }

        recipe.instructions = instructions
        if accent != nil || decoration != nil || sceneLabel != nil {
            recipe.animationTool = visualTool(size: size, accent: accent, decoration: decoration,
                                              animateDecoration: animateDecoration, sceneLabel: sceneLabel)
        }
        try await exportFilm(composition, recipe: recipe, to: result)
        finished = true
        return result
    }

    static func trimRecording(_ source: URL, duration: Double) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Failure.encoding }
        export.timeRange = try await sourceRange(track, from: 0, limit: duration)
        export.metadata = []
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = folder.appendingPathComponent("Pirikura-Recording.m4a")
        do {
            try await finishExport(export, to: result, as: .m4a)
            return result
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    static func compareCapsule(_ pairs: [(Segment, Segment)]) async throws -> URL {
        var generated: [URL] = []
        defer {
            for url in generated { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        }
        let portrait = CGSize(width: 540, height: 810)
        var comparisons: [Segment] = []
        for (original, repeatTake) in pairs {
            try Task.checkCancellation()
            let before = try await makeFilm([original], size: portrait)
            generated.append(before)
            let after = try await makeFilm([repeatTake], size: portrait)
            generated.append(after)
            let left = Segment(image: original.image, video: before, sound: nil,
                               carrySourceAudio: original.carrySourceAudio, caption: nil)
            let right = Segment(image: repeatTake.image, video: after, sound: nil,
                                carrySourceAudio: !original.carrySourceAudio && repeatTake.carrySourceAudio, caption: nil)
            let comparison = try await makeSideBySide(left, right, limit: 45, holdEnds: true)
            generated.append(comparison)
            comparisons.append(.init(image: original.image, video: comparison, sound: nil, carrySourceAudio: true,
                                     caption: nil, durationLimit: 45, requiresMotion: true))
        }
        return try await makeFilm(comparisons, size: CGSize(width: 1080, height: 1080))
    }

    static func makeSideBySide(_ first: Segment, _ second: Segment, limit: Double = 8, holdEnds: Bool = false) async throws -> URL {
        let size = CGSize(width: 1080, height: 1080)
        let composition = AVMutableComposition()
        var sources: [(scene: Segment, asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)] = []
        for scene in [first, second] {
            guard let url = scene.video, let asset = await usable(url),
                  let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.invalidVideo }
            sources.append((scene, asset, track, try await sourceRange(track, from: 0, limit: limit)))
        }
        let firstDuration = sources[0].range.duration
        let secondDuration = sources[1].range.duration
        let duration = holdEnds ? CMTimeMaximum(firstDuration, secondDuration) : CMTimeMinimum(firstDuration, secondDuration)
        let pane = size.width / 2
        var layers: [AVVideoCompositionLayerInstruction] = []
        for (index, source) in sources.enumerated() {
            let (scene, asset, track, range) = source
            guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw Failure.encoding
            }
            let available = CMTimeMinimum(duration, range.duration)
            try video.insertTimeRange(CMTimeRange(start: range.start, duration: available), of: track, at: .zero)
            if available < duration {
                let lastFrame = CMTimeMinimum(available, CMTime(value: 1, timescale: 30))
                video.scaleTimeRange(CMTimeRange(start: available - lastFrame, duration: lastFrame),
                                     toDuration: duration - available + lastFrame)
            }
            let frame = CGRect(x: CGFloat(index) * pane, y: 0, width: pane, height: size.height)
            layers.append(try await videoLayer(track, on: video, in: frame, at: .zero, fill: false))
            if scene.carrySourceAudio {
                try await insertAudio(asset, into: composition, at: .zero, limit: available)
            }
        }
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = layers
        let recipe = AVMutableVideoComposition()
        recipe.renderSize = size
        recipe.frameDuration = CMTime(value: 1, timescale: 30)
        recipe.instructions = [instruction]
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = folder.appendingPathComponent("Pirikura-Side-by-Side.mp4")
        do {
            try await exportFilm(composition, recipe: recipe, to: result)
            return result
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private static func sourceRange(_ track: AVAssetTrack, from start: Double, limit: Double) async throws -> CMTimeRange {
        let source = try await track.load(.timeRange)
        let trim = CMTime(seconds: start, preferredTimescale: 600)
        let duration = CMTimeMinimum(source.duration - trim, CMTime(seconds: limit, preferredTimescale: 600))
        guard duration.seconds >= 1.0 / 30 else { throw Failure.invalidVideo }
        return CMTimeRange(start: source.start + trim, duration: duration)
    }

    private static func videoLayer(
        _ track: AVAssetTrack, on video: AVCompositionTrack, in frame: CGRect, at offset: CMTime, fill: Bool
    ) async throws -> AVVideoCompositionLayerInstruction {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        let sourceSize = try await track.load(.naturalSize)
        let orientation = try await track.load(.preferredTransform)
        let rect = CGRect(origin: .zero, size: sourceSize).applying(orientation).standardized
        let x = frame.width / rect.width
        let y = frame.height / rect.height
        let scale = fill ? max(x, y) : min(x, y)
        let transformed = orientation
            .concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: frame.midX - rect.width * scale / 2,
                                            y: frame.midY - rect.height * scale / 2))
        layer.setTransform(transformed, at: offset)
        return layer
    }

    private static func exportFilm(_ composition: AVComposition, recipe: AVVideoComposition, to result: URL) async throws {
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw Failure.encoding
        }
        export.videoComposition = recipe
        export.shouldOptimizeForNetworkUse = true
        export.metadata = []
        try await finishExport(export, to: result, as: .mp4)
    }

    private static func finishExport(_ export: AVAssetExportSession, to result: URL, as type: AVFileType) async throws {
        if #available(iOS 18, *) {
            try await export.export(to: result, as: type)
        } else {
            export.outputURL = result
            export.outputFileType = type
            await export.export()
            guard export.status == .completed else { throw export.error ?? Failure.encoding }
        }
    }

    private static func usable(_ url: URL) async -> AVURLAsset? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize), size.width > 0, size.height > 0 else { return nil }
        return asset
    }

    private static func insertAudio(
        _ asset: AVAsset, into composition: AVMutableComposition, at offset: CMTime, limit: CMTime, from: Double = 0
    ) async throws {
        guard let source = try? await asset.loadTracks(withMediaType: .audio).first,
              let trackRange = try? await source.load(.timeRange),
              let destination = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
        let start = CMTime(seconds: max(0, from), preferredTimescale: 600)
        let length = CMTimeMinimum(trackRange.duration - start, limit)
        if length.seconds > 0 {
            try destination.insertTimeRange(CMTimeRange(start: trackRange.start + start, duration: length), of: source, at: offset)
        }
    }

    static func remix(_ urls: [URL], duration: Double) -> [OverlaySound] {
        let onsets = urls.compactMap { url -> (URL, Double)? in
            guard let start = onset(url) else { return nil }
            return (url, start)
        }
        guard !onsets.isEmpty else { return [] }
        return stride(from: 0.0, to: min(12, duration), by: 0.55).enumerated().map { index, position in
            let (url, start) = onsets[index % onsets.count]
            return OverlaySound(url: url, at: position, from: start, length: 0.52)
        }
    }

    private static func onset(_ url: URL) -> Double? {
        guard let sound = try? AVAudioFile(forReading: url), sound.length > 0 else { return nil }
        let format = sound.processingFormat
        let capacity = AVAudioFrameCount(min(sound.length, AVAudioFramePosition(format.sampleRate * 5)))
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              (try? sound.read(into: input, frameCount: capacity)) != nil,
              let buffer = input.floatChannelData?.pointee else { return nil }
        let step = max(1, Int(format.sampleRate * 0.02))
        let count = Int(input.frameLength)
        var levels: [Float] = []
        for start in stride(from: 0, to: count, by: step) {
            let end = min(count, start + step)
            let energy = (start..<end).reduce(Float(0)) { value, frame in value + buffer[frame] * buffer[frame] }
            levels.append(energy / Float(end - start))
        }
        guard let peak = levels.max(), peak > 0.00005 else { return nil }
        let noise = levels.sorted()[levels.count / 4]
        let threshold = max(peak * 0.12, noise * 2.5, 0.00002)
        guard let start = levels.firstIndex(where: { $0 > threshold }) else { return nil }
        return max(0, Double(start) * Double(step) / format.sampleRate - 0.035)
    }

    private static func visualTool(
        size: CGSize, accent: SceneAccent?, decoration: UIImage?, animateDecoration: Bool, sceneLabel: String?
    ) -> AVVideoCompositionCoreAnimationTool {
        let frame = CGRect(origin: .zero, size: size)
        let stage = CALayer()
        stage.frame = frame
        let video = CALayer()
        video.frame = frame
        stage.addSublayer(video)
        if let decoration, let image = decoration.cgImage {
            let overlay = CALayer()
            overlay.frame = frame
            overlay.contents = image
            stage.addSublayer(overlay)
            if animateDecoration {
                let drift = CABasicAnimation(keyPath: "transform.translation.y")
                drift.fromValue = -size.height * 0.007
                drift.toValue = size.height * 0.007
                drift.beginTime = AVCoreAnimationBeginTimeAtZero
                drift.duration = 1.3
                drift.autoreverses = true
                drift.repeatCount = 60
                drift.isRemovedOnCompletion = false
                overlay.add(drift, forKey: "PirikuraArtwork")
            }
        }
        for (index, color) in (accent?.colors ?? []).prefix(12).enumerated() {
            let edge = size.width * (0.04 + Double(index % 3) * 0.009)
            let mark = CAShapeLayer()
            let x = size.width * (index.isMultiple(of: 2) ? 0.08 : 0.92)
            let y = size.height * (0.15 + Double(index % 6) * 0.14)
            mark.frame = CGRect(x: x - edge / 2, y: y - edge / 2, width: edge, height: edge)
            let stroke = UIBezierPath()
            stroke.move(to: CGPoint(x: edge * 0.1, y: edge * 0.47))
            stroke.addQuadCurve(to: CGPoint(x: edge * 0.54, y: edge * 0.93), controlPoint: CGPoint(x: edge * 0.44, y: edge * 0.50))
            stroke.addQuadCurve(to: CGPoint(x: edge * 0.93, y: edge * 0.48), controlPoint: CGPoint(x: edge * 0.62, y: edge * 0.53))
            stroke.addQuadCurve(to: CGPoint(x: edge * 0.49, y: edge * 0.09), controlPoint: CGPoint(x: edge * 0.61, y: edge * 0.45))
            stroke.close()
            mark.path = stroke.cgPath
            mark.fillColor = color.withAlphaComponent(0.91).cgColor
            stage.addSublayer(mark)
            if let accent, accent.animate {
                let bounce = CABasicAnimation(keyPath: "transform.scale")
                bounce.fromValue = 0.74
                bounce.toValue = 1.2
                bounce.beginTime = AVCoreAnimationBeginTimeAtZero + Double(index % 3) * 0.1
                bounce.duration = accent.pulse / 2
                bounce.autoreverses = true
                bounce.repeatCount = 60
                bounce.isRemovedOnCompletion = false
                mark.add(bounce, forKey: "PirikuraPulse")
            }
        }
        if let sceneLabel {
            let badge = CALayer()
            let badgeSize = CGSize(width: size.width * 0.46, height: size.height * 0.035)
            let font = UIFont.systemFont(ofSize: size.width * 0.028, weight: .semibold)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: badgeSize, format: format).image { _ in
                UIColor.black.withAlphaComponent(0.78).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: badgeSize), cornerRadius: size.width * 0.012).fill()
                let label = sceneLabel as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
                let measured = label.size(withAttributes: attributes)
                label.draw(at: CGPoint(x: (badgeSize.width - measured.width) / 2, y: (badgeSize.height - measured.height) / 2),
                           withAttributes: attributes)
            }
            badge.frame = CGRect(origin: CGPoint(x: size.width * 0.035, y: size.height * 0.035), size: badgeSize)
            badge.contents = image.cgImage
            stage.addSublayer(badge)
        }
        return AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: stage)
    }

    private static func makeStill(
        _ image: UIImage, caption: String?, size: CGSize, duration: Double, at url: URL
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw Failure.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.encoding }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { writer.cancelWriting(); throw Failure.encoding }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
            writer.cancelWriting()
            throw Failure.encoding
        }
        let pixels = makePoster(image, caption: caption, size: size)
        CVPixelBufferLockBaseAddress(buffer, [])
        let destination = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        if let pixels { destination?.draw(pixels, in: CGRect(origin: .zero, size: size)) }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard destination != nil, pixels != nil else { writer.cancelWriting(); throw Failure.encoding }
        do {
            let frames = Int(duration * 30)
            for index in 0..<frames {
                var retries = 0
                while !input.isReadyForMoreMediaData && writer.status == .writing && retries < 1000 {
                    try await Task.sleep(for: .milliseconds(4))
                    retries += 1
                }
                guard writer.status == .writing, adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 30)) else {
                    throw writer.error ?? Failure.encoding
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 30))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? Failure.encoding }
        } catch {
            writer.cancelWriting()
            throw error
        }
    }

    private static func makePoster(_ image: UIImage, caption: String?, size: CGSize) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { draw in
            let bounds = CGRect(origin: .zero, size: size)
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let width = image.size.width * scale
            let height = image.size.height * scale
            draw.cgContext.clip(to: bounds)
            image.draw(in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height))
            if let caption, !caption.isEmpty {
                let box = CGRect(x: size.width * 0.08, y: size.height * 0.8, width: size.width * 0.84, height: size.height * 0.13)
                draw.cgContext.setFillColor(UIColor.black.withAlphaComponent(0.78).cgColor)
                draw.cgContext.fill(box)
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                let rendered = NSAttributedString(string: caption, attributes: [
                    .font: UIFont.systemFont(ofSize: size.width * 0.046), .foregroundColor: UIColor.white, .paragraphStyle: style,
                ])
                rendered.draw(in: box.insetBy(dx: 12, dy: 10))
            }
        }.cgImage
    }
}
