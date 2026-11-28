import AVFoundation
import ImageIO
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Live Photo moments (boards "Animated sheet" and §7.3 "Live Photo"): the short movie the camera records around
/// each shot. It plays in the shot's window on the animated sheet, and the decorated shot is saved to Photos as a
/// real Live Photo, paired with that movie.
enum LivePhoto {
    /// The Live Photo pairing key AVFoundation writes into the movie (com.apple.quicktime.content.identifier).
    static func contentIdentifier(of movie: URL) async -> String? {
        let asset = AVURLAsset(url: movie)
        guard let items = try? await asset.load(.metadata) else { return nil }
        let found = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .quickTimeMetadataContentIdentifier)
        return try? await found.first?.load(.stringValue)
    }

    /// The still as a JPEG carrying the same pairing key (the Apple maker note's item 17), so Photos joins it to
    /// the movie as one Live Photo.
    static func pairedStill(_ image: UIImage, identifier: String) -> Data? {
        guard let cg = image.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: ["17": identifier],
            kCGImageDestinationLossyCompressionQuality: 0.92,
        ]
        CGImageDestinationAddImage(destination, cg, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Adds a still and its movie to Photos as one Live Photo. Call inside `performChanges`.
    static func addToLibrary(still: Data, movie: URL) {
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, data: still, options: nil)
        let options = PHAssetResourceCreationOptions()
        options.shouldMoveFile = false
        request.addResource(with: .pairedVideo, fileURL: movie, options: options)
    }

    /// The moment as pictures for the animated sheet's video: `seconds` from its middle at `fps`, upright.
    static func frames(_ movie: URL, seconds: Double, fps: Int, maxSide: CGFloat = 720) async -> [CGImage] {
        let asset = AVURLAsset(url: movie)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        let span = min(seconds, duration)
        let start = max(0, (duration - span) / 2)
        let count = max(1, Int((span * Double(fps)).rounded()))
        var pictures: [CGImage] = []
        for k in 0..<count {
            let time = CMTime(seconds: start + Double(k) / Double(fps), preferredTimescale: 600)
            if let picture = try? await generator.image(at: time).image { pictures.append(picture) }
        }
        return pictures
    }
}

/// A Live Photo moment playing silently on a loop, filling its frame.
struct LiveMomentView: UIViewRepresentable {
    let movie: URL

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.play(movie)
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.movie != movie { view.play(movie) }
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: ()) { view.stop() }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private(set) var movie: URL?

        func play(_ url: URL) {
            stop()
            movie = url
            let queue = AVQueuePlayer()
            queue.isMuted = true
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
            player = queue
            let layer = self.layer as? AVPlayerLayer
            layer?.videoGravity = .resizeAspectFill
            layer?.player = queue
            queue.play()
        }

        func stop() {
            player?.pause()
            looper = nil
            player = nil
            (layer as? AVPlayerLayer)?.player = nil
        }
    }
}
