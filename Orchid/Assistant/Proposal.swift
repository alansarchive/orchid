import Foundation

/// One change Orion has drafted. It stays see-through until you say yes, and only Orchid itself can make it real.
struct Proposal: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case addEvent, changeEvent, removeEvent, addTask, changeTask, dropTask, tickTask
        var isEvent: Bool { self == .addEvent || self == .changeEvent || self == .removeEvent }
    }
    enum State: String, Codable { case waiting, doing, done, no, failed, undone }
    enum Outcome { case done(note: String?), waiting, failed(String) }

    var id = UUID(), kind: Kind, state = State.waiting, note: String? = nil
    var title: String

    /// The event or task it's about, and how that was when this was drafted. If it's different by the time you say yes, nothing is changed.
    var target: String?, original: Date?
    var wasTitle: String?, wasStart: Date?, wasEnd: Date?, wasAllDay: Bool?
    var wasDay: Int?, wasAt: Int?, wasDue: Int?, wasMinutes: Int?

    // An event. Only what changes is filled in.
    /// The calendar an event is on now.
    var home: String?
    var calendar: String?, start: Date?, end: Date?, allDay: Bool?, place: String?, notes: String?, guests: [String]?, meet: Bool?, repeats: String?, scope: String?
    /// People who are on it already, so it's clear who a change would reach.
    var others: Int?

    // A task.
    var area: String?, minutes: Int?, day: Int?, at: Int?, due: Int?

    var reach: RepeatScope { scope == "all" ? .all : scope == "following" ? .following : .this }

    /// The event as it will be.
    func applied(to old: EventDraft?) -> EventDraft? {
        var d: EventDraft
        if let old { d = old } else {
            guard let start, let end, let calendar else { return nil }
            d = EventDraft(calendarID: calendar, start: start, end: end)
        }
        if old == nil || wasTitle != title { d.title = title }
        if let calendar { d.calendarID = calendar }
        if let start { d.start = start }
        if let end { d.end = end }
        if let allDay { d.allDay = allDay }
        if let place { d.location = place }
        if let notes { d.notes = notes }
        if let meet, meet, d.meet.isEmpty { d.addMeet = true }
        if let r = repeats.flatMap(Repeat.init(rawValue:)) { d.repeats = r }
        for g in guests ?? [] where !d.guests.contains(where: { $0.email.lowercased() == g.lowercased() }) { d.guests.append(Guest(name: g, email: g)) }
        return d
    }
    /// Whether it's still the event this was drafted for.
    func matches(_ e: EventDraft) -> Bool { e.title == wasTitle && e.start == wasStart && e.end == wasEnd }
    func matches(_ t: OrchidTask) -> Bool { t.day == wasDay && t.start == wasAt && t.due == wasDue && t.minutes == (wasMinutes ?? 0) }

    /// Where it shows on the calendar while it waits.
    func ghost(_ day: Int, color: String) -> Block? {
        func block(_ a: Int, _ b: Int) -> Block? {
            guard b > a else { return nil }
            var g = Block(id: "ghost-\(id.uuidString)", kind: .draft, title: title, color: color, day: day, start: a, end: min(GridMetrics.end, b))
            g.mark = .coming
            return g
        }
        switch kind {
        case .addEvent, .changeEvent:
            guard let start = start ?? wasStart, let end = end ?? wasEnd, !(allDay ?? wasAllDay ?? false), start != wasStart || end != wasEnd else { return nil }
            let at = Day.split(start)
            guard at.day == day else { return nil }
            return block(at.minute, at.minute + max(15, Int(end.timeIntervalSince(start) / 60)))
        case .addTask, .changeTask:
            guard self.day ?? wasDay == day, let at = at ?? (self.day == nil ? wasAt : nil), self.day != wasDay || at != wasAt || minutes != nil else { return nil }
            let long = minutes ?? wasMinutes ?? 0
            return block(at, at + max(15, long == 0 ? 30 : long))
        default: return nil
        }
    }
    /// Whether the block that's there now is on its way out.
    func takes(_ b: Block) -> Bool {
        guard kind == .removeEvent || kind == .dropTask || shownDay.flatMap({ ghost($0, color: "") }) != nil else { return false }
        if let e = b.event { return e.details.eventID == target && e.details.start == wasStart }
        return b.task?.key == target && target != nil
    }

    // MARK: In words

    private static let days: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE, MMM d"; return f }()
    static func name(_ day: Int) -> String { days.string(from: Day.date(day)) }
    static func when(_ a: Date, _ b: Date, allDay: Bool) -> String {
        if allDay { let x = Day.index(calendarDay: a), y = Day.index(calendarDay: b); return name(x) + (y > x ? " to " + name(y) : "") + " · all day" }
        let at = Day.split(a), stop = at.minute + Int(b.timeIntervalSince(a) / 60)
        // The date as you'd say it, also after midnight.
        return name(Day.index(calendarDay: a)) + " · " + Clock.range(at.minute, stop) + (stop - at.minute >= 1440 ? " (\(Clock.length(stop - at.minute)))" : "")
    }
    static func when(day: Int?, at: Int?, minutes: Int) -> String {
        let when = day.map(name) ?? "No day"
        guard let at else { return minutes > 0 ? when + " · " + Clock.length(minutes) : when }
        return when + " · " + (minutes > 0 ? Clock.range(at, at + minutes) : Clock.short(at))
    }
    /// What it does, in a word or two.
    var does: String {
        switch (kind, state) {
        case (.addEvent, .done): "Added"
        case (.addEvent, _): "New event"
        case (.changeEvent, .done), (.changeTask, .done): "Changed"
        case (.changeEvent, _): start != nil && start != wasStart ? "Move" : "Change"
        case (.removeEvent, .done): "Deleted"
        case (.removeEvent, _): "Delete"
        case (.addTask, .done): "Added"
        case (.addTask, _): "New task"
        case (.changeTask, _): "Change task"
        case (.dropTask, .done): "Dropped"
        case (.dropTask, _): "Drop task"
        case (.tickTask, _): "Ticked"
        }
    }
    /// How it will be, then how it was.
    var now: String? {
        switch kind {
        case .addEvent, .changeEvent:
            guard start != nil || end != nil || allDay != nil, let a = start ?? wasStart, let b = end ?? wasEnd else { return wasStart.flatMap { a in wasEnd.map { Self.when(a, $0, allDay: wasAllDay == true) } } }
            return Self.when(a, b, allDay: allDay ?? wasAllDay ?? false)
        case .removeEvent: return wasStart.flatMap { a in wasEnd.map { Self.when(a, $0, allDay: wasAllDay == true) } }
        case .addTask: return Self.when(day: day, at: at, minutes: minutes ?? 0)
        case .changeTask: return Self.when(day: day ?? wasDay, at: at ?? (day == nil ? wasAt : nil), minutes: minutes ?? wasMinutes ?? 0)
        case .dropTask, .tickTask: return nil
        }
    }
    var before: String? {
        switch kind {
        case .changeEvent:
            guard start != nil || end != nil || allDay != nil, let a = wasStart, let b = wasEnd else { return nil }
            return Self.when(a, b, allDay: wasAllDay == true)
        case .changeTask:
            let w = Self.when(day: wasDay, at: wasAt, minutes: wasMinutes ?? 0)
            return w == now ? nil : w
        default: return nil
        }
    }
    /// Everything else it sets, a line each, so nothing is hidden behind the yes.
    var more: [String] {
        var out: [String] = []
        if let wasTitle, wasTitle != title { out.append("Was called \(wasTitle)") }
        if let due { out.append("Due \(Self.name(due))") }
        if let r = repeats { out.append(r) }
        if let place { out.append(place.isEmpty ? "Takes the place away" : "At \(place)") }
        if meet == true { out.append("With a Google Meet link") }
        if let g = guests, !g.isEmpty { out.append("Invites \(g.joined(separator: ", "))") }
        if let n = others, n > 0 { out.append(n == 1 ? "1 other person is on it" : "\(n) other people are on it") }
        if let notes { out.append(notes.isEmpty ? "Takes the notes away" : "Notes: \(notes)") }
        if scope == "all" { out.append("Every repeat") } else if scope == "following" { out.append("This one and later ones") } else if scope == "this" { out.append("Only this one") }
        return out
    }
    /// One line for Orion, so it can check its own work.
    var line: String { "\(does): \(title)" + (now.map { ", \($0)" } ?? "") + (before.map { " (was \($0))" } ?? "") + (more.isEmpty ? "" : ". " + more.joined(separator: ". ")) }
    /// The day to show for it.
    var shownDay: Int? { (start ?? wasStart).map { allDay ?? wasAllDay ?? false ? Day.index(calendarDay: $0) : Day.split($0).day } ?? day ?? wasDay }
}
