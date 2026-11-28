import Foundation
import PirikuraCore

enum PirikuraEndpoint {
    static let origin: URL = {
        #if DEBUG
        if let value = UserDefaults.standard.string(forKey: "PirikuraServiceOrigin"),
           let origin = URL(string: value),
           let host = origin.host,
           origin.path.isEmpty || origin.path == "/",
           origin.query == nil, origin.fragment == nil, origin.user == nil, origin.password == nil,
           origin.scheme == "https" || (origin.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)) {
            return origin
        }
        #endif
        return RoomClient.publicOrigin
    }()
}
