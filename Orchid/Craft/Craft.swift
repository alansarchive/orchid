import Foundation
import Observation

/// Your Craft tasks, through the connection you make in Craft (its own link, and a key if it uses one).
/// Craft is the record. Orchid changes four things there, and only when you do them here: done or not, the time at the
/// end of a title, the day and the deadline. Dropping a task marks it canceled. Nothing is ever added or deleted.
@MainActor @Observable
final class Craft {
    struct Item {
        var id: String, markdown: String, state: String
        var day: Int?, due: Int?
        var finished: Date?
        var doc: String, docID: String
    }

    private(set) var ready = false
    private(set) var count: Int?
    var problem: String?
    var onChange: () -> Void = {}
    @ObservationIgnored private var base = ""
    @ObservationIgnored private var key = ""
    private static let linkName = "craft.link", keyName = "craft.key"

    init() {
        if GoogleAPI.isFake { base = "http://127.0.0.1:8765/craft"; ready = true; return }
        guard !DemoCalendarSource.isOn, let link = Keychain.read(Self.linkName), let b = Self.base(of: link) else { return }
        base = b; key = Keychain.read(Self.keyName) ?? ""; ready = true
    }

    /// Takes any of the ways Craft shows the link, and only Craft's own address, so the key can't go anywhere else.
    nonisolated static func base(of text: String) -> String? {
        guard let u = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), u.scheme == "https", u.host() == "connect.craft.do" else { return nil }
        let p = u.pathComponents
        guard let i = p.firstIndex(where: { $0 == "links" || $0 == "link" }), i + 1 < p.count, p[i + 1].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        return "https://connect.craft.do/links/\(p[i + 1])/api/v1"
    }

    func connect(link: String, key: String) async -> Bool {
        guard let b = Self.base(of: link) else { problem = "That isn't a Craft link. It starts with https://connect.craft.do/links/"; return false }
        base = b; self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            count = try await read().count
            try Keychain.save(link, for: Self.linkName)
            if self.key.isEmpty { Keychain.delete(Self.keyName) } else { try Keychain.save(self.key, for: Self.keyName) }
        } catch { problem = error.localizedDescription; base = ""; self.key = ""; return false }
        problem = nil; ready = true; onChange()
        return true
    }
    func disconnect() {
        Keychain.delete(Self.linkName); Keychain.delete(Self.keyName)
        base = ""; key = ""; ready = false; count = nil; problem = nil; onChange()
    }

    // MARK: Asking Craft

    private func call(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw CalendarProblem("Craft isn't connected.") }
        var q = URLRequest(url: url, timeoutInterval: 25)
        q.httpMethod = method
        q.cachePolicy = .reloadIgnoringLocalCacheData
        q.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty { q.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body { q.httpBody = try JSONSerialization.data(withJSONObject: body); q.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for attempt in 0..<3 {
            let (data, response) = try await URLSession.shared.data(for: q)
            let http = response as? HTTPURLResponse, status = http?.statusCode ?? 0
            // Too many at once. Craft says how long to wait, and nothing was changed.
            if status == 429, attempt < 2 {
                try await Task.sleep(for: .seconds(min(20, Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? Double(2 << attempt))))
                continue
            }
            switch status {
            case 200..<300: return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            case 401, 403: throw CalendarProblem("Craft didn't accept the key. Check the link and key in Settings, under Accounts.")
            case 404: throw CalendarProblem("Craft doesn't know that link any more. Check it in Settings, under Accounts.")
            default: throw CalendarProblem("Craft didn't answer (\(status)).")
            }
        }
        throw CalendarProblem("Craft is busy. Try again in a minute.")
    }

    func read() async throws -> [Item] {
        let r = try await call("/tasks?scope=all")
        guard let items = r["items"] as? [[String: Any]] else { throw CalendarProblem("Craft's answer wasn't a list of tasks. The connection has to be the one for all documents.") }
        let found = items.compactMap { o -> Item? in
            guard let id = o["id"] as? String, let text = o["markdown"] as? String, let info = o["taskInfo"] as? [String: Any], let state = info["state"] as? String else { return nil }
            let place = o["location"] as? [String: Any] ?? [:]
            return Item(id: id, markdown: text, state: state, day: Self.day(info["scheduleDate"]), due: Self.day(info["deadlineDate"]),
                        finished: Self.moment(o["completedAt"] ?? info["completedAt"]), doc: place["title"] as? String ?? "", docID: (place["documentId"] as? String ?? "").uppercased())
        }
        guard found.count == items.count || !found.isEmpty else { throw CalendarProblem("Craft's tasks came in a form Orchid doesn't know.") }
        count = found.count
        return found
    }

    enum Change { case state(String), day(Int), due(Int), minutes(Int) }

    /// Makes one change, then reads Craft again to see that it's there. Gives back everything as Craft now has it.
    func write(_ id: String, _ changes: [Change]) async throws -> [Item] {
        guard let before = try await read().first(where: { $0.id == id }) else { throw CalendarProblem("That task isn't in Craft any more.") }
        var body: [String: Any] = ["id": id], info: [String: Any] = [:], want = before
        for c in changes {
            switch c {
            case .state(let s): info["state"] = s; want.state = s
            case .day(let d): info["scheduleDate"] = Self.text(d); want.day = d
            case .due(let d): info["deadlineDate"] = Self.text(d); want.due = d
            case .minutes(let m):
                guard let new = Self.retimed(before.markdown, minutes: m) else { throw CalendarProblem("That title can't be changed safely from here, so set its time in Craft.") }
                if new != before.markdown { body["markdown"] = new; want.markdown = new }
            }
        }
        if !info.isEmpty { body["taskInfo"] = info }
        guard body.count > 1 else { return try await read() }
        _ = try await call("/tasks", method: "PUT", body: ["tasksToUpdate": [body]])
        var after: [Item] = []
        for wait in [0.0, 2.0] {
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            after = try await read()
            if let now = after.first(where: { $0.id == id }), now.state == want.state, now.day == want.day, now.due == want.due, Self.clean(now.markdown) == Self.clean(want.markdown) { return after }
        }
        problem = "Craft didn't keep that change as asked, so Orchid shows what Craft has."
        return after
    }

    // MARK: Reading what Craft writes

    nonisolated private static let ending = #/\s*(?:-|–|—|→|->)\s*(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)\s*$/#.ignoresCase()
    nonisolated private static let box = #/^[\s>]*- \[.\]\s*/#

    /// The words of a task, and the minutes written at the end of them.
    nonisolated static func split(_ markdown: String) -> (title: String, minutes: Int) {
        var t = clean(markdown), minutes = 0
        if let m = t.firstMatch(of: ending), let n = Double(m.1) {
            minutes = Int((n * (m.2.lowercased().hasPrefix("h") ? 60 : 1)).rounded())
            t = String(t[..<m.range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return (t.isEmpty ? "Untitled task" : t, minutes)
    }
    nonisolated private static func clean(_ markdown: String) -> String {
        markdown.replacing(box, with: "").replacing(#/\[([^\]]+)\]\([^)]*\)/#) { String($0.1) }.replacing(#/\*\*|~~|`/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The same title with another time at its end. Everything before that stays exactly as it was.
    nonisolated static func retimed(_ markdown: String, minutes: Int) -> String? {
        guard !markdown.contains("\n") else { return nil }
        var t = markdown
        if let m = t.firstMatch(of: ending) { t = String(t[..<m.range.lowerBound]) } else { while t.last == " " { t.removeLast() } }
        guard !t.replacing(box, with: "").trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let time = minutes < 60 || minutes % 30 != 0 ? "\(minutes) min" : minutes == 60 ? "1 hour" : minutes % 60 == 0 ? "\(minutes / 60) hours" : "\(minutes / 60).5 hours"
        return minutes == 0 ? t : t + " - " + time
    }
    nonisolated static func day(_ any: Any?) -> Int? {
        let p = (any as? String ?? "").prefix(10).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Day.calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return nil }
        return Day.index(calendarDay: d)
    }
    nonisolated static func text(_ day: Int) -> String {
        let c = Day.calendar.dateComponents([.year, .month, .day], from: Day.date(day))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    nonisolated private static func moment(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        return (try? Date(s, strategy: .iso8601)) ?? (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}
