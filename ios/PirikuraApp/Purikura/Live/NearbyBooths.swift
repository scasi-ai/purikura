import Foundation
import Network
import PirikuraCore

/// Nearby booths (boards "Join a booth": pick a nearby booth). The host advertises its booth on the local network with
/// Bonjour while the lobby is open; nearby phones list it and join with its code. Only the booth's name and join code
/// are advertised, and only on the local network, while the lobby is open.
@Observable @MainActor
final class NearbyBooths {
    struct Booth: Identifiable, Equatable { let id: String; let name: String; let code: String }

    private(set) var found: [Booth] = []
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    static let service = "_pirikura._tcp"

    func advertise(name: String, code: String) {
        stopAdvertising()
        guard let listener = try? NWListener(using: .tcp) else { return }
        var txt = NWTXTRecord()
        txt["c"] = code
        listener.service = NWListener.Service(name: name, type: Self.service, txtRecord: txt)
        listener.newConnectionHandler = { $0.cancel() } // nothing connects here; WebRTC carries the booth
        listener.start(queue: .main)
        self.listener = listener
    }

    func stopAdvertising() {
        listener?.cancel()
        listener = nil
    }

    func browse() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let booths = results.compactMap { result -> Booth? in
                guard case .service(let name, _, _, _) = result.endpoint, case .bonjour(let txt) = result.metadata,
                      let code = txt["c"].flatMap(JoinCode.normalise) else { return nil }
                return Booth(id: name + code, name: name, code: code)
            }
            Task { @MainActor in self?.found = booths }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        found = []
    }
}
