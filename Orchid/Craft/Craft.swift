import Foundation
import Observation

/// Your Craft tasks, through the connection you make in Craft (its own link, and a key if it uses one).
/// Craft is the record. Orchid changes four things there, and only when you do them here: done or not, the time at the
/// end of a title, the day and the deadline. Dropping a task marks it canceled. A new one is only added
/// when you say yes to one Orion drafted. No task is ever deleted.
/// The one page it writes on is "Latest rules", which Orion and the project's chat share.
@MainActor @Observable
final class Craft {
    struct Item {
        var id: String, markdown: String, state: String
        var day: Int?, due: Int?
        var finished: Date?
        var doc: String, docID: String
        /// Everything else Craft says about it, like how it repeats, to see that a change left it alone.
        var rest: String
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

    /// A page's lines, top to bottom, without its tasks. Only ever read.
    func page(_ id: String) async throws -> [Line] {
        let r = try await call("/blocks?maxDepth=-1&id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-"))) ?? ""))
        var out: [Line] = []
        func walk(_ blocks: [[String: Any]]) {
            for b in blocks {
                let raw = b["markdown"] as? String ?? (b["title"] as? [String: Any])?["markdown"] as? String ?? ""
                if b["listStyle"] as? String == "task" { continue }
                for l in raw.components(separatedBy: "\n") {
                    let t = l.trimmingCharacters(in: .whitespaces)
                    if t.range(of: "^[-*+] \\[.\\]", options: .regularExpression) != nil { continue }
                    let head = (b["textStyle"] as? String)?.range(of: "^h[1-6]$", options: .regularExpression) != nil || t.range(of: "^#{1,6} ", options: .regularExpression) != nil
                    let words = Self.plain(t)
                    if !words.isEmpty { out.append(Line(text: words, heading: head)) }
                }
                walk(b["content"] as? [[String: Any]] ?? [])
            }
        }
        walk(r["content"] as? [[String: Any]] ?? r["blocks"] as? [[String: Any]] ?? r["items"] as? [[String: Any]] ?? [])
        return out
    }
    struct Line: Equatable { var text: String, heading: Bool }

    // MARK: The rules Orion and the project's chat share

    private static let rulesPage = "2af57c1e-a100-ae79-a42f-11706971b6e7"
    func rules() async throws -> [(id: String, text: String)] {
        guard !GoogleAPI.isFake else { return [] }
        let r = try await call("/blocks?maxDepth=1&id=" + Self.rulesPage)
        return (r["content"] as? [[String: Any]] ?? []).compactMap { b in
            guard let id = b["id"] as? String, let t = b["markdown"] as? String else { return nil }
            return (id, t.replacingOccurrences(of: "^\\s*[-*+]\\s+", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    /// Takes a line off that page, puts one at its top, or both. Both come as they are in the notes, with a dash.
    func rule(remove old: String?, add new: String?) async throws {
        guard !GoogleAPI.isFake else { return }
        let now = try await rules()
        if let new, !now.contains(where: { "- " + $0.text == new }) {
            _ = try await call("/blocks", method: "POST", body: ["blocks": [["type": "text", "markdown": new]], "position": ["position": "start", "pageId": Self.rulesPage]])
        }
        if let old {
            let ids = now.filter { "- " + $0.text == old }.map(\.id)
            if !ids.isEmpty { _ = try await call("/blocks", method: "DELETE", body: ["blockIds": ids]) }
        }
    }
    /// The words alone, without the marks for lists, links and bold.
    nonisolated static func plain(_ s: String) -> String {
        var t = s
        for (a, b) in [("^\\s*(?:>\\s*)*(?:[-*+]\\s+|\\d+[.)]\\s+|#{1,6}\\s+)?", ""), ("</?[A-Za-z][^>]*>", ""), ("!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1"), ("\\*\\*|__|~~|`|==", ""), ("(^|\\s)[*_](\\S[^*_]*)[*_](?=\\s|$|[.,;:!?])", "$1$2"), ("^[-*_]{3,}$", ""), ("\\\\([^\\w\\s])", "$1")] {
            t = t.replacingOccurrences(of: a, with: b, options: .regularExpression)
        }
        for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] { t = t.replacingOccurrences(of: a, with: b) }
        return t.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Asking Craft

    private func call(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> [String: Any] {
        let data = try await answer(path, method: method, body: body)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    private func answer(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        guard let url = URL(string: base + path) else { throw CalendarProblem("Craft isn't connected.") }
        var q = URLRequest(url: url, timeoutInterval: 25)
        q.httpMethod = method
        q.cachePolicy = .reloadIgnoringLocalCacheData
        q.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty { q.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body { q.httpBody = try JSONSerialization.data(withJSONObject: body); q.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for attempt in 0..<3 {
            let (data, response) = try await Self.session.data(for: q)
            let http = response as? HTTPURLResponse, status = http?.statusCode ?? 0
            // Too many at once. Craft says how long to wait, and nothing was changed.
            if status == 429, attempt < 2 {
                try await Task.sleep(for: .seconds(min(20, Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? Double(2 << attempt))))
                continue
            }
            switch status {
            case 200..<300: return data
            case 401, 403: throw CalendarProblem("Craft didn't accept the key. Check the link and key in Settings, under Accounts.")
            case 404: throw CalendarProblem("Craft doesn't know that link any more. Check it in Settings, under Accounts.")
            default: throw CalendarProblem("Craft didn't answer (\(status)).")
            }
        }
        throw CalendarProblem("Craft is busy. Try again in a minute.")
    }

    func read() async throws -> [Item] {
        let data = try await answer("/tasks?scope=all")
        // Years of tasks can come at once, so they're worked through away from the main thread.
        let found = try await Task.detached(priority: .userInitiated) { try Self.items(data) }.value
        count = found.count
        return found
    }
    nonisolated private static func items(_ data: Data) throws -> [Item] {
        let r = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let items = r["items"] as? [[String: Any]] else { throw CalendarProblem("Craft's answer wasn't a list of tasks. The connection has to be the one for all documents.") }
        let found = items.compactMap { o -> Item? in
            guard let id = o["id"] as? String, let text = o["markdown"] as? String, let info = o["taskInfo"] as? [String: Any], let state = info["state"] as? String else { return nil }
            let place = o["location"] as? [String: Any] ?? [:]
            return Item(id: id, markdown: text, state: state, day: Self.day(info["scheduleDate"]), due: Self.day(info["deadlineDate"]),
                        finished: Self.moment(o["completedAt"] ?? info["completedAt"]), doc: place["title"] as? String ?? "", docID: (place["documentId"] as? String ?? "").uppercased(),
                        rest: Self.rest(info))
        }
        guard found.count == items.count || !found.isEmpty else { throw CalendarProblem("Craft's tasks came in a form Orchid doesn't know.") }
        return found
    }

    /// Craft's tasks as Orchid keeps them. Finished ones stay for a while, to look back on.
    nonisolated static func tasks(_ items: [Item], in data: OrchidData) -> [OrchidTask] {
        let old = Dictionary(data.tasks.compactMap { t in t.craft.map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
        let words = (data.craftWords ?? []).compactMap { w in (try? NSRegularExpression(pattern: w.words, options: .caseInsensitive)).map { ($0, w.area) } }
        // Only areas the task panel lists, or a task would be nowhere to be seen.
        let shown = data.areas.filter(\.task), listed = Set(shown.map(\.key))
        func place(_ text: String) -> String? {
            let all = NSRange(text.startIndex..., in: text)
            if let w = words.first(where: { $0.0.firstMatch(in: text, range: all) != nil }) { return listed.contains(w.1) ? w.1 : "misc" }
            return shown.first { text.localizedCaseInsensitiveContains($0.name) }?.key
        }
        var docs: [String: String?] = [:], seen = Set<String>()
        let oldest = Date().addingTimeInterval(-60 * 86_400)
        return items.compactMap { i in
            guard i.state == "todo" || (i.state == "done" && (i.finished ?? .distantPast) > oldest), seen.insert(i.id).inserted else { return nil }
            let (title, minutes) = split(i.markdown), was = old[i.id]
            var area = data.craftAreas?[i.docID].flatMap { listed.contains($0) ? $0 : nil }
            if area == nil { if docs[i.doc] == nil { docs[i.doc] = .some(place(i.doc)) }; area = docs[i.doc] ?? nil }
            var t = OrchidTask(id: was?.id ?? UUID(uuidString: i.id) ?? UUID(), title: title, area: area ?? place(title) ?? "misc", minutes: minutes, day: i.day, due: i.due, craft: i.id)
            t.start = was?.day == i.day ? was?.start : nil
            t.doneAt = i.state == "done" ? i.finished : nil
            return t
        }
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
                guard before.state == "todo", let new = Self.retimed(before.markdown, minutes: m) else { throw CalendarProblem("That title can't be changed safely from here, so set its time in Craft.") }
                if new != before.markdown { body["markdown"] = new; want.markdown = new }
            }
        }
        if !info.isEmpty {
            // Its other date goes along as it is, in case Craft takes these as the whole of it.
            if info["scheduleDate"] == nil, let d = before.day { info["scheduleDate"] = Self.text(d) }
            if info["deadlineDate"] == nil, let d = before.due { info["deadlineDate"] = Self.text(d) }
            body["taskInfo"] = info
        }
        guard body.count > 1 else { return try await read() }
        _ = try await call("/tasks", method: "PUT", body: ["tasksToUpdate": [body]])
        var after: [Item] = []
        for wait in [0.0, 2.0] {
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            after = try await read()
            if let now = after.first(where: { $0.id == id }), now.state == want.state, now.day == want.day, now.due == want.due, now.markdown == want.markdown, now.rest == want.rest || info["state"] != nil { return after }
        }
        problem = "Craft didn't keep \u{201c}\(Self.split(before.markdown).title)\u{201d} quite as asked. Orchid shows what Craft has now, so please check that task there."
        return after
    }

    /// Adds a task to your Craft inbox, and gives back its id and everything as Craft now has it.
    func add(_ title: String, minutes: Int, day: Int?, due: Int?) async throws -> (id: String, items: [Item]) {
        let plain = title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard let text = minutes > 0 ? Self.retimed(plain, minutes: minutes) : plain, !text.isEmpty else { throw CalendarProblem("That title can't be used for a Craft task.") }
        var info: [String: Any] = [:]
        if let day { info["scheduleDate"] = Self.text(day) }
        if let due { info["deadlineDate"] = Self.text(due) }
        var task: [String: Any] = ["markdown": text, "location": ["type": "inbox"]]
        if !info.isEmpty { task["taskInfo"] = info }
        let old = Set(try await read().map(\.id))
        _ = try await call("/tasks", method: "POST", body: ["tasks": [task]])
        for wait in [0.0, 2.0] {
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            let items = try await read()
            if let new = items.first(where: { !old.contains($0.id) && Self.split($0.markdown).title == Self.split(text).title }) { return (new.id, items) }
        }
        throw CalendarProblem("Craft took the task, but it isn't showing yet. Look in your Craft inbox before trying again.")
    }

    /// Never goes along to another address, so the key can't either.
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest) async -> URLRequest? {
            n.url?.scheme == task.originalRequest?.url?.scheme && n.url?.host() == task.originalRequest?.url?.host() ? n : nil
        }
    }
    nonisolated private static let session = URLSession(configuration: .ephemeral, delegate: Stay(), delegateQueue: nil)

    // MARK: Reading what Craft writes

    nonisolated private static func rest(_ info: [String: Any]) -> String {
        let more = info.filter { !["state", "scheduleDate", "deadlineDate", "completedAt", "canceledAt"].contains($0.key) }
        return (try? JSONSerialization.data(withJSONObject: more, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// The time at the end of a title. In "Run 5-10 min" the 5 is part of it, so that isn't one.
    nonisolated private static func time(_ t: String) -> (from: String.Index, minutes: Int)? {
        guard let m = t.firstMatch(of: ending), let n = Double(m.1) else { return nil }
        let at = m.range.lowerBound
        if !t[at].isWhitespace, at > t.startIndex, t[t.index(before: at)].isNumber { return nil }
        return (at, Int((n * (m.2.lowercased().hasPrefix("h") ? 60 : 1)).rounded()))
    }

    nonisolated private static let ending = #/\s*(?:-|–|—|→|->)\s*(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)\s*$/#.ignoresCase()
    nonisolated private static let box = #/^[\s>]*- \[.\]\s*/#

    /// The words of a task, and the minutes written at the end of them.
    nonisolated static func split(_ markdown: String) -> (title: String, minutes: Int) {
        var t = clean(markdown), minutes = 0
        if let e = time(t) { minutes = e.minutes; t = String(t[..<e.from]).trimmingCharacters(in: .whitespaces) }
        return (t.isEmpty ? "Untitled task" : t, minutes)
    }
    nonisolated private static func clean(_ markdown: String) -> String {
        markdown.replacing(box, with: "").replacing(#/\[([^\]]+)\]\([^)]*\)/#) { String($0.1) }.replacing(#/\*\*|~~|`/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The same title with another time at its end. Everything before that stays exactly as it was.
    nonisolated static func retimed(_ markdown: String, minutes: Int) -> String? {
        // A nested task, a quote or a heading could lose its place when it's written back.
        guard !markdown.contains("\n"), let first = markdown.first, !first.isWhitespace, first != ">", first != "#" else { return nil }
        var t = markdown
        if let e = time(t) { t = String(t[..<e.from]) }
        // The time is inside bold or a link, where it can't be told apart safely.
        else if split(markdown).minutes > 0 { return nil }
        else { while t.last == " " { t.removeLast() } }
        guard !t.replacing(box, with: "").trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let ends = minutes < 60 || minutes % 30 != 0 ? "\(minutes) min" : minutes == 60 ? "1 hour" : minutes % 60 == 0 ? "\(minutes / 60) hours" : "\(minutes / 60).5 hours"
        return minutes == 0 ? t : t + " - " + ends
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
