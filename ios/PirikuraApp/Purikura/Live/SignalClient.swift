import Foundation
import PirikuraCore

/// The WebSocket to the session signalling service. It only pairs phones and passes connection setup; media and booth
/// state go phone to phone. Reconnects with `resume` after a drop.
@MainActor
final class SignalClient {
    private var task: URLSessionWebSocketTask?
    private let url: URL
    private(set) var token: String?
    var onMessage: ((SignalIn) -> Void)?
    var onClosed: (() -> Void)?

    init(origin: URL = PirikuraEndpoint.origin) {
        var components = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "http" ? "ws" : "wss"
        components.path = "/signal/v1"
        url = components.url!
    }

    func connect(first: SignalOut) {
        var request = URLRequest(url: url)
        request.setValue("pirikura-signal.v1", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let task = URLSession.shared.webSocketTask(with: request)
        self.task = task
        task.resume()
        send(first)
        receive(task)
    }

    func send(_ message: SignalOut) {
        guard let task, let data = try? message.json(), let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    func remember(token: String) { self.token = token }

    /// After a drop, come back into the same session within 30 seconds.
    func resume() {
        guard let token else { return }
        connect(first: .resume(token: token))
    }

    func close() {
        send(.leave)
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                switch result {
                case .success(let message):
                    let data: Data? = switch message {
                    case .string(let text): text.data(using: .utf8)
                    case .data(let data): data
                    @unknown default: nil
                    }
                    if let data, let parsed = SignalIn.parse(data) { self.onMessage?(parsed) }
                    self.receive(task)
                case .failure:
                    self.task = nil
                    self.onClosed?()
                }
            }
        }
    }
}
