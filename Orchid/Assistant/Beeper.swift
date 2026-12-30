import Foundation
import Observation

/// Your Beeper chats, for Orion to read. Beeper answers on this Mac only, while it's open. Orchid only ever asks it to read:
/// nothing here can send, react or mark as read. A chat you turn off is never shown to Orion.
@MainActor @Observable
final class Beeper {
    struct Chat: Identifiable, Equatable, Sendable {
        let id: String, title: String, network: String, group: Bool, unread: Int, last: Date?, people: [String]
    }
    struct Message: Sendable { let chat: String, at: Date?, who: String, text: String, key: String }

    private(set) var ready: Bool
    private(set) var chats: [Chat] = []
    private(set) var problem: String?
    private(set) var checking = false
    /// The chats Orion can't see, with their names so they can be listed while Beeper is closed.
    private(set) var off: [String: String]

    private static let slot = "beeper"
    init() {
        ready = DemoCalendarSource.isOn || Keychain.read(Self.slot) != nil
        off = DemoCalendarSource.isOn ? [:] : UserDefaults.standard.dictionary(forKey: "beeperOff") as? [String: String] ?? [:]
    }

    func connect(_ text: String) async -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        checking = true; defer { checking = false }
        do {
            _ = try await Self.get(["v1", "chats"], token: t)
            try Keychain.save(t, for: Self.slot)
            ready = true; problem = nil
            await refresh()
            return true
        } catch { problem = error.localizedDescription; return false }
    }
    func disconnect() { Keychain.delete(Self.slot); ready = false; chats = []; problem = nil }

    func refresh() async {
        guard ready else { return }
        checking = true; defer { checking = false }
        do { chats = try await find("", unread: false, since: nil, most: 200, all: true); problem = nil } catch { problem = error.localizedDescription }
    }
    func turn(_ c: Chat, on: Bool) {
        off[c.id] = on ? nil : c.title
        if !DemoCalendarSource.isOn { UserDefaults.standard.set(off, forKey: "beeperOff") }
    }

    // MARK: Reading

    /// Chats by name or person, the latest first. Ones that are off stay out, except for the page where you turn them on.
    func find(_ words: String, unread: Bool, since: Date?, most: Int, all: Bool = false) async throws -> [Chat] {
        if DemoCalendarSource.isOn { return Self.made.filter { (all || off[$0.id] == nil) && (words.isEmpty || $0.title.localizedCaseInsensitiveContains(words)) && (!unread || $0.unread > 0) } }
        var ask = [URLQueryItem(name: "limit", value: "200")]
        if !words.isEmpty { ask.append(.init(name: "query", value: words)); ask.append(.init(name: "scope", value: "titles")) }
        if unread { ask.append(.init(name: "unreadOnly", value: "true")) }
        if let since { ask.append(.init(name: "lastActivityAfter", value: since.formatted(.iso8601))) }
        func read(_ q: [URLQueryItem]) async throws -> [Chat] { Self.items(try await Self.get(["v1", "chats", "search"], q, token: token())).compactMap(Self.chat) }
        var found = try await read(ask)
        // The name of someone in it, too.
        if !words.isEmpty { found += try await read(ask.map { $0.name == "scope" ? .init(name: "scope", value: "participants") : $0 }) }
        var seen = Set<String>()
        return Array(found.filter { (all || off[$0.id] == nil) && seen.insert($0.id).inserted }.sorted { ($0.last ?? .distantPast) > ($1.last ?? .distantPast) }.prefix(most))
    }

    /// The newest messages of one chat, or the ones before a place in it, oldest first.
    func read(_ id: String, before: String?, most: Int) async throws -> [Message] {
        if let name = off[id] { throw CalendarProblem("The user turned \u{201c}\(name)\u{201d} off, so you can't read it.") }
        if DemoCalendarSource.isOn { return Self.said.filter { $0.chat == id } }
        var out: [Message] = [], place = before
        while out.count < most {
            let q = place.map { [URLQueryItem(name: "cursor", value: $0), URLQueryItem(name: "direction", value: "before")] } ?? []
            let page = try await Self.get(["v1", "chats", id, "messages"], q, token: token())
            let more = Self.items(page).compactMap(Self.message)
            out += more
            let next = page["oldestCursor"] as? String ?? more.min { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }?.key
            guard !more.isEmpty, page["hasMore"] as? Bool == true, let next, next != place else { break }
            place = next
        }
        return Array(out.sorted { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }.suffix(most))
    }

    /// Messages with these words, in any chat that's on, newest first, each with its chat's name.
    func search(_ words: String, chat: String?, from: Date?, to: Date?, mine: Bool?) async throws -> [(chat: String, message: Message)] {
        if let chat, let name = off[chat] { throw CalendarProblem("The user turned \u{201c}\(name)\u{201d} off, so you can't read it.") }
        if DemoCalendarSource.isOn { return Self.said.filter { m in off[m.chat] == nil && m.text.localizedCaseInsensitiveContains(words) }.map { m in (Self.made.first { $0.id == m.chat }?.title ?? "", m) } }
        var ask = [URLQueryItem(name: "limit", value: "20"), URLQueryItem(name: "excludeLowPriority", value: "false")]
        if !words.isEmpty { ask.append(.init(name: "query", value: words)) }
        if let chat { ask.append(.init(name: "chatIDs", value: chat)) }
        if let from { ask.append(.init(name: "dateAfter", value: from.formatted(.iso8601))) }
        if let to { ask.append(.init(name: "dateBefore", value: to.formatted(.iso8601))) }
        if let mine { ask.append(.init(name: "sender", value: mine ? "me" : "others")) }
        var out: [(chat: String, message: Message)] = [], place: String?
        for _ in 0..<3 {
            let q = place.map { ask + [URLQueryItem(name: "cursor", value: $0), URLQueryItem(name: "direction", value: "before")] } ?? ask
            let page = try await Self.get(["v1", "messages", "search"], q, token: token())
            let names = page["chats"] as? [String: Any] ?? [:]
            for m in Self.items(page).compactMap(Self.message) where off[m.chat] == nil {
                out.append(((names[m.chat] as? [String: Any])?["title"] as? String ?? chats.first { $0.id == m.chat }?.title ?? "A chat", m))
            }
            guard page["hasMore"] as? Bool == true, let next = page["oldestCursor"] as? String, next != place else { break }
            place = next
        }
        return out
    }

    // MARK: The line to Beeper

    private func token() throws -> String {
        guard let t = Keychain.read(Self.slot) else { throw CalendarProblem("Beeper isn't connected. The user can connect it in Orchid's Settings, under Accounts.") }
        return t
    }
    private nonisolated static func get(_ path: [String], _ ask: [URLQueryItem] = [], token: String) async throws -> [String: Any] {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        func safe(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
        var u = URLComponents()
        u.scheme = "http"; u.host = "localhost"; u.port = 23373
        u.percentEncodedPath = "/" + path.map(safe).joined(separator: "/")
        if !ask.isEmpty { u.percentEncodedQuery = ask.map { "\(safe($0.name))=\(safe($0.value ?? ""))" }.joined(separator: "&") }
        guard let url = u.url, !path.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw CalendarProblem("That isn't a chat.") }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data, answer: URLResponse
        do { (data, answer) = try await line.data(for: r) } catch is CancellationError { throw CancellationError() } catch { throw CalendarProblem("Beeper didn't answer. It has to be open on this Mac, with its API turned on.") }
        switch (answer as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: break
        case 401, 403: throw CalendarProblem("Beeper didn't take the token. It may have run out. Make a new one in Beeper and connect again in Orchid's Settings, under Accounts.")
        case 404: throw CalendarProblem("Beeper doesn't know that chat.")
        case let c: throw CalendarProblem("Beeper answered with an error (\(c)).")
        }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CalendarProblem("Beeper's answer couldn't be read.") }
        return o
    }
    /// Nothing it says is kept on disk.
    private nonisolated static let line = URLSession(configuration: .ephemeral, delegate: Stay(), delegateQueue: nil)
    /// The token never follows a redirect somewhere else.
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    private nonisolated static func items(_ o: [String: Any]) -> [[String: Any]] { o["items"] as? [[String: Any]] ?? [] }
    private nonisolated static func date(_ x: Any?) -> Date? {
        guard let s = x as? String else { return nil }
        return (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
    }
    private nonisolated static func chat(_ o: [String: Any]) -> Chat? {
        guard let id = o["id"] as? String else { return nil }
        let people = ((o["participants"] as? [String: Any])?["items"] as? [[String: Any]] ?? []).filter { $0["isSelf"] as? Bool != true }.compactMap { $0["fullName"] as? String ?? $0["username"] as? String ?? $0["phoneNumber"] as? String }
        let title = o["title"] as? String ?? ""
        return Chat(id: id, title: title.isEmpty ? people.prefix(3).joined(separator: ", ") : title, network: o["network"] as? String ?? "", group: o["type"] as? String == "group", unread: o["unreadCount"] as? Int ?? 0, last: date(o["lastActivity"]), people: people)
    }
    private nonisolated static func message(_ o: [String: Any]) -> Message? {
        guard let chat = o["chatID"] as? String else { return nil }
        let text = o["text"] as? String ?? "", files = (o["attachments"] as? [[String: Any]] ?? []).map { "(\($0["fileName"] as? String ?? $0["type"] as? String ?? "attachment"))" }
        let all = ([text] + files).filter { !$0.isEmpty }.joined(separator: " ")
        guard !all.isEmpty else { return nil }
        return Message(chat: chat, at: date(o["timestamp"]), who: o["isSender"] as? Bool == true ? "The user" : o["senderName"] as? String ?? "Someone", text: all, key: o["sortKey"] as? String ?? "")
    }

    // MARK: Made up, for trying things out

    private static var made: [Chat] { [
        Chat(id: "!a", title: "Maya", network: "iMessage", group: false, unread: 1, last: .now, people: ["Maya"]),
        Chat(id: "!b", title: "Reading group", network: "WhatsApp", group: true, unread: 0, last: .now.addingTimeInterval(-9000), people: ["Maya", "Tom"]),
        Chat(id: "!c", title: "Landlord", network: "SMS", group: false, unread: 0, last: .now.addingTimeInterval(-99000), people: ["Landlord"]),
    ] }
    private static var said: [Message] { [
        Message(chat: "!a", at: .now, who: "Maya", text: "Can we move the walk to nine?", key: "2"),
        Message(chat: "!b", at: .now, who: "Tom", text: "Chapter four for next time", key: "3"),
        Message(chat: "!c", at: .now, who: "Landlord", text: "The walk-through is on Friday", key: "4"),
    ] }
}
