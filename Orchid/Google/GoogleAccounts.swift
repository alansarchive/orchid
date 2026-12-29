import AppKit
import CryptoKit
import Network
import Observation
import Security

/// The Google accounts signed in to Orchid. Sign-in happens in the browser; Orchid only ever holds a token, in the Mac's keychain.
@MainActor @Observable
final class GoogleAccounts {
    private(set) var emails: [String]
    private(set) var signingIn = false
    var problem: String?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var attempt: SignIn?

    init() {
        emails = GoogleAPI.isFake ? ["me@example.com"] : DemoCalendarSource.isOn ? [] : UserDefaults.standard.stringArray(forKey: "googleAccounts") ?? []
    }

    var ready: Bool { GoogleClient.load() != nil }

    /// Takes the client file downloaded from Google Cloud and keeps a copy with Orchid's data.
    func useClientFile(_ url: URL) {
        do {
            let bytes = try Data(contentsOf: url)
            guard GoogleClient.read(bytes) != nil else { problem = "That isn't a Desktop app client file from Google Cloud."; return }
            try bytes.write(to: GoogleClient.file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: GoogleClient.file.path)
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    func add() {
        guard let client = GoogleClient.load(), !signingIn else { return }
        signingIn = true; problem = nil
        let attempt = SignIn(client: client)
        self.attempt = attempt
        Task {
            defer { signingIn = false; self.attempt = nil }
            do {
                let (email, refresh) = try await attempt.run()
                try Keychain.save(refresh, for: email)
                await GoogleTokens.shared.forget(email)
                if !emails.contains(email) { emails.append(email) }
                UserDefaults.standard.set(emails, forKey: "googleAccounts")
                NSApp.activate()
                onChange?()
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    func cancel() { attempt?.cancel() }

    /// Signs out here. The account and its calendars aren't changed.
    func remove(_ email: String) {
        Keychain.delete(email)
        Task { await GoogleTokens.shared.forget(email) }
        emails.removeAll { $0 == email }
        UserDefaults.standard.set(emails, forKey: "googleAccounts")
        onChange?()
    }
}

struct GoogleClient {
    var id: String
    var secret: String
    static var file: URL { Store.folder.appendingPathComponent("google-client.json") }
    static func load() -> GoogleClient? { (try? Data(contentsOf: file)).flatMap(read) }
    static func read(_ data: Data) -> GoogleClient? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let d = o["installed"] as? [String: Any],
              let id = d["client_id"] as? String, let secret = d["client_secret"] as? String else { return nil }
        return GoogleClient(id: id, secret: secret)
    }
}

/// One trip through Google's sign-in page and back to this Mac.
private final class SignIn: @unchecked Sendable {
    static let scopes = ["openid", "email",
                         "https://www.googleapis.com/auth/calendar.events", "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
                         "https://www.googleapis.com/auth/contacts.readonly", "https://www.googleapis.com/auth/contacts.other.readonly",
                         // Only who a mail is from and its headers, never what it says.
                         "https://www.googleapis.com/auth/gmail.metadata"]
    private let client: GoogleClient
    private let queue = DispatchQueue(label: "orchid.signin")
    private let verifier = SignIn.random(), state = SignIn.random()
    private var listener: NWListener?
    private var done: CheckedContinuation<String, Error>?

    init(client: GoogleClient) { self.client = client }

    private static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return web(Data(bytes))
    }
    private static func web(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Result<String, Error>) {
        queue.async { [self] in
            done?.resume(with: result); done = nil
            // Leaves a moment for the "you can close this" page to reach the browser.
            queue.asyncAfter(deadline: .now() + 1) { [self] in listener?.cancel(); listener = nil }
        }
    }

    func run() async throws -> (email: String, refresh: String) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let code = try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
            queue.async { [self] in
                done = c
                self.listener = listener
                listener.newConnectionHandler = { [self] in answer($0) }
                listener.stateUpdateHandler = { [self] s in
                    switch s {
                    case .ready: if let port = listener.port { open(port.rawValue) }
                    case .failed(let e): finish(.failure(e))
                    default: break
                    }
                }
                listener.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 600) { [weak self] in self?.finish(.failure(CalendarProblem("The Google sign-in wasn't finished."))) }
            }
        }
        let reply = try await GoogleTokens.post(["code": code, "client_id": client.id, "client_secret": client.secret, "code_verifier": verifier,
                                                 "redirect_uri": redirect, "grant_type": "authorization_code"])
        guard let refresh = reply["refresh_token"] as? String, let access = reply["access_token"] as? String else { throw CalendarProblem("Google didn't finish the sign-in. Try again.") }
        let granted = (reply["scope"] as? String) ?? ""
        guard granted.contains("calendar.events"), granted.contains("calendarlist") else { throw CalendarProblem("Orchid needs the calendar boxes ticked on Google's page. Try again and leave them on.") }
        let me = try await GoogleAPI.json(URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!), token: access)
        guard let email = me["email"] as? String else { throw CalendarProblem("Google didn't say which account this is.") }
        return (email, refresh)
    }

    private var redirect = ""

    private func open(_ port: UInt16) {
        redirect = "http://127.0.0.1:\(port)"
        var u = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        u.queryItems = ["client_id": client.id, "redirect_uri": redirect, "response_type": "code", "scope": Self.scopes.joined(separator: " "), "state": state,
                        "code_challenge": Self.web(Data(SHA256.hash(data: Data(verifier.utf8)))), "code_challenge_method": "S256",
                        "access_type": "offline", "prompt": "consent select_account"].map { URLQueryItem(name: $0, value: $1) }
        let url = u.url!
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
    }

    private func answer(_ link: NWConnection) {
        link.start(queue: queue)
        link.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] data, _, _, _ in
            let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: "\r\n").first?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let items = URLComponents(string: "http://127.0.0.1" + path)?.queryItems ?? []
            func value(_ n: String) -> String? { items.first { $0.name == n }?.value }
            // Anything without our own state didn't come from the page Orchid opened.
            guard value("state") == state else { reply(link, "404 Not Found", "Nothing here."); return }
            if let code = value("code") {
                reply(link, "200 OK", "You're signed in. You can close this page and go back to Orchid.")
                finish(.success(code))
            } else {
                reply(link, "200 OK", "The sign-in was cancelled. You can close this page.")
                finish(.failure(CancellationError()))
            }
        }
    }

    private func reply(_ link: NWConnection, _ status: String, _ text: String) {
        let page = "<!doctype html><meta charset=utf-8><title>Orchid</title><body style=\"font:18px -apple-system;background:#0d2a45;color:#fff;display:grid;place-items:center;height:90vh\">\(text)"
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n"
        link.send(content: Data((head + page).utf8), completion: .contentProcessed { _ in link.cancel() })
    }
}

/// Short-lived access tokens, renewed when needed.
actor GoogleTokens {
    static let shared = GoogleTokens()
    private var live: [String: (token: String, until: Date)] = [:]

    func forget(_ email: String) { live[email] = nil }

    func token(_ email: String) async throws -> String {
        if GoogleAPI.isFake { return "fake" }
        if let t = live[email], t.until > Date() { return t.token }
        guard let client = GoogleClient.load(), let refresh = Keychain.read(email) else { throw CalendarProblem("Sign in to \(email) again in Settings.") }
        let r = try await Self.post(["client_id": client.id, "client_secret": client.secret, "refresh_token": refresh, "grant_type": "refresh_token"])
        guard let t = r["access_token"] as? String else { throw CalendarProblem("Sign in to \(email) again in Settings.") }
        live[email] = (t, Date().addingTimeInterval((r["expires_in"] as? Double ?? 3600) - 120))
        return t
    }

    static func post(_ form: [String: String]) async throws -> [String: Any] {
        var q = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        q.httpMethod = "POST"
        q.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let plain = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: "\u{0}"..."\u{7f}")).union(CharacterSet(charactersIn: "-._~"))
        q.httpBody = Data(form.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: plain)!)" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: q)
        let o = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            if o["error"] as? String == "invalid_grant" { throw CalendarProblem("A Google sign-in has run out. Sign in again in Settings, then Accounts.") }
            throw CalendarProblem("Google refused the sign-in: \(o["error_description"] as? String ?? "no reason given").")
        }
        return o
    }
}

enum Keychain {
    private static func query(_ email: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: (Bundle.main.bundleIdentifier ?? "orchid") + ".google", kSecAttrAccount: email]
    }
    static func save(_ text: String, for email: String) throws {
        delete(email)
        var q = query(email)
        q[kSecValueData] = Data(text.utf8)
        q[kSecAttrLabel] = "Orchid: \(email)"
        let s = SecItemAdd(q as CFDictionary, nil)
        guard s == errSecSuccess else { throw CalendarProblem("The Mac's keychain didn't save the sign-in (\(s)).") }
    }
    static func read(_ email: String) -> String? {
        var q = query(email); q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    static func delete(_ email: String) { SecItemDelete(query(email) as CFDictionary) }
}
