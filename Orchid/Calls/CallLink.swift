import AppKit

/// A link to a video call, from wherever in an event it was put.
struct CallLink: Hashable {
    enum Kind: String { case meet = "Google Meet", zoom = "Zoom", teams = "Teams", webex = "Webex", facetime = "FaceTime", other = "video call" }
    let url: URL
    let kind: Kind

    /// Only the services' own addresses count, so a look-alike never gets a Join button.
    private static let pattern = try! NSRegularExpression(pattern: """
    https://(?:(meet\\.google\\.com/[a-z][a-z0-9-]+)|((?:[a-z0-9-]+\\.)*(?:zoom\\.us|zoomgov\\.com)/(?:j|w|s|my|wc)/)|(teams\\.microsoft\\.com/(?:l/meetup-join|meet)/|teams\\.live\\.com/meet/)|([a-z0-9-]+\\.webex\\.com/(?:meet|join|[a-z0-9.-]+/j\\.php))|(facetime\\.apple\\.com/join)|(whereby\\.com/|meet\\.jit\\.si/|(?:[a-z0-9-]+\\.)?gotomeeting\\.com/join/|meet\\.goto\\.com/))[^\\s<>"'\\])]*
    """, options: .caseInsensitive)

    static func find(_ texts: String...) -> CallLink? {
        let kinds: [Kind] = [.meet, .zoom, .teams, .webex, .facetime, .other]
        for t in texts where t.contains("://") {
            guard let m = pattern.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range, in: t) else { continue }
            var s = String(t[r]).replacingOccurrences(of: "&amp;", with: "&")
            while let last = s.last, ".,;:!?".contains(last) { s.removeLast() }
            guard let url = URL(string: s), let i = (0..<kinds.count).first(where: { m.range(at: $0 + 1).location != NSNotFound }) else { continue }
            return CallLink(url: url, kind: kinds[i])
        }
        return nil
    }

    /// Zoom calls open in the Zoom app when it's there. Meet opens as the account whose calendar it's on.
    func address(as email: String?) -> URL {
        if kind == .zoom, let app = zoomApp, NSWorkspace.shared.urlForApplication(toOpen: app) != nil { return app }
        if kind == .meet, let email, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.queryItems = (c.queryItems ?? []).filter { $0.name != "authuser" } + [URLQueryItem(name: "authuser", value: email)]
            return c.url ?? url
        }
        return url
    }
    var zoomApp: URL? {
        let p = url.pathComponents
        guard let host = url.host, p.count >= 3, p[1] == "j", !p[2].isEmpty, p[2].allSatisfy(\.isNumber) else { return nil }
        var c = URLComponents()
        c.scheme = "zoommtg"; c.host = host; c.path = "/join"
        c.queryItems = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: p[2])]
        if let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "pwd" })?.value { c.queryItems?.append(URLQueryItem(name: "pwd", value: code)) }
        return c.url
    }
}

extension EventDraft {
    var call: CallLink? { CallLink.find(meet, url, location, notes, linked) }
    /// The Google account it's on.
    var account: String? { GoogleSource.split(calendarID)?.email }
}
