import AVFoundation
import CoreVideo
import Foundation
import PirikuraCore
#if canImport(WebRTC)
import WebRTC
#endif

/// One phone-to-phone connection in the star around the host: a reliable data channel for booth messages, a video
/// track carrying the cut-out (colour and matte side by side) or the host's composite, and live voice.
@MainActor
protocol PeerLink: AnyObject {
    var peerId: String { get }
    var onWire: ((BoothWire) -> Void)? { get set }
    var onFrame: ((CVPixelBuffer) -> Void)? { get set }
    var onSignal: ((SignalData) -> Void)? { get set }
    var onState: ((PeerState) -> Void)? { get set }
    func start(asOfferer: Bool)
    func handle(_ signal: SignalData)
    func send(_ wire: BoothWire)
    func sendFrame(_ buffer: CVPixelBuffer, timeNs: Int64)
    /// Same-room friends don't hear each other through the phones (§5); the host can mute anyone.
    func setVoice(sending: Bool, hearing: Bool)
    /// This phone's microphone level (0…1) as WebRTC measures it, for the speaking glow.
    func microphoneLevel(_ done: @escaping @MainActor (Double) -> Void)
    func close()
}

enum PeerState: Equatable { case connecting, connected, slow, dropped }

enum PeerLinks {
    @MainActor
    static func make(peerId: String, turn: TurnServer?) -> PeerLink {
        #if canImport(WebRTC)
        return WebRTCLink(peerId: peerId, turn: turn)
        #else
        return UnavailableLink(peerId: peerId)
        #endif
    }
}

/// Without WebRTC (it isn't linked), live sessions can't connect; the UI explains instead of failing silently.
@MainActor
final class UnavailableLink: PeerLink {
    let peerId: String
    var onWire: ((BoothWire) -> Void)?
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onSignal: ((SignalData) -> Void)?
    var onState: ((PeerState) -> Void)?
    init(peerId: String) { self.peerId = peerId }
    func start(asOfferer: Bool) { onState?(.dropped) }
    func handle(_ signal: SignalData) {}
    func send(_ wire: BoothWire) {}
    func sendFrame(_ buffer: CVPixelBuffer, timeNs: Int64) {}
    func setVoice(sending: Bool, hearing: Bool) {}
    func microphoneLevel(_ done: @escaping @MainActor (Double) -> Void) { done(0) }
    func close() {}
}

#if canImport(WebRTC)
@MainActor
final class WebRTCLink: NSObject, PeerLink {
    nonisolated(unsafe) static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    let peerId: String
    var onWire: ((BoothWire) -> Void)?
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onSignal: ((SignalData) -> Void)?
    var onState: ((PeerState) -> Void)?

    private var connection: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private let videoSource: RTCVideoSource
    private let capturer: RTCVideoCapturer
    private var audioTrack: RTCAudioTrack?
    private var remoteAudio: RTCAudioTrack?
    private let renderer = FrameRenderer()
    private var pendingCandidates: [RTCIceCandidate] = []

    init(peerId: String, turn: TurnServer?) {
        self.peerId = peerId
        videoSource = Self.factory.videoSource()
        capturer = RTCVideoCapturer(delegate: videoSource)
        super.init()
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        if let turn {
            config.iceServers = [RTCIceServer(urlStrings: turn.uris, username: turn.username, credential: turn.credential)]
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        connection = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self)
        let video = Self.factory.videoTrack(with: videoSource, trackId: "cutout-\(UUID().uuidString.prefix(8))")
        connection?.add(video, streamIds: ["booth"])
        let audio = Self.factory.audioTrack(with: Self.factory.audioSource(with: constraints), trackId: "voice-\(UUID().uuidString.prefix(8))")
        audio.isEnabled = false // voice starts at "I'm in", once the microphone is allowed
        connection?.add(audio, streamIds: ["booth"])
        audioTrack = audio
        renderer.onFrame = { [weak self] buffer in
            Task { @MainActor in self?.onFrame?(buffer) }
        }
        // Cut-outs need sharp edges at a small size: favour resolution over frame rate when the link is tight.
        for sender in connection?.senders ?? [] where sender.track?.kind == "video" {
            let parameters = sender.parameters
            parameters.degradationPreference = NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
            sender.parameters = parameters
        }
    }

    func start(asOfferer: Bool) {
        onState?(.connecting)
        guard asOfferer, let connection else { return }
        let config = RTCDataChannelConfiguration()
        config.isOrdered = true
        channel = connection.dataChannel(forLabel: "booth", configuration: config)
        channel?.delegate = self
        connection.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [weak self] sdp, _ in
            guard let sdp else { return }
            Task { @MainActor in
                guard let self else { return }
                self.connection?.setLocalDescription(sdp) { _ in }
                self.onSignal?(.offer(sdp: sdp.sdp))
            }
        }
    }

    func handle(_ signal: SignalData) {
        guard let connection else { return }
        switch signal {
        case .offer(let sdp):
            connection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.flushCandidates()
                    self.connection?.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { answer, _ in
                        guard let answer else { return }
                        Task { @MainActor in
                            self.connection?.setLocalDescription(answer) { _ in }
                            self.onSignal?(.answer(sdp: answer.sdp))
                        }
                    }
                }
            }
        case .answer(let sdp):
            connection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { [weak self] _ in
                Task { @MainActor in self?.flushCandidates() }
            }
        case .candidate(let c, let mid, let index, _):
            let candidate = RTCIceCandidate(sdp: c, sdpMLineIndex: Int32(index ?? 0), sdpMid: mid)
            if connection.remoteDescription == nil { pendingCandidates.append(candidate) } else { connection.add(candidate) { _ in } }
        }
    }

    private func flushCandidates() {
        for candidate in pendingCandidates { connection?.add(candidate) { _ in } }
        pendingCandidates = []
    }

    func send(_ wire: BoothWire) {
        guard let channel, channel.readyState == .open, let data = try? wire.encoded() else { return }
        channel.sendData(RTCDataBuffer(data: data, isBinary: true))
    }

    func sendFrame(_ buffer: CVPixelBuffer, timeNs: Int64) {
        let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0, timeStampNs: timeNs)
        videoSource.capturer(capturer, didCapture: frame)
    }

    func setVoice(sending: Bool, hearing: Bool) {
        audioTrack?.isEnabled = sending
        remoteAudio?.isEnabled = hearing
    }

    func microphoneLevel(_ done: @escaping @MainActor (Double) -> Void) {
        guard let connection else { done(0); return }
        connection.statistics { report in
            var level = 0.0
            for stats in report.statistics.values where stats.type == "media-source" {
                if let value = stats.values["audioLevel"] as? NSNumber { level = max(level, value.doubleValue) }
            }
            Task { @MainActor in done(level) }
        }
    }

    func close() {
        channel?.close()
        connection?.close()
        connection = nil
    }
}

extension WebRTCLink: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let state: PeerState = switch newState {
        case .connected, .completed: .connected
        case .disconnected: .slow
        case .failed, .closed: .dropped
        default: .connecting
        }
        Task { @MainActor in self.onState?(state) }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let data = SignalData.candidate(candidate: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: Int(candidate.sdpMLineIndex), usernameFragment: nil)
        Task { @MainActor in self.onSignal?(data) }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        Task { @MainActor in
            self.channel = dataChannel
            dataChannel.delegate = self
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        Task { @MainActor in
            if let video = rtpReceiver.track as? RTCVideoTrack { video.add(self.renderer) }
            if let audio = rtpReceiver.track as? RTCAudioTrack { self.remoteAudio = audio }
        }
    }
}

extension WebRTCLink: RTCDataChannelDelegate {
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        let open = dataChannel.readyState == .open
        Task { @MainActor in if open { self.onState?(.connected) } }
    }

    nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let wire = BoothWire.decode(buffer.data) else { return }
        Task { @MainActor in self.onWire?(wire) }
    }
}

/// Receives decoded video frames on WebRTC's thread and hands over the pixel buffers.
private final class FrameRenderer: NSObject, RTCVideoRenderer, @unchecked Sendable {
    var onFrame: ((CVPixelBuffer) -> Void)?
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let buffer = (frame?.buffer as? RTCCVPixelBuffer)?.pixelBuffer else { return }
        onFrame?(buffer)
    }
}
#endif
