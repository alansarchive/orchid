import Foundation

/// Calendars straight from Google, for every account that's signed in.
final class GoogleSource: CalendarSource, @unchecked Sendable {
    static let prefix = "google|"
    var onChange: (() -> Void)?
    /// Set when an account couldn't be read, so the person hears about it once.
    var onProblem: ((String) -> Void)?

    private let lock = NSLock()
    private var emails: [String] = []
    private var lists: [CalendarInfo] = []
    /// The last good answer, by calendar, for when Google can't be reached.
    private var last: [String: [CalendarEvent]] = [:]
    /// How each event was when it was loaded, so only what changed is sent back.
    private var known: [String: EventDraft] = [:]

    /// The calendar names from last time, so a start doesn't wait for them.
    private static var cache: URL { Store.folder.appendingPathComponent("google-calendars.json") }

    func use(_ emails: [String]) {
        let saved = GoogleAPI.isFake ? [] : (try? JSONDecoder().decode([CalendarInfo].self, from: Data(contentsOf: Self.cache))) ?? []
        lock.withLock { self.emails = emails; lists = saved.filter { emails.contains($0.account) }; last = [:]; known = [:] }
    }
    var inUse: Bool { lock.withLock { !emails.isEmpty } }
    var names: [CalendarInfo] { lock.withLock { lists } }

    func connect() async -> CalendarAccess { inUse ? .allowed : .denied }

    static func id(_ email: String, _ calendar: String) -> String { prefix + email + "|" + calendar }
    static func split(_ id: String) -> (email: String, calendar: String)? {
        let p = id.split(separator: "|", maxSplits: 2).map(String.init)
        return p.count == 3 && id.hasPrefix(prefix) ? (p[1], p[2]) : nil
    }

    func calendars() async -> [CalendarInfo] {
        let emails = lock.withLock { self.emails }
        var out: [CalendarInfo] = []
        for email in emails {
            do {
                let found = try await GoogleAPI.all(email, GoogleAPI.calendar + "/users/me/calendarList", ["maxResults": "250"], items: "items")
                out += found.compactMap { c in
                    guard let id = c["id"] as? String else { return nil }
                    let role = c["accessRole"] as? String
                    return CalendarInfo(id: Self.id(email, id), title: c["summaryOverride"] as? String ?? c["summary"] as? String ?? id, account: email,
                                        color: c["backgroundColor"] as? String ?? "#7aa7ff", editable: role == "owner" || role == "writer",
                                        alerts: (c["defaultReminders"] as? [[String: Any]])?.filter { $0["method"] as? String == "popup" }.compactMap { $0["minutes"] as? Int })
                }.sorted { ($0.title != email ? 1 : 0, $0.title) < ($1.title != email ? 1 : 0, $1.title) }
            } catch {
                out += lock.withLock { lists.filter { $0.account == email } }
                if !(error is CancellationError), (error as? URLError) == nil { onProblem?(error.localizedDescription) }
            }
        }
        let current = lock.withLock { if self.emails == emails { lists = out }; return self.emails == emails }
        if current, !GoogleAPI.isFake { try? JSONEncoder().encode(out).write(to: Self.cache, options: .atomic) }
        return out
    }

    func defaultCalendar() async -> String? { lock.withLock { lists.first { $0.title == $0.account && $0.editable }?.id ?? lists.first { $0.editable }?.id } }

    func events(days: ClosedRange<Int>) async -> [CalendarEvent] {
        guard inUse else { return [] }
        var cals = names
        let covered = Set(cals.map(\.account)), wanted = lock.withLock { Set(emails) }
        if covered != wanted { cals = await calendars() }
        return await withTaskGroup(of: [CalendarEvent].self) { group in
            for c in cals { group.addTask { await self.events(c, days) } }
            var out: [CalendarEvent] = []
            for await e in group { out += e }
            return out
        }
    }

    private func events(_ c: CalendarInfo, _ days: ClosedRange<Int>) async -> [CalendarEvent] {
        guard let (email, id) = Self.split(c.id) else { return [] }
        let url = GoogleAPI.calendar + "/calendars/\(GoogleAPI.path(id))/events"
        let range = ["timeMin": Self.stamp(Day.date(days.lowerBound)), "timeMax": Self.stamp(Day.date(days.upperBound + 2))]
        do {
            async let one = GoogleAPI.all(email, url, range.merging(["singleEvents": "true", "maxResults": "2500"]) { a, _ in a }, items: "items")
            // The single events don't say how they repeat, so the series are asked for too.
            async let series = GoogleAPI.all(email, url, range.merging(["maxResults": "2500", "fields": "nextPageToken,items(id,recurrence)"]) { a, _ in a }, items: "items")
            let rules = Dictionary(try await series.compactMap { s in (s["id"] as? String).flatMap { id in (s["recurrence"] as? [String]).map { (id, $0) } } }, uniquingKeysWith: { a, _ in a })
            var out: [CalendarEvent] = [], drafts: [String: EventDraft] = [:]
            for e in try await one {
                guard let d = Self.draft(e, calendar: c.id, rules: rules), let key = d.eventID else { continue }
                drafts[key] = d
                let me = (e["attendees"] as? [[String: Any]])?.first { $0["self"] as? Bool == true }
                if me?["responseStatus"] as? String == "declined" { continue }
                let mine = (e["organizer"] as? [String: Any])?["self"] as? Bool ?? true
                let plain = (e["eventType"] as? String ?? "default") == "default"
                out += CalendarEvent.days(d, key: key, calendar: c, repeats: d.series != nil,
                                          editable: c.editable && plain && (mine || e["guestsCanModify"] as? Bool == true))
            }
            lock.withLock { last[c.id] = out; known.merge(drafts) { _, new in new } }
            return out
        } catch { return lock.withLock { last[c.id] ?? [] }.filter { days.contains($0.day) } }
    }

    // MARK: Changing

    func save(_ draft: EventDraft, scope: RepeatScope) async throws -> String {
        guard let (email, calendar) = Self.split(draft.calendarID) else { throw CalendarProblem("That calendar isn't in Google.") }
        let events = GoogleAPI.calendar + "/calendars/\(GoogleAPI.path(calendar))/events"
        let send = ["sendUpdates": draft.notify ? "all" : "none", "conferenceDataVersion": "1"]
        guard let id = draft.eventID else {
            var body = Self.body(draft, was: nil)
            if let r = Self.recurrence(draft.repeats) { body["recurrence"] = r }
            return learn(try await GoogleAPI.call(email, events, send, method: "POST", body: body), draft) ?? ""
        }
        guard let was = lock.withLock({ known[id] }) else { throw CalendarProblem("That event isn't on the calendar anymore.") }
        if was.calendarID != draft.calendarID {
            guard let from = Self.split(was.calendarID), from.email == email else { throw CalendarProblem("Orchid can't move an event to another account yet.") }
            guard was.series == nil else { throw CalendarProblem("Orchid can't move a repeating event to another calendar yet.") }
            _ = try await GoogleAPI.call(email, GoogleAPI.calendar + "/calendars/\(GoogleAPI.path(from.calendar))/events/\(GoogleAPI.path(id))/move",
                                         ["destination": calendar, "sendUpdates": send["sendUpdates"]!], method: "POST")
        }
        guard let series = was.series, scope != .this else {
            var body = Self.body(draft, was: was)
            if was.series == nil, draft.repeats != was.repeats, let r = Self.recurrence(draft.repeats) { body["recurrence"] = r; Self.times(draft, into: &body) }
            guard !body.isEmpty else { return id }
            return learn(try await GoogleAPI.call(email, events + "/" + GoogleAPI.path(id), send, method: "PATCH", body: body), draft) ?? id
        }

        let first = try await GoogleAPI.call(email, events + "/" + GoogleAPI.path(series))
        guard let begins = Self.moment(first["start"]), let ends = Self.moment(first["end"]) else { throw CalendarProblem("Google didn't send that series back.") }
        let old = first["recurrence"] as? [String] ?? []
        let rule = draft.repeats == was.repeats ? old : Self.recurrence(draft.repeats) ?? []
        if scope == .all || abs(begins.date.timeIntervalSince(was.originalStart ?? was.start)) < 60 {
            var body = Self.body(draft, was: was)
            if draft.start != was.start || draft.end != was.end || draft.allDay != was.allDay {
                // The whole series moves by as much as this one repeat did.
                var moved = draft
                moved.start = begins.date.addingTimeInterval(draft.start.timeIntervalSince(was.start))
                moved.end = moved.start.addingTimeInterval(draft.end.timeIntervalSince(draft.start))
                Self.times(moved, into: &body)
            }
            _ = ends
            if draft.repeats != was.repeats { body["recurrence"] = rule }
            _ = try await GoogleAPI.call(email, events + "/" + GoogleAPI.path(series), send, method: "PATCH", body: body)
            return series
        }

        // This and later: a new series from here on, and the old one stops just before.
        guard !old.contains(where: { $0.contains("COUNT=") }) else { throw CalendarProblem("This series repeats a set number of times, and Orchid can't split those yet. Change just this one, or all of them.") }
        var body = Self.body(draft, was: nil)
        body["recurrence"] = rule.filter { !$0.hasPrefix("EXDATE") }
        let made = try await GoogleAPI.call(email, events, send, method: "POST", body: body)["id"] as? String ?? ""
        do { _ = try await GoogleAPI.call(email, events + "/" + GoogleAPI.path(series), send, method: "PATCH", body: ["recurrence": Self.stop(old, before: was.originalStart ?? was.start, allDay: was.allDay)]) }
        catch {
            _ = try? await GoogleAPI.call(email, events + "/" + GoogleAPI.path(made), ["sendUpdates": send["sendUpdates"]!], method: "DELETE")
            throw error
        }
        return made
    }

    /// Remembers an event as Google saved it, so an undo right after knows what to put back.
    private func learn(_ e: [String: Any], _ sent: EventDraft) -> String? {
        guard var d = Self.draft(e, calendar: sent.calendarID, rules: [:]), let id = d.eventID else { return e["id"] as? String }
        d.repeats = sent.repeats
        lock.withLock { known[id] = d }
        return id
    }

    func delete(_ draft: EventDraft, scope: RepeatScope) async throws {
        guard let id = draft.eventID, let (email, calendar) = Self.split(draft.calendarID) else { return }
        let events = GoogleAPI.calendar + "/calendars/\(GoogleAPI.path(calendar))/events/", send = ["sendUpdates": draft.notify ? "all" : "none"]
        guard let series = draft.series, scope != .this else { _ = try await GoogleAPI.call(email, events + GoogleAPI.path(id), send, method: "DELETE"); return }
        if scope == .following {
            let first = try await GoogleAPI.call(email, events + GoogleAPI.path(series)), from = draft.originalStart ?? draft.start
            if let begins = Self.moment(first["start"])?.date, begins < from.addingTimeInterval(-60) {
                let old = first["recurrence"] as? [String] ?? []
                guard !old.contains(where: { $0.contains("COUNT=") }) else { throw CalendarProblem("This series repeats a set number of times, and Orchid can't split those yet.") }
                _ = try await GoogleAPI.call(email, events + GoogleAPI.path(series), send, method: "PATCH", body: ["recurrence": Self.stop(old, before: from, allDay: draft.allDay)])
                return
            }
        }
        _ = try await GoogleAPI.call(email, events + GoogleAPI.path(series), send, method: "DELETE")
    }

    // MARK: Google's shapes

    static func stamp(_ d: Date) -> String { d.formatted(.iso8601) }
    private static func dayText(_ d: Date) -> String {
        let c = Day.calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static func moment(_ any: Any?) -> (date: Date, allDay: Bool)? {
        guard let o = any as? [String: Any] else { return nil }
        if let s = o["dateTime"] as? String {
            let d = (try? Date(s, strategy: .iso8601)) ?? (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            return d.map { ($0, false) }
        }
        let p = (o["date"] as? String ?? "").split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Day.calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return nil }
        return (d, true)
    }

    static func draft(_ e: [String: Any], calendar: String, rules: [String: [String]]) -> EventDraft? {
        guard let id = e["id"] as? String, e["status"] as? String != "cancelled", let start = moment(e["start"]), let end = moment(e["end"]) else { return nil }
        var d = EventDraft(eventID: id, originalStart: moment(e["originalStartTime"])?.date ?? start.date, title: e["summary"] as? String ?? "", calendarID: calendar, start: start.date,
                           // Google's all-day events end the morning after; Orchid shows their last day.
                           end: start.allDay ? max(start.date, Day.calendar.date(byAdding: .day, value: -1, to: end.date)!) : end.date,
                           allDay: start.allDay, location: e["location"] as? String ?? "", notes: plain(e["description"] as? String ?? ""))
        d.series = e["recurringEventId"] as? String
        d.repeats = d.series.map { rules[$0].map(repeats) ?? .custom } ?? .never
        // Zoom and others put theirs with the conference, not in hangoutLink.
        let ways = (e["conferenceData"] as? [String: Any])?["entryPoints"] as? [[String: Any]] ?? []
        d.meet = e["hangoutLink"] as? String ?? ways.first { $0["entryPointType"] as? String == "video" }?["uri"] as? String ?? ""
        if d.call == nil { d.linked = CallLink.find(e["description"] as? String ?? "")?.url.absoluteString ?? "" }
        d.busy = e["transparency"] as? String != "transparent"
        switch e["visibility"] as? String { case "public": d.visibility = .open; case "private", "confidential": d.visibility = .closed; default: break }
        if let r = e["reminders"] as? [String: Any], r["useDefault"] as? Bool != true {
            let all = r["overrides"] as? [[String: Any]] ?? []
            func times(_ way: String) -> [Int] { all.filter { $0["method"] as? String == way }.compactMap { $0["minutes"] as? Int }.sorted() }
            d.alerts = times("popup"); d.mailAlerts = times("email")
        }
        if let z = (e["start"] as? [String: Any])?["timeZone"] as? String, z != TimeZone.current.identifier, TimeZone(identifier: z) != nil { d.zone = z }
        d.guests = (e["attendees"] as? [[String: Any]] ?? []).compactMap { a in
            guard let mail = a["email"] as? String, a["resource"] as? Bool != true else { return nil }
            return Guest(name: a["displayName"] as? String ?? mail, email: mail, answer: a["responseStatus"] as? String ?? "needsAction",
                         optional: a["optional"] as? Bool ?? false, me: a["self"] as? Bool ?? false)
        }
        return d
    }

    private static func plain(_ html: String) -> String {
        guard html.contains("<") || html.contains("&") else { return html }
        var s = html.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</li>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] { s = s.replacingOccurrences(of: a, with: b) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func times(_ d: EventDraft, into body: inout [String: Any]) {
        if d.allDay {
            let after = Day.calendar.date(byAdding: .day, value: 1, to: max(d.start, d.end))!
            body["start"] = ["date": dayText(d.start), "dateTime": NSNull(), "timeZone": NSNull()] as [String: Any]
            body["end"] = ["date": dayText(after), "dateTime": NSNull(), "timeZone": NSNull()] as [String: Any]
        } else {
            let zone = d.savedZone
            body["start"] = ["dateTime": stamp(d.start), "timeZone": zone, "date": NSNull()] as [String: Any]
            body["end"] = ["dateTime": stamp(d.end), "timeZone": zone, "date": NSNull()] as [String: Any]
        }
    }

    /// Only what's different from how it was, so nothing Orchid doesn't show is touched.
    private static func body(_ d: EventDraft, was: EventDraft?) -> [String: Any] {
        var b: [String: Any] = [:]
        if was?.title != d.title { b["summary"] = d.title }
        if was == nil ? !d.location.isEmpty : was!.location != d.location { b["location"] = d.location }
        var notes = d.url.isEmpty ? d.notes : [d.notes, d.url].filter { !$0.isEmpty }.joined(separator: "\n")
        if was == nil ? !notes.isEmpty : was!.notes != notes {
            // The notes go back as plain words, so a call's address that was behind one of them is written out.
            if !d.linked.isEmpty, !notes.contains(d.linked) { notes += (notes.isEmpty ? "" : "\n") + d.linked }
            b["description"] = notes
        }
        if was == nil || was!.start != d.start || was!.end != d.end || was!.allDay != d.allDay || was!.savedZone != d.savedZone { times(d, into: &b) }
        if was == nil ? !d.guests.isEmpty : was!.guests != d.guests {
            b["attendees"] = d.guests.map { g -> [String: Any] in
                var a: [String: Any] = ["email": g.email, "responseStatus": g.answer]
                if g.optional { a["optional"] = true }
                if g.name != g.email { a["displayName"] = g.name }
                return a
            }
        }
        if was == nil ? !d.busy : was!.busy != d.busy { b["transparency"] = d.busy ? "opaque" : "transparent" }
        if was == nil ? d.visibility != .usual : was!.visibility != d.visibility { b["visibility"] = d.visibility.rawValue }
        if was == nil ? d.alerts != nil : was!.alerts != d.alerts {
            if let mine = d.alerts {
                var all: [[String: Any]] = mine.map { ["method": "popup", "minutes": $0] }
                all += d.mailAlerts.map { ["method": "email", "minutes": $0] }
                // Google takes five at most.
                b["reminders"] = ["useDefault": false, "overrides": Array(all.prefix(5))] as [String: Any]
            } else { b["reminders"] = ["useDefault": true] }
        }
        // An event that's put back, or a series that's split, gets a Meet of its own.
        let again = was == nil && CallLink.find(d.meet)?.kind == .meet
        if let was, !was.meet.isEmpty, d.meet.isEmpty, !d.addMeet { b["conferenceData"] = NSNull() }
        if (d.addMeet && d.meet.isEmpty) || again { b["conferenceData"] = ["createRequest": ["requestId": UUID().uuidString, "conferenceSolutionKey": ["type": "hangoutsMeet"]]] }
        return b
    }

    private static func recurrence(_ r: Repeat) -> [String]? {
        switch r {
        case .never, .custom: return nil
        case .daily: return ["RRULE:FREQ=DAILY"]
        case .weekdays: return ["RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"]
        case .weekly: return ["RRULE:FREQ=WEEKLY"]
        case .biweekly: return ["RRULE:FREQ=WEEKLY;INTERVAL=2"]
        case .monthly: return ["RRULE:FREQ=MONTHLY"]
        case .yearly: return ["RRULE:FREQ=YEARLY"]
        }
    }

    private static func repeats(_ lines: [String]) -> Repeat {
        let rules = lines.filter { $0.hasPrefix("RRULE:") }
        guard rules.count == 1 else { return .custom }
        var p: [String: String] = [:]
        for part in rules[0].dropFirst(6).split(separator: ";") { let kv = part.split(separator: "=", maxSplits: 1); if kv.count == 2 { p[String(kv[0])] = String(kv[1]) } }
        guard p["UNTIL"] == nil, p["COUNT"] == nil else { return .custom }
        let days = Set((p["BYDAY"] ?? "").split(separator: ",").map(String.init)), extra = Set(p.keys).subtracting(["FREQ", "INTERVAL", "BYDAY", "WKST"])
        guard extra.isEmpty else { return .custom }
        switch (p["FREQ"], p["INTERVAL"] ?? "1") {
        case ("DAILY", "1"): return days.isEmpty ? .daily : .custom
        case ("WEEKLY", "1"): return days.count <= 1 ? .weekly : days == ["MO", "TU", "WE", "TH", "FR"] ? .weekdays : .custom
        case ("WEEKLY", "2"): return days.count <= 1 ? .biweekly : .custom
        case ("MONTHLY", "1"): return days.isEmpty ? .monthly : .custom
        case ("YEARLY", "1"): return days.isEmpty ? .yearly : .custom
        default: return .custom
        }
    }

    /// The same rule, ending just before `date`.
    private static func stop(_ lines: [String], before date: Date, allDay: Bool) -> [String] {
        let until: String
        if allDay { until = dayText(Day.calendar.date(byAdding: .day, value: -1, to: date)!).replacingOccurrences(of: "-", with: "") }
        else { until = stamp(date.addingTimeInterval(-1)).replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "") }
        return lines.map { line in
            guard line.hasPrefix("RRULE:") else { return line }
            return line.split(separator: ";").filter { !$0.hasPrefix("UNTIL=") }.joined(separator: ";") + ";UNTIL=\(until)"
        }
    }
}

/// The Mac's calendars and Google's, side by side.
final class AllCalendars: CalendarSource, @unchecked Sendable {
    let mac: CalendarSource?
    let google: GoogleSource
    var onChange: (() -> Void)? { didSet { mac?.onChange = onChange } }

    init(mac: CalendarSource?, google: GoogleSource) { self.mac = mac; self.google = google }

    func connect() async -> CalendarAccess {
        let a = await mac?.connect() ?? .allowed
        return google.inUse ? .allowed : a
    }

    func calendars() async -> [CalendarInfo] {
        async let g = google.calendars()
        let m = await mac?.calendars() ?? [], from = await g
        let same = Self.twice(m, from)
        return from + m.filter { !same.contains($0.id) }
    }

    /// Mac calendars that are also here through Google. They'd show every event twice.
    private static func twice(_ m: [CalendarInfo], _ from: [CalendarInfo]) -> Set<String> {
        Set(m.filter { c in c.account != "iCloud" && from.contains { $0.account == c.account || ($0.title == c.title && c.title.contains("@")) || ($0.title == c.title && c.account == "Google") } }.map(\.id))
    }

    /// Only what's on this Mac, without waiting for Google.
    func quick(days: ClosedRange<Int>) async -> [CalendarEvent] {
        let same = Self.twice(await mac?.calendars() ?? [], google.names)
        return await (mac?.events(days: days) ?? []).filter { !same.contains($0.calendarID) }
    }

    func events(days: ClosedRange<Int>) async -> [CalendarEvent] {
        async let g = google.events(days: days)
        let m = await mac?.events(days: days) ?? [], from = await g
        let same = Self.twice(await mac?.calendars() ?? [], google.names)
        return from + m.filter { !same.contains($0.calendarID) }
    }

    func defaultCalendar() async -> String? {
        if let id = await google.defaultCalendar() { return id }
        return await mac?.defaultCalendar()
    }

    private func source(_ d: EventDraft) throws -> CalendarSource {
        let inGoogle = d.calendarID.hasPrefix(GoogleSource.prefix)
        if let from = d.cameFrom, from.hasPrefix(GoogleSource.prefix) != inGoogle { throw CalendarProblem("Orchid can't move an event between this Mac's calendars and Google yet.") }
        guard let s = inGoogle ? google : mac else { throw CalendarProblem("That calendar isn't there anymore.") }
        return s
    }
    func save(_ draft: EventDraft, scope: RepeatScope) async throws -> String { try await source(draft).save(draft, scope: scope) }
    func delete(_ draft: EventDraft, scope: RepeatScope) async throws { try await source(draft).delete(draft, scope: scope) }
}
