import AppKit
import Observation

/// Finds newer versions of Orchid in its private repository and puts them in place when you say so.
/// Only versions that passed the checks are put on the `updates` branch, so nothing else is ever offered.
@MainActor @Observable
final class Updater {
    struct Version: Codable, Equatable { var build: Int, notes: [String] }
    enum State: Equatable { case idle, checking, ready, installing, placed }

    private(set) var state = State.idle
    private(set) var found: Version?
    /// The card is open. After Later, a mark in the sidebar opens it again.
    var asking = false
    /// What to say after a check you asked for.
    var word: String?

    @ObservationIgnored private var lastCheck = Date.distantPast
    @ObservationIgnored private var seen = ""

    nonisolated static let home = URL(fileURLWithPath: NSHomeDirectory())
    nonisolated private static let key = home.appendingPathComponent(".ssh/orchid_readonly")
    nonisolated private static let folder = Store.folder.appendingPathComponent("updates", isDirectory: true)
    /// GitHub's own key, as it publishes it, so nothing can stand in for GitHub.
    nonisolated private static let github = "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n"
    nonisolated private static let hosts = folder.appendingPathComponent("github_known_hosts")
    nonisolated private static let source = "git@github.com:alansarchive/orchid.git"
    nonisolated static var build: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    /// Tests, measuring and made-up calendars never update themselves.
    var isOn: Bool { !DemoCalendarSource.isOn && !GoogleAPI.isFake && !Bench.isOn && FileManager.default.fileExists(atPath: Self.key.path) }

    func check(asked: Bool = false) {
        if asked, found != nil, state == .ready || state == .placed { asking = true; return }
        guard isOn else { if asked { word = "This Mac isn't set up to get updates." }; return }
        guard state == .idle || state == .ready, asked || Date().timeIntervalSince(lastCheck) > 1800 else { return }
        lastCheck = Date()
        let before = state
        state = .checking
        Task {
            do {
                let old = seen
                let new = try await Task.detached { try Self.look(old) }.value
                if let new { seen = new.commit; found = new.version }
                if let f = found, f.build > Self.build { state = .ready; if new != nil || asked { asking = true } }
                else { state = .idle; found = nil; if asked { word = "You have the newest Orchid." } }
            } catch {
                state = before
                if asked { word = "Orchid couldn't look for an update. " + error.localizedDescription }
            }
        }
    }

    /// Everything is fetched and checked before the version you're using is touched, and that one is kept.
    /// `safe` says why Orchid can't quit yet, if it can't. Then the new version waits, in place, for another click.
    func install(safe: @escaping @MainActor () async -> String?) {
        guard state == .ready || state == .placed, let found else { return }
        let before = state
        state = .installing
        Task {
            do {
                if let why = await safe() { state = before; if !why.isEmpty { word = why }; return }
                if before == .ready {
                    try await Task.detached { try Self.place(found) }.value
                    // You may have changed something in the meantime.
                    if let why = await safe() { state = .placed; if !why.isEmpty { word = why }; return }
                }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/sh")
                p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
                try p.run()
                NSApp.terminate(nil)
            } catch {
                state = .ready; asking = false
                word = "The update wasn't put in place, so you still have the same Orchid. " + error.localizedDescription
            }
        }
    }

    // MARK: Away from the main thread

    @discardableResult
    nonisolated private static func run(_ tool: String, _ args: [String], to file: URL? = nil) throws -> String {
        let p = Process(), out = Pipe(), wrong = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["GIT_SSH_COMMAND"] = "/usr/bin/ssh -i '\(key.path)' -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes -o UserKnownHostsFile='\"\(hosts.path)\"'"
        env["GIT_TERMINAL_PROMPT"] = "0"
        p.environment = env
        p.standardInput = FileHandle.nullDevice; p.standardError = wrong
        if let file { FileManager.default.createFile(atPath: file.path, contents: nil); p.standardOutput = try FileHandle(forWritingTo: file) } else { p.standardOutput = out }
        try p.run()
        let text = file == nil ? String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : ""
        let trouble = String(decoding: wrong.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw CalendarProblem(trouble.split(separator: "\n").last.map(String.init) ?? "\(tool) didn't work.") }
        return text
    }
    nonisolated private static func git(_ args: String..., to file: URL? = nil) throws -> String { try run("/usr/bin/git", ["-C", folder.path] + args, to: file) }

    /// Nil when there's nothing new since `old`. What's new is fetched right away, so putting it in place is quick.
    nonisolated private static func look(_ old: String) throws -> (commit: String, version: Version)? {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try github.write(to: hosts, atomically: true, encoding: .utf8)
        if !FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) { _ = try git("init", "-q") }
        guard let now = try git("ls-remote", source, "refs/heads/updates").split(whereSeparator: \.isWhitespace).first.map(String.init), now != old else { return nil }
        if (try? git("rev-parse", "FETCH_HEAD").trimmingCharacters(in: .whitespacesAndNewlines)) != now {
            _ = try git("fetch", "-q", "--depth", "1", source, "updates")
        }
        return (now, try JSONDecoder().decode(Version.self, from: Data(git("show", "FETCH_HEAD:version.json").utf8)))
    }

    nonisolated private static func place(_ version: Version) throws {
        let files = FileManager.default, zip = folder.appendingPathComponent("new.zip"), box = folder.appendingPathComponent("new.noindex", isDirectory: true)
        defer { try? files.removeItem(at: zip); try? files.removeItem(at: box) }
        try? files.removeItem(at: box)
        _ = try git("show", "FETCH_HEAD:Orchid.zip", to: zip)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, box.path])
        let mine = Bundle.main.bundleURL
        guard let app = try files.contentsOfDirectory(at: box, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, info["CFBundleVersion"] as? String == String(version.build) else { throw CalendarProblem("What came wasn't the right app.") }
        // The same signature every time, so the Mac goes on trusting Orchid with your calendars and its own keychain items.
        let names = (try? run("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"])) ?? ""
        if let line = names.split(separator: "\n").first(where: { $0.contains("\"Apple Development:") }), let id = line.split(separator: " ").first(where: { $0.count == 40 }) {
            try run("/usr/bin/codesign", ["--force", "--sign", String(id), "--preserve-metadata=entitlements,identifier,flags", app.path])
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        let keep = folder.appendingPathComponent("previous.zip"), making = folder.appendingPathComponent("previous-new.zip")
        try? files.removeItem(at: making)
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", mine.path, making.path])
        try? files.removeItem(at: keep); try files.moveItem(at: making, to: keep)
        _ = try files.replaceItemAt(mine, withItemAt: app)
    }
}
