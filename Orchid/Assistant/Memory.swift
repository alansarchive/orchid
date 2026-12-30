import Foundation
import Observation
import AppKit

/// What Orion and Claude in the project both know: one note for each subject, one dated fact on each line.
/// The notes are plain files, kept in a private GitHub repository that both sides read and write.
@MainActor @Observable
final class Memory {
    struct Line: Hashable, Identifiable {
        var raw: String, date: Date?, source: String, text: String
        var id: String { raw }
    }
    struct Note: Identifiable, Hashable {
        var name: String, title: String, about: String, lines: [Line]
        var id: String { name }
    }
    enum Change: Sendable { case add(String, line: String, title: String?, about: String?), swap(String, old: String, new: String?), remove(String) }

    /// Always told to Orion in full. The others are listed, and it opens them when it needs them.
    nonisolated static let rules = "rules"
    static let always = [rules, "about"]

    private(set) var notes: [Note] = []
    private(set) var syncing = false
    /// When both sides were last the same.
    private(set) var synced: Date?
    var problem: String?
    /// The line you took away last, to put it back.
    private(set) var gone: (note: String, raw: String)?
    func putBack() { if let g = gone { change(.add(g.note, line: g.raw, title: nil, about: nil)) } }
    /// The notes as plain files.
    func reveal() { NSWorkspace.shared.activateFileViewerSelecting([Self.noteFolder]) }

    @ObservationIgnored private var texts: [String: String] = [:]
    @ObservationIgnored private var line: Task<Void, Never>?
    @ObservationIgnored private var queued = 0
    @ObservationIgnored private var tried = Date.distantPast
    @ObservationIgnored private weak var craft: Craft?

    nonisolated private static let folder = Store.folder.appendingPathComponent("memory", isDirectory: true)
    nonisolated private static let key = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/orchid_memory")
    nonisolated private static let source = "git@github.com:alansarchive/orchid-memory.git"
    /// Whether this Mac has the key to the shared notes. Without it they stay on this Mac.
    static var shared: Bool { !DemoCalendarSource.isOn && FileManager.default.fileExists(atPath: key.path) }

    // MARK: Reading

    func start(_ craft: Craft) {
        guard self.craft == nil else { return }
        self.craft = craft
        if DemoCalendarSource.isOn { texts = Self.demo } else { texts = Self.read() }
        parse(); sync(after: 0)
    }
    func note(_ name: String) -> Note? { notes.first { $0.name == name } }
    func text(_ name: String) -> String? { texts[name] }
    func find(_ words: String) -> [(note: Note, line: Line)] {
        let w = words.lowercased().split(separator: " ")
        guard !w.isEmpty else { return [] }
        return notes.flatMap { n in n.lines.filter { l in let all = (n.title + " " + l.text).lowercased(); return w.allSatisfy { all.contains($0) } }.map { (n, $0) } }
    }
    /// What Orion is told with a question: the rules and the basics in full, and what else there is.
    var brief: String {
        var out: [String] = []
        for n in Self.always { if let t = texts[n], let note = note(n) { out.append("\(note.title):\n" + OrionHands.tidy(t.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }.joined(separator: "\n"), 14_000)) } }
        let others = notes.filter { !Self.always.contains($0.name) }
        if !others.isEmpty { out.append("Other notes, to open with read_memory:\n" + others.map { "- \($0.name): \(OrionHands.safe($0.about.isEmpty ? $0.title : $0.about, 200))" }.joined(separator: "\n")) }
        return out.joined(separator: "\n\n")
    }

    // MARK: Changing

    static func made(_ fact: String, source: String) -> String {
        "- \(Craft.text(Day.today)) | \(source) | " + fact.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }
    /// Why something can't be kept, if it can't. Keys and card numbers never go in, whoever asks.
    static func refuses(_ s: String) -> String? {
        if s.firstMatch(of: /\b(?:sk-|ghp_|gho_|github_pat_|xox[abp]-|AKIA)[A-Za-z0-9_-]{8,}|-----BEGIN|\b(?:\d[ -]?){13,19}\b|(?i:\b(?:password|passcode|pin code)\s*(?:is|:|=)\s*\S+)/) != nil { return "That looks like a password, a key or an account number. Those never go in the shared notes." }
        return s.count > 1500 ? "That's too long for one line." : nil
    }
    func change(_ c: Change) {
        if case .swap(let n, let old, nil) = c { gone = (n, old) } else { gone = nil }
        Self.apply(c, &texts); parse()
        guard !DemoCalendarSource.isOn else { return }
        queued += 1
        let rule = Self.rule(c), craft = craft
        run {
            await Task.detached {
                var now = Self.read()
                Self.apply(c, &now)
                switch c { case .add(let n, _, _, _), .swap(let n, _, _), .remove(let n): Self.write(n, now[n]) }
            }.value
            self.queued -= 1
            // Rules also go on the page the project's own chat reads.
            if let rule, let craft, craft.ready {
                do { try await craft.rule(remove: rule.old, add: rule.new) } catch { self.problem = "The rule is saved, but not on your Craft page yet. " + error.localizedDescription }
            }
        }
        sync(after: 0)
    }
    /// Keeps a chat beside the notes, so the project can find it too. Nil takes it away.
    func keep(chat name: String, _ text: String?) {
        guard !DemoCalendarSource.isOn else { return }
        run {
            await Task.detached {
                let to = Self.folder.appendingPathComponent("chats", isDirectory: true), f = to.appendingPathComponent(name + ".md")
                try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                if let text { try? text.write(to: f, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: f) }
            }.value
        }
        sync(after: text == nil ? 0 : 60)
    }
    private static func rule(_ c: Change) -> (old: String?, new: String?)? {
        switch c {
        case .add(rules, let l, _, _): (nil, l)
        case .swap(rules, let o, let n): (o, n)
        default: nil
        }
    }

    nonisolated private static func apply(_ c: Change, _ t: inout [String: String]) {
        switch c {
        case .add(let n, let l, let title, let about):
            var s = t[n] ?? "# \(title ?? n.replacingOccurrences(of: "-", with: " ").capitalized)\n" + (about.map { "> \($0)\n" } ?? "") + "\n"
            if !s.hasSuffix("\n") { s += "\n" }
            if !s.components(separatedBy: "\n").contains(l) { s += l + "\n" }
            t[n] = s
        case .swap(let n, let old, let new):
            guard let s = t[n] else { return }
            var lines = s.components(separatedBy: "\n")
            guard let i = lines.firstIndex(of: old) else { return }
            if let new { lines[i] = new } else { lines.remove(at: i) }
            t[n] = lines.joined(separator: "\n")
        case .remove(let n): t[n] = nil
        }
    }

    private func parse() {
        notes = texts.map { name, s in
            var n = Note(name: name, title: name, about: "", lines: [])
            for l in s.components(separatedBy: "\n") {
                if l.hasPrefix("# ") { n.title = String(l.dropFirst(2)) }
                else if l.hasPrefix("> ") { n.about = String(l.dropFirst(2)) }
                else if l.hasPrefix("- ") {
                    if let m = l.wholeMatch(of: /- (\d{4}-\d{2}-\d{2}) \| ([^|]*) \| (.*)/) { n.lines.append(Line(raw: l, date: Craft.day(String(m.1)).map(Day.date), source: String(m.2), text: String(m.3))) }
                    else { n.lines.append(Line(raw: l, date: nil, source: "", text: String(l.dropFirst(2)))) }
                }
            }
            return n
        }
        .sorted { (Self.always.firstIndex(of: $0.name) ?? 9, $0.title) < (Self.always.firstIndex(of: $1.name) ?? 9, $1.title) }
    }

    // MARK: Keeping both sides the same

    /// One thing at a time, in order.
    private func run(_ work: @escaping @MainActor () async -> Void) {
        let before = line
        line = Task { await before?.value; await work() }
    }
    func sync(after seconds: TimeInterval) {
        guard !DemoCalendarSource.isOn, craft != nil, Date().timeIntervalSince(tried) >= seconds else { return }
        tried = Date(); pending = true
        run { [weak self] in
            guard let self else { return }
            syncing = true; pending = false
            defer { syncing = false }
            do {
                if Self.shared { try await Task.detached { try Self.meet() }.value; synced = Date() }
                if let craft, craft.ready { try await takeRules(craft) }
                problem = nil
            } catch { problem = "The shared notes aren't up to date. " + error.localizedDescription }
            if queued == 0 {
                let now = await Task.detached { Self.read() }.value
                if queued == 0, now != texts { texts = now; parse() }
            }
        }
    }
    /// Gets the newest before a question, without making you wait long for it.
    func fresh() async {
        sync(after: 15)
        for _ in 0..<50 where syncing || queued > 0 || pending { try? await Task.sleep(for: .milliseconds(50)) }
    }
    /// Asked for, but not begun yet.
    @ObservationIgnored private var pending = false
    /// Rules the project's chat wrote on the Craft page, which it can do and the repository it can't.
    private func takeRules(_ craft: Craft) async throws {
        let found = try await craft.rules().map { "- " + $0.text }.filter { $0.wholeMatch(of: /- \d{4}-\d{2}-\d{2} \| [^|]+ \| .+/) != nil }
        var seen = Set(UserDefaults.standard.stringArray(forKey: "craftRules") ?? [])
        let have = Set((texts[Self.rules] ?? "").components(separatedBy: "\n")), new = found.reversed().filter { !have.contains($0) && !seen.contains($0) }
        for l in new {
            Self.apply(.add(Self.rules, line: l, title: "Rules", about: "How things should be done. Always followed."), &texts)
            await Task.detached { var now = Self.read(); Self.apply(.add(Self.rules, line: l, title: "Rules", about: "How things should be done. Always followed."), &now); Self.write(Self.rules, now[Self.rules]) }.value
        }
        seen.formUnion(found)
        UserDefaults.standard.set(Array(seen).sorted().suffix(500), forKey: "craftRules")
        if !new.isEmpty { parse(); if Self.shared { try await Task.detached { try Self.meet() }.value } }
    }

    /// Takes away everything the notes said before, so what was deleted is gone from their history too.
    func eraseHistory() {
        guard Self.shared else { return }
        run { [weak self] in
            guard let self else { return }
            syncing = true
            defer { syncing = false }
            do { try await Task.detached { try Self.meet(); try Self.forget() }.value; synced = Date(); problem = nil }
            catch { problem = "The history wasn't erased. " + error.localizedDescription }
        }
    }

    // MARK: Away from the main thread

    nonisolated private static var noteFolder: URL { folder.appendingPathComponent("notes", isDirectory: true) }
    /// The Craft page with the rules, named in a file beside the notes, since it's nobody else's business.
    nonisolated static var rulesPage: String? {
        (try? String(contentsOf: folder.appendingPathComponent("craft-rules-page"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /[0-9A-Fa-f-]{36}/).map { String($0.0) }
    }
    nonisolated private static func read() -> [String: String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: noteFolder, includingPropertiesForKeys: nil)) ?? []
        return Dictionary(files.filter { $0.pathExtension == "md" }.compactMap { f in (try? String(contentsOf: f, encoding: .utf8)).map { (f.deletingPathExtension().lastPathComponent, $0) } }, uniquingKeysWith: { a, _ in a })
    }
    nonisolated private static func write(_ name: String, _ text: String?) {
        let f = noteFolder.appendingPathComponent(name + ".md")
        try? FileManager.default.createDirectory(at: noteFolder, withIntermediateDirectories: true)
        if let text { try? text.write(to: f, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: f) }
    }

    @discardableResult
    nonisolated private static func git(_ args: String...) throws -> String {
        let p = Process(), out = Pipe(), hosts = Store.folder.appendingPathComponent("github_hosts")
        if !FileManager.default.fileExists(atPath: hosts.path) { try Updater.github.write(to: hosts, atomically: true, encoding: .utf8) }
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", folder.path, "-c", "user.name=Orion", "-c", "user.email=orion@orchid.invalid", "-c", "commit.gpgsign=false"] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_SSH_COMMAND"] = "/usr/bin/ssh -i '\(key.path)' -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -o UserKnownHostsFile='\"\(hosts.path)\"'"
        env["GIT_TERMINAL_PROMPT"] = "0"; env["GIT_EDITOR"] = "true"
        p.environment = env
        p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw CalendarProblem(text.split(separator: "\n").last.map(String.init) ?? "Git didn't work.") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Saves what's new here, takes what's new there, and sends the two together.
    nonisolated private static func meet() throws {
        let files = FileManager.default
        if !files.fileExists(atPath: folder.appendingPathComponent(".git").path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try git("init", "-q", "-b", "main")
            try git("remote", "add", "origin", source)
        }
        // Left over from being cut off halfway.
        if files.fileExists(atPath: folder.appendingPathComponent(".git/rebase-merge").path) { _ = try? git("rebase", "--abort") }
        try git("fetch", "-q", "origin", "main")
        // Lines added on both sides are both kept, also before the repository's own setting is here.
        try files.createDirectory(at: folder.appendingPathComponent(".git/info"), withIntermediateDirectories: true)
        try "*.md merge=union\n".write(to: folder.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
        let mine = (try? git("rev-parse", "-q", "--verify", "HEAD")) != nil
        if !mine {
            // Notes written before the first time stay, next to what comes.
            let early = read()
            try git("reset", "-q", "--hard", "origin/main")
            for (n, t) in early { var now = read(); for l in t.components(separatedBy: "\n") where l.hasPrefix("- ") { apply(.add(n, line: l, title: nil, about: nil), &now) }; write(n, now[n]) }
        }
        for _ in 0..<3 {
            try git("add", "-A")
            if (try? git("diff", "--cached", "--quiet")) == nil { try git("commit", "-q", "-m", "Notes from Orchid") }
            do { try git("rebase", "-q", "origin/main") } catch {
                _ = try? git("rebase", "--abort")
                // A note one side changed and the other took away: it stays.
                do { try git("merge", "-q", "-X", "ours", "-m", "Both sides", "origin/main") }
                catch { try git("add", "-A"); try git("commit", "-q", "-m", "Both sides") }
            }
            guard try git("rev-parse", "HEAD") != git("rev-parse", "origin/main") else { return }
            // Someone else may have been first.
            do { try git("push", "-q", "origin", "HEAD:main"); return } catch { try git("fetch", "-q", "origin", "main") }
        }
        throw CalendarProblem("GitHub didn't take them. Orchid tries again in a few minutes.")
    }
    nonisolated private static func forget() throws {
        let there = try git("rev-parse", "origin/main"), fresh = try git("commit-tree", "HEAD^{tree}", "-m", "Notes")
        try git("push", "-q", "--force-with-lease=main:\(there)", "origin", "\(fresh):refs/heads/main")
        try git("reset", "-q", "--hard", fresh)
        try git("fetch", "-q", "origin", "main")
        try git("reflog", "expire", "--expire=now", "--all")
        try git("gc", "-q", "--prune=now")
    }

    private static let demo = [
        "rules": "# Rules\n> How things should be done. Always followed.\n\n- 2026-12-01 | you | Leave the evenings free.\n- 2026-12-12 | Orion | Meetings go after lunch when there's a choice.\n",
        "about": "# About you\n> The basics.\n\n- 2026-12-01 | you | Studies design and works part time.\n",
        "reading-group": "# Reading group\n> Who's in it and what's next.\n\n- 2026-12-05 | Orion | Meets every second Thursday at seven, at the library.\n- 2026-12-20 | project | The next book is The Left Hand of Darkness.\n",
    ]
}
