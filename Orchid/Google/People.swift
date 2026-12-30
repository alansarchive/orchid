import Foundation
import Observation

struct Person: Codable, Hashable, Identifiable {
    var email: String
    var name: String
    var mails = 0
    var saved = false
    var id: String { email }
}

/// Everyone Orchid can suggest as a guest: contacts, and whoever has written to these accounts. Kept only on this Mac.
@MainActor @Observable
final class People {
    private struct Book: Codable { var people: [String: Person] = [:]; var newest: [String: String] = [:]; var read = Date.distantPast }
    @ObservationIgnored private var books: [String: Book] = [:]
    @ObservationIgnored private var everyone: [Person] = []
    @ObservationIgnored private var working: Task<Void, Never>?
    private(set) var reading = false
    private var file: URL { Store.folder.appendingPathComponent("people.json") }

    init() {
        if !DemoCalendarSource.isOn, let d = try? Data(contentsOf: file), let b = try? JSONDecoder().decode([String: Book].self, from: d) { books = b }
        gather()
    }

    func update(_ emails: [String]) {
        books = books.filter { emails.contains($0.key) }
        gather(); save()
        working?.cancel()
        working = Task {
            reading = true
            defer { reading = false }
            for email in emails where (books[email]?.read ?? .distantPast) < Date().addingTimeInterval(-3600) {
                var book = books[email] ?? Book()
                await contacts(email, &book)
                books[email] = book; gather()
                await senders(email, &book)
                if Task.isCancelled { return }
                book.read = Date()
                books[email] = book; gather(); save()
            }
        }
    }

    private func gather() {
        var all: [String: Person] = [:]
        for b in books.values { for p in b.people.values {
            guard var q = all[p.email] else { all[p.email] = p; continue }
            q.mails += p.mails; q.saved = q.saved || p.saved
            if q.name == q.email { q.name = p.name }
            all[p.email] = q
        } }
        everyone = all.values.sorted { ($0.saved ? 5 : 0) + $0.mails > ($1.saved ? 5 : 0) + $1.mails }
    }

    private func save() {
        guard !DemoCalendarSource.isOn, let d = try? JSONEncoder().encode(books) else { return }
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// The ones you write with most, by name.
    func names(_ most: Int) -> [String] { everyone.lazy.filter { $0.name != $0.email }.prefix(most).map(\.name) }

    func suggest(_ text: String, without: Set<String>, limit: Int = 6) -> [Person] {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        func begins(_ s: String) -> Bool { s.range(of: t, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
        func strength(_ p: Person) -> Int {
            if begins(p.email) || begins(p.name) || p.name.split(separator: " ").contains(where: { begins(String($0)) }) { return 2 }
            return p.email.localizedCaseInsensitiveContains(t) || p.name.localizedCaseInsensitiveContains(t) ? 1 : 0
        }
        var first: [Person] = [], second: [Person] = []
        for p in everyone where !without.contains(p.email) {
            switch strength(p) { case 2: first.append(p); case 1: second.append(p); default: break }
            if first.count == limit { break }
        }
        return Array((first + second).prefix(limit))
    }

    // MARK: Reading

    private func contacts(_ email: String, _ book: inout Book) async {
        for (path, key, mask) in [("/people/me/connections", "connections", "personFields"), ("/otherContacts", "otherContacts", "readMask")] {
            guard let list = try? await GoogleAPI.all(email, GoogleAPI.people + path, [mask: "names,emailAddresses", "pageSize": "1000"], items: key) else { continue }
            for c in list {
                let name = (c["names"] as? [[String: Any]])?.first?["displayName"] as? String
                for a in c["emailAddresses"] as? [[String: Any]] ?? [] {
                    guard let mail = (a["value"] as? String)?.lowercased(), mail.contains("@") else { continue }
                    var p = book.people[mail] ?? Person(email: mail, name: name ?? mail)
                    if let name { p.name = name }
                    p.saved = true
                    book.people[mail] = p
                }
            }
        }
    }

    /// Who the latest inbox mails are from. Only the From line is asked for.
    private func senders(_ email: String, _ book: inout Book) async {
        let list = GoogleAPI.gmail + "/users/me/messages", stop = book.newest[email]
        var ids: [String] = [], page: String?
        repeat {
            var q = ["labelIds": "INBOX", "maxResults": "500"]
            if let page { q["pageToken"] = page }
            guard let r = try? await GoogleAPI.call(email, list, q) else { return }
            let new = (r["messages"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            if let stop, let at = new.firstIndex(of: stop) { ids += new[..<at]; break }
            ids += new
            page = r["nextPageToken"] as? String
        } while page != nil && ids.count < 3000 && !Task.isCancelled
        guard let newest = ids.first else { return }

        var missed = false
        for start in stride(from: 0, to: ids.count, by: 10) {
            if Task.isCancelled { return }
            let from = await withTaskGroup(of: String?.self) { group in
                for id in ids[start..<min(start + 10, ids.count)] {
                    group.addTask {
                        let m = try? await GoogleAPI.call(email, list + "/" + id, ["format": "metadata", "metadataHeaders": "From", "fields": "payload/headers"])
                        return ((m?["payload"] as? [String: Any])?["headers"] as? [[String: Any]])?.first { ($0["name"] as? String)?.lowercased() == "from" }?["value"] as? String
                    }
                }
                var out: [String?] = []
                for await f in group { out.append(f) }
                return out
            }
            missed = missed || from.contains { $0 == nil }
            for case let line? in from {
                guard let (name, mail) = Self.address(line) else { continue }
                var p = book.people[mail] ?? Person(email: mail, name: name ?? mail)
                if let name, p.name == p.email { p.name = name }
                // Addresses nobody reads stay findable, at the bottom.
                if mail.range(of: "no-?reply|donotreply|notification|mailer", options: .regularExpression) == nil { p.mails += 1 }
                book.people[mail] = p
            }
        }
        if !missed || stop == nil { book.newest[email] = newest }
    }

    nonisolated static func address(_ line: String) -> (name: String?, email: String)? {
        var name = "", mail = line
        if let a = line.lastIndex(of: "<"), let b = line.lastIndex(of: ">"), a < b { mail = String(line[line.index(after: a)..<b]); name = String(line[..<a]) }
        mail = mail.trimmingCharacters(in: .whitespaces).lowercased()
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        guard mail.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil else { return nil }
        return (name.isEmpty ? nil : name, mail)
    }
}

/// Places from Google Maps, once a Maps key is set.
enum Places {
    struct Place: Hashable, Identifiable { var id: String; var name: String; var detail: String; var full: String }
    static var file: URL { Store.folder.appendingPathComponent("google-maps-key.txt") }
    private(set) static var key: String? = GoogleAPI.isFake ? "fake" : (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    static func use(_ new: String) {
        let k = new.trimmingCharacters(in: .whitespacesAndNewlines)
        key = k.isEmpty ? nil : k; refused = nil
        if k.isEmpty { try? FileManager.default.removeItem(at: file); return }
        try? Data(k.utf8).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Google gives 10,000 searches a month for free and has no monthly stop of its own, so Orchid counts and stops before that.
    static let most = 9_500
    /// Google's months start at midnight in California.
    private static var month: String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let d = c.dateComponents([.year, .month], from: Date()); return "\(d.year!)-\(d.month!)"
    }
    static var used: Int { UserDefaults.standard.string(forKey: "placesMonth") == month ? UserDefaults.standard.integer(forKey: "placesUsed") : 0 }
    private static func count() { let n = used + 1; UserDefaults.standard.set(month, forKey: "placesMonth"); UserDefaults.standard.set(n, forKey: "placesUsed") }
    /// Why nothing comes up, if nothing can.
    static var trouble: String? {
        if key == nil { return "Place search needs a Google Maps key. Add it in Settings, under Accounts." }
        if used >= most { return "This month's free place searches are used up. They start again next month." }
        return refused
    }
    private static var refused: String?

    static func search(_ text: String, session: String) async -> [Place] {
        guard let key, text.count > 2, used < most else { return [] }
        count()
        var q = URLRequest(url: URL(string: GoogleAPI.places + "/places:autocomplete")!, timeoutInterval: 6)
        q.httpMethod = "POST"
        q.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        q.httpBody = try? JSONSerialization.data(withJSONObject: ["input": text, "sessionToken": session])
        guard let (data, r) = try? await URLSession.shared.data(for: q) else { if !Task.isCancelled { refused = "Google Maps can't be reached right now." }; return [] }
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (r as? HTTPURLResponse)?.statusCode == 200 else {
            refused = "Google Maps said no: " + ((o["error"] as? [String: Any])?["message"] as? String ?? "no reason given")
            return []
        }
        refused = nil
        return (o["suggestions"] as? [[String: Any]] ?? []).compactMap { s in
            guard let p = s["placePrediction"] as? [String: Any], let id = p["placeId"] as? String, let full = (p["text"] as? [String: Any])?["text"] as? String else { return nil }
            let f = p["structuredFormat"] as? [String: Any]
            return Place(id: id, name: (f?["mainText"] as? [String: Any])?["text"] as? String ?? full, detail: (f?["secondaryText"] as? [String: Any])?["text"] as? String ?? "", full: full)
        }
    }
}
