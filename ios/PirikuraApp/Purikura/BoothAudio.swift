import AVFoundation
import SwiftUI
import UIKit

/// Booth voice, music and haptics. Everything is local to the phone, follows Settings (Sounds & music, Haptics),
/// and uses the ambient audio category so the silent switch mutes it (owner ruling) and other audio keeps playing.
@MainActor
enum BoothAudio {
    static var soundOn: Bool { UserDefaults.standard.object(forKey: "pk.musicOn") as? Bool ?? true }
    static var hapticsOn: Bool { UserDefaults.standard.object(forKey: "pk.haptics") as? Bool ?? true }

    private static let voice = AVSpeechSynthesizer()

    static func prepareSession() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// The spoken 3-2-1 and "say cheese", in the app's language. In Shoot Together the call owns the audio session
    /// (voice chat), so `keepSession` speaks through it instead of switching to ambient.
    static func say(_ text: String, keepSession: Bool = false) {
        guard soundOn else { return }
        if !keepSession { prepareSession() }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first ?? "en")
        utterance.rate = 0.55
        utterance.pitchMultiplier = 1.35
        voice.stopSpeaking(at: .immediate)
        voice.speak(utterance)
    }

    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard hapticsOn else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

/// A light, looping booth tune made on the phone (no audio files): a pentatonic arpeggio with a soft bell tone.
@MainActor
final class BoothMusic {
    static let shared = BoothMusic()
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private(set) var playing = false

    func update() {
        if BoothAudio.soundOn { start() } else { stop() }
    }

    /// `keepSession` plays through the audio session already set up (Shoot Together's call) instead of ambient.
    func start(keepSession: Bool = false) {
        guard !playing else { return }
        if !keepSession { BoothAudio.prepareSession() }
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = rate > 0 ? rate : 44_100
        let source = Self.makeTune(sampleRate: sampleRate)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        node = source
        do { try engine.start(); playing = true } catch { stop() }
    }

    /// Built outside the main actor: the render block runs on the real-time audio thread.
    nonisolated private static func makeTune(sampleRate: Double) -> AVAudioSourceNode {
        // C major pentatonic, two bars that loop.
        let notes: [Double] = [523.25, 659.25, 783.99, 880.0, 783.99, 659.25, 587.33, 659.25,
                               523.25, 587.33, 659.25, 783.99, 1046.5, 880.0, 783.99, 659.25]
        let step = Int(sampleRate * 0.24)
        final class Clock: @unchecked Sendable { var frame = 0 }
        let clock = Clock()
        return AVAudioSourceNode { _, _, count, buffers -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            for i in 0..<Int(count) {
                let frame = clock.frame
                let index = (frame / step) % notes.count
                let local = Double(frame % step) / sampleRate
                let f = notes[index]
                let envelope = exp(-local * 7)
                let bell = sin(2 * .pi * f * local) + 0.3 * sin(2 * .pi * f * 2 * local)
                let bass = (frame / step) % 4 == 0 ? 0.25 * sin(2 * .pi * (f / 4) * local) * exp(-local * 3) : 0
                let value = Float((bell * envelope + bass) * 0.06)
                for buffer in list { buffer.mData?.assumingMemoryBound(to: Float.self)[i] = value }
                clock.frame = frame + 1
            }
            return noErr
        }
    }

    func stop() {
        engine.stop()
        if let node { engine.detach(node) }
        node = nil
        playing = false
    }
}

/// The dashed body outline in the shoot (boards §7.3): head and shoulders for close-ups, head and torso for
/// half-body poses.
struct PoseOutline: View {
    let close: Bool
    @Environment(\.themePack) private var theme

    var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            let head = close ? w * 0.42 : w * 0.26
            let headTop = h * (close ? 0.2 : 0.18)
            Path { p in
                p.addEllipse(in: CGRect(x: (w - head) / 2, y: headTop, width: head, height: head * 1.22))
                let neck = headTop + head * 1.22
                let shoulder = close ? w * 0.46 : w * 0.34
                p.move(to: CGPoint(x: w / 2 - head * 0.22, y: neck))
                p.addQuadCurve(to: CGPoint(x: w / 2 - shoulder, y: close ? h : neck + h * 0.12), control: CGPoint(x: w / 2 - shoulder * 0.9, y: neck + h * 0.02))
                if !close { p.addLine(to: CGPoint(x: w / 2 - shoulder * 0.85, y: h)) }
                p.move(to: CGPoint(x: w / 2 + head * 0.22, y: neck))
                p.addQuadCurve(to: CGPoint(x: w / 2 + shoulder, y: close ? h : neck + h * 0.12), control: CGPoint(x: w / 2 + shoulder * 0.9, y: neck + h * 0.02))
                if !close { p.addLine(to: CGPoint(x: w / 2 + shoulder * 0.85, y: h)) }
            }
            .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10, 8]))
            .shadow(color: theme.pop.opacity(0.8), radius: 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
