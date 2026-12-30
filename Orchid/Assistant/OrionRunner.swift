import Foundation

/// Runs the Claude Code already on this Mac, signed in as you, and talks to it line by line.
/// It can only read. What it may use is on a list, everything else is refused, and it can't ask for more.
@MainActor
final class OrionRunner {
    enum Event {
        case ready(session: String, tools: [String])
        case text(String), newText, thinking, tool(String)
        case done(session: String?, failed: String?)
        case gone(String?)
    }

    private let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
    private let tell: (Event) -> Void
    private var ended = false
    private(set) var used = Date()

    /// The newest copy on this Mac: one you installed, or the one the Claude app keeps for itself.
    static func find() -> URL? {
        let args = ProcessInfo.processInfo.arguments
        if DemoCalendarSource.isOn { return args.firstIndex(of: "-orionWith").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil } }
        let files = FileManager.default, home = files.homeDirectoryForCurrentUser
        let usual = [home.appending(path: ".local/bin/claude"), URL(fileURLWithPath: "/opt/homebrew/bin/claude"), URL(fileURLWithPath: "/usr/local/bin/claude")]
        if let f = usual.first(where: { files.isExecutableFile(atPath: $0.path) }) { return f }
        let app = home.appending(path: "Library/Application Support/Claude")
        var found: [(URL, Date)] = []
        for top in (try? files.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)) ?? [] where top.lastPathComponent.hasPrefix("claude-code") {
            for v in (try? files.contentsOfDirectory(at: top, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                for end in ["claude.app/Contents/MacOS/claude", "claude"] {
                    let f = v.appending(path: end)
                    var folder: ObjCBool = false
                    guard files.fileExists(atPath: f.path, isDirectory: &folder), !folder.boolValue, files.isExecutableFile(atPath: f.path) else { continue }
                    found.append((f, (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast))
                }
            }
        }
        return found.max { $0.1 < $1.1 }?.0
    }

    init(resume: String?, tell: @escaping (Event) -> Void) throws {
        self.tell = tell
        guard let claude = Self.find() else { throw CalendarProblem("Orion needs the Claude app or Claude Code on this Mac.") }
        // Writing to a program that has just quit would otherwise take Orchid down with it.
        signal(SIGPIPE, SIG_IGN)
        let room = Store.folder.appending(path: "orion", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
        process.executableURL = claude
        process.currentDirectoryURL = room
        var a = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                 // Named, so it's never one that bills extra.
                 "--model", "claude-opus-5-6", "--effort", "high",
                 // Your own Claude Code settings could allow more, so they're left out.
                 "--restricted", "--setting-sources", "", "--permission-mode", "dontAsk", "--permission-prompts", "none", "--disable-slash-commands",
                 "--tools", OrionTools.own.joined(separator: ","),
                 "--allowedTools", OrionTools.allowed.joined(separator: ","),
                 "--system-prompt", Orion.manner]
        if !OrionTools.blocked.isEmpty { a += ["--disallowedTools", OrionTools.blocked.joined(separator: ",")] }
        if let resume { a += ["--resume", resume] }
        process.arguments = a
        // Only what it needs. An API key in the environment would bill apart from your plan.
        let env = ProcessInfo.processInfo.environment
        var e = env.filter { ["HOME", "USER", "LOGNAME", "LANG", "TMPDIR", "SHELL"].contains($0.key) }
        e["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        // Your connected apps have to be there before the first question.
        e["MCP_CONNECTION_NONBLOCKING"] = "0"
        process.environment = e
        process.standardInput = input; process.standardOutput = output; process.standardError = errors

        let (lines, more) = AsyncStream.makeStream(of: Data.self)
        let whole = Lines()
        output.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; more.finish(); return }
            for l in whole.add(d) { more.yield(l) }
        }
        let said = Tail()
        errors.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { said.add(d) }
        }
        try process.run()
        Task { [weak self] in
            for await l in lines { self?.read(l) }
            self?.finish(said.text)
        }
    }

    /// Cuts what comes in into whole lines.
    private final class Lines: @unchecked Sendable {
        private var rest = Data()
        private let lock = NSLock()
        func add(_ d: Data) -> [Data] {
            lock.withLock {
                rest.append(d)
                var out: [Data] = []
                while let end = rest.firstIndex(of: 10) { out.append(Data(rest[rest.startIndex..<end])); rest = Data(rest[(end + 1)...]) }
                return out
            }
        }
    }

    /// The end of what it wrote to its error log.
    private final class Tail: @unchecked Sendable {
        private var data = Data()
        private let lock = NSLock()
        func add(_ d: Data) { lock.withLock { data.append(d); if data.count > 2000 { data = Data(data.suffix(2000)) } } }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
    }

    private func finish(_ why: String) {
        guard !ended else { return }
        ended = true
        tell(.gone(why.isEmpty ? nil : why))
    }

    private func write(_ o: [String: Any]) throws {
        guard !ended, process.isRunning else { throw CalendarProblem("Orion stopped. Ask again to start it.") }
        used = Date()
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: o) + Data([10]))
    }
    func ask(_ text: String) throws {
        try write(["type": "user", "message": ["role": "user", "content": [["type": "text", "text": text]]], "parent_tool_use_id": NSNull()])
    }
    /// Stops the answer and keeps the conversation.
    func interrupt() { try? write(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]]) }
    func quit() {
        guard !ended else { return }
        ended = true
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    private func read(_ line: Data) {
        guard !ended, let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        used = Date()
        switch o["type"] as? String {
        case "system" where o["subtype"] as? String == "init":
            tell(.ready(session: o["session_id"] as? String ?? "", tools: o["tools"] as? [String] ?? []))
        case "stream_event":
            guard let e = o["event"] as? [String: Any] else { return }
            if let d = e["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String { tell(.text(t)) }
            else if e["type"] as? String == "content_block_start", let b = e["content_block"] as? [String: Any] {
                switch b["type"] as? String {
                case "text": tell(.newText)
                case "thinking": tell(.thinking)
                case "tool_use", "server_tool_use": tell(.tool(b["name"] as? String ?? ""))
                default: break
                }
            }
        case "result":
            let bad = o["is_error"] as? Bool == true
            tell(.done(session: o["session_id"] as? String, failed: bad ? (o["result"] as? String ?? (o["errors"] as? [String])?.first ?? "Something went wrong.") : nil))
        default: break
        }
    }
}
