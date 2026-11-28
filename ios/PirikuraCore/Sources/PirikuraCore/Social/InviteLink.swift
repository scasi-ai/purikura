import Foundation

/// The three invite links the service hands out, and what the app does with each (docs/identity-circles.md §4.5):
/// a live booth `/s#ABC234`, a circle `/c#ABCD-EFGH` and a Take turns session `/t#ABCD-EFGH`. They arrive as https
/// links on the service's origin, or as the app's own `pirikura://` scheme: `pirikura://s#ABC234`,
/// `pirikura://c/ABCD-EFGH` or `pirikura:///t#ABCD-EFGH`.
public enum InviteLink: Equatable, Sendable {
    case booth(String)
    case circle(String)
    case turns(String)

    public static let scheme = "pirikura"

    /// Nil for anything that isn't one of the three links. https links must be on `origin`'s host when one is given.
    public static func parse(_ url: URL, origin: URL? = nil) -> InviteLink? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        let kind: String
        var parts = url.path.split(separator: "/").map(String.init)
        switch scheme {
        case "https", "http":
            if let host = origin?.host?.lowercased(), url.host?.lowercased() != host { return nil }
            guard !parts.isEmpty else { return nil }
            kind = parts.removeFirst()
        case Self.scheme:
            if let host = url.host, !host.isEmpty {
                kind = host
            } else {
                guard !parts.isEmpty else { return nil }
                kind = parts.removeFirst()
            }
        default:
            return nil
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
        guard let raw = url.fragment.flatMap({ $0.isEmpty ? nil : $0 }) ?? parts.first ?? query else { return nil }
        switch kind.lowercased() {
        case "s": return JoinCode.normalise(raw).map(InviteLink.booth)
        case "c": return longCode(raw).map(InviteLink.circle)
        case "t": return longCode(raw).map(InviteLink.turns)
        default: return nil
        }
    }

    /// Circle and Take turns codes ("ABCD-EFGH"): the server ignores case, spaces and dashes.
    static func longCode(_ raw: String) -> String? {
        let cleaned = (raw.removingPercentEncoding ?? raw).uppercased().filter { !" -".contains($0) }
        guard (8...32).contains(cleaned.count), cleaned.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return cleaned
    }
}
