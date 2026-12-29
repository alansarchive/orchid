import Foundation

enum GoogleAPI {
    /// For tests: a stand-in for Google on this Mac, so nothing real is read or changed.
    static var isFake: Bool { ProcessInfo.processInfo.arguments.contains("-fakeGoogle") }
    static let calendar = isFake ? "http://127.0.0.1:8765/calendar/v3" : "https://www.googleapis.com/calendar/v3"
    static let people = isFake ? "http://127.0.0.1:8765/people/v1" : "https://people.googleapis.com/v1"
    static let gmail = isFake ? "http://127.0.0.1:8765/gmail/v1" : "https://gmail.googleapis.com/gmail/v1"
    static let places = isFake ? "http://127.0.0.1:8765/places/v1" : "https://places.googleapis.com/v1"

    struct Refusal: LocalizedError {
        var status: Int
        var text: String
        var errorDescription: String? { status == 403 || status == 401 ? "Google said no: \(text)" : text }
    }

    static func path(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.intersection(.init(charactersIn: "\u{0}"..."\u{7f}")).union(.init(charactersIn: "-._~")))! }

    static func call(_ email: String, _ url: String, _ query: [String: String] = [:], method: String = "GET", body: [String: Any]? = nil) async throws -> [String: Any] {
        var u = URLComponents(string: url)!
        if !query.isEmpty {
            u.percentEncodedQuery = query.map { "\(path($0))=\(path($1))" }.joined(separator: "&")
        }
        var q = URLRequest(url: u.url!, timeoutInterval: 20)
        q.httpMethod = method
        if let body {
            q.httpBody = try JSONSerialization.data(withJSONObject: body)
            q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // Reads are tried again when Google is busy. Writes aren't, so nothing is made twice.
        for wait in method == "GET" ? [1.0, 3.0] : [] {
            do { return try await json(q, token: GoogleTokens.shared.token(email)) }
            catch let e as Refusal where e.status == 429 || e.status >= 500 || (e.status == 403 && e.text.localizedCaseInsensitiveContains("rate limit")) { try await Task.sleep(for: .seconds(wait)) }
        }
        return try await json(q, token: GoogleTokens.shared.token(email))
    }

    static func json(_ request: URLRequest, token: String) async throws -> [String: Any] {
        var q = request
        q.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: q)
        let o = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Refusal(status: status, text: (o["error"] as? [String: Any])?["message"] as? String ?? "Google didn't answer (\(status)).")
        }
        return o
    }

    /// Every page of a list.
    static func all(_ email: String, _ url: String, _ query: [String: String] = [:], items key: String) async throws -> [[String: Any]] {
        var out: [[String: Any]] = [], q = query
        while true {
            let r = try await call(email, url, q)
            out += r[key] as? [[String: Any]] ?? []
            guard let next = r["nextPageToken"] as? String else { return out }
            q["pageToken"] = next
        }
    }
}
