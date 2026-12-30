import Foundation

/// Days are counted from a fixed Monday, so a day is just an Int everywhere in the app.
/// Orchid's day runs from 4 AM to 4 AM: a late night belongs to the day it started.
enum Day {
    static let startHour = 4
    static let count = 3653
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .autoupdatingCurrent
        return c
    }()
    static var base: Date { calendar.date(from: DateComponents(year: 2022, month: 1, day: 3))! }

    static func index(calendarDay date: Date) -> Int {
        calendar.dateComponents([.day], from: base, to: calendar.startOfDay(for: date)).day ?? 0
    }
    static func date(_ index: Int) -> Date { calendar.date(byAdding: .day, value: index, to: base)! }
    static func weekday(_ index: Int) -> Int { ((index % 7) + 7) % 7 } // 0 = Monday
    static func monday(_ index: Int) -> Int { index - weekday(index) }

    /// The day `date` belongs to, and minutes since that day's midnight (24:30 is 1470).
    static func split(_ date: Date) -> (day: Int, minute: Int) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        let day = index(calendarDay: date)
        return minute < startHour * 60 ? (day - 1, minute + 1440) : (day, minute)
    }
    /// The moment `minute` minutes into `day`, by the clock on the wall.
    static func moment(_ day: Int, _ minute: Int) -> Date {
        let d = date(day + minute / 1440)
        return calendar.date(bySettingHour: (minute % 1440) / 60, minute: minute % 60, second: 0, of: d) ?? d.addingTimeInterval(Double(minute % 1440) * 60)
    }
    static var today: Int { split(Date()).day }
    static var nowMinute: Int { fixed ?? split(Date()).minute }
    /// Tests that drag on empty time need the week to open at the same place whatever the hour.
    private static let fixed: Int? = DemoCalendarSource.isOn ? UserDefaults.standard.object(forKey: "clock").flatMap { Int("\($0)") } : nil
}

enum Clock {
    static var uses24: Bool { UserDefaults.standard.object(forKey: "uses24") as? Bool ?? true }

    static func short(_ minute: Int) -> String {
        let h = (minute / 60) % 24, m = minute % 60
        if uses24 { return String(format: "%02d:%02d", h, m) }
        let h12 = h % 12 == 0 ? 12 : h % 12
        return (m == 0 ? "\(h12)" : String(format: "%d:%02d", h12, m)) + (h < 12 ? " AM" : " PM")
    }
    /// 45 minutes, 1 hour, 2 days.
    static func span(_ m: Int) -> String {
        func n(_ v: Int, _ s: String) -> String { v == 1 ? "1 " + s : "\(v) " + s + "s" }
        if m >= 10_080, m % 10_080 == 0 { return n(m / 10_080, "week") }
        if m >= 1440, m % 1440 == 0 { return n(m / 1440, "day") }
        return m >= 60 && m % 60 == 0 ? n(m / 60, "hour") : m > 60 ? length(m) : n(m, "minute")
    }
    static func range(_ a: Int, _ b: Int) -> String { short(a) + "–" + short(b) }
    static func length(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m)m" : m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
    /// A length as you'd write it: 45, 45 min, 1h, 1h 30, 1:30, 1.5h or 1.5. Nothing if it isn't one.
    static func minutes(_ text: String) -> Int? {
        let t = text.lowercased().replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces), hour = "(?:h|hr|hrs|hours?)", min = "(?:m|min|mins|minutes?)"
        func parts(_ p: String) -> [Double]? {
            guard let r = try? NSRegularExpression(pattern: "^" + p + "$"), let f = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
            return (1..<f.numberOfRanges).map { Range(f.range(at: $0), in: t).flatMap { Double(t[$0]) } ?? 0 }
        }
        let found: Double? = if let p = parts("([0-9]{1,4})\\s*\(min)?") { p[0] }
            else if let p = parts("([0-9]{1,2}):([0-5][0-9])") { p[0] * 60 + p[1] }
            else if let p = parts("([0-9]{1,2})\\s*\(hour)\\s*([0-5]?[0-9])\\s*\(min)?") { p[0] * 60 + p[1] }
            else if let p = parts("([0-9]{0,2}\\.[0-9]{1,2}|[0-9]{1,2})\\s*\(hour)") ?? parts("([0-9]{0,2}\\.[0-9]{1,2})") { p[0] * 60 }
            else { nil }
        guard let m = found.map({ Int($0.rounded()) }), m > 0, m <= 1440 else { return nil }
        return m
    }
}

struct Area: Codable, Identifiable, Hashable {
    var key: String
    var name: String
    var color: String
    var task: Bool
    var id: String { key }
}

struct RoutineBlock: Codable, Hashable {
    var days: [Int]
    var start: Int
    var end: Int
    var area: String
    var title: String
    var note: String
    var open: Bool
}

struct SleepTimes: Codable, Hashable {
    var wake: Int
    var bed: Int
}

struct OrchidTask: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var area: String
    var minutes: Int = 0
    var day: Int?
    var due: Int?
    var start: Int?
    var doneAt: Date?
    /// The task's id in Craft, when that's where it lives.
    var craft: String?
    var isDone: Bool { doneAt != nil }
    /// What its times and moves are kept under.
    var key: String { (craft ?? id.uuidString).lowercased() }
}

struct CalendarInfo: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var account: String
    var color: String
    var editable: Bool
    /// Minutes before an event that this calendar reminds you, unless the event says otherwise.
    var alerts: [Int]?
}

struct CalendarEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var calendarID: String
    var calendarName: String
    var color: String
    var day: Int
    var start: Int
    var end: Int
    var allDay: Bool
    var repeats: Bool
    var cancelled: Bool
    var editable: Bool
    /// Everything the details panel shows and can change.
    var details: EventDraft
    /// Worked out once, because the calendar asks for it often.
    var call: CallLink?
}

enum Repeat: String, CaseIterable, Hashable {
    case never = "Doesn't repeat", daily = "Every day", weekdays = "Every weekday", weekly = "Every week"
    case biweekly = "Every 2 weeks", monthly = "Every month", yearly = "Every year"
    /// A rule made elsewhere that Orchid can't describe. It's kept as it is.
    case custom = "Custom"
}

enum Visibility: String, CaseIterable { case usual = "default", open = "public", closed = "private"
    var name: String { switch self { case .usual: return "Default visibility"; case .open: return "Public"; case .closed: return "Private" } }
}

enum RepeatScope { case this, following, all }

struct Guest: Hashable, Identifiable {
    var name: String
    var email: String
    /// Google's word for the answer: needsAction, accepted, declined or tentative.
    var answer = "needsAction"
    var optional = false
    var me = false
    var id: String { email }
    var status: String {
        switch answer { case "accepted": return "Going"; case "declined": return "Not going"; case "tentative": return "Maybe"; default: return "No answer yet" }
    }
}

/// An event being made or changed.
struct EventDraft: Hashable {
    var eventID: String?
    /// The start this event had when it was loaded, which is how one repeat of a series is found again.
    var originalStart: Date?
    var title = ""
    var calendarID = ""
    var start: Date
    var end: Date
    var allDay = false
    var repeats = Repeat.never
    var location = ""
    var notes = ""
    var url = ""
    var guests: [Guest] = []
    /// The video link, and whether to make one when saving.
    var meet = ""
    var addMeet = false
    /// The series this is one repeat of, in Google.
    var series: String?
    /// The calendar it was on when it was loaded.
    var cameFrom: String?
    /// Whether Google emails the guests about this change.
    var notify = false
    /// A call's address that was only behind a word in the notes, so it can't be seen in them.
    var linked = ""
    /// False when you're free all the same.
    var busy = true
    var visibility = Visibility.usual
    /// Minutes before. Nil is whatever the calendar does.
    var alerts: [Int]?
    /// Reminders Google sends by email. Orchid keeps them as they are.
    var mailAlerts: [Int] = []
    /// The time zone it was made in, when that isn't this Mac's.
    var zone: String?
    /// The time zone you asked to see and set the times in.
    var shownZone: String?
    var savedZone: String { shownZone ?? zone ?? TimeZone.current.identifier }
    var inGoogle: Bool { calendarID.hasPrefix(GoogleSource.prefix) }
    func onlyMineDiffers(from old: EventDraft) -> Bool {
        var a = self
        a.alerts = old.alerts; a.mailAlerts = old.mailAlerts; a.busy = old.busy; a.visibility = old.visibility; a.shownZone = old.shownZone; a.notify = old.notify
        return a == old && savedZone == old.savedZone
    }
    var hasOthers: Bool { guests.contains { !$0.me } }
    var isNew: Bool { eventID == nil }

    /// Moves the start and keeps the length.
    mutating func move(start new: Date) { end = new.addingTimeInterval(end.timeIntervalSince(start)); start = new }
}

/// Anything drawn on the grid.
struct Block: Identifiable, Hashable {
    enum Kind: Hashable {
        case routine(RoutineBlock)
        case event(CalendarEvent)
        case task(OrchidTask)
        case draft
    }
    static let draftID = "draft"
    var id: String
    var kind: Kind
    var title: String
    var color: String
    var day: Int
    var start: Int
    var end: Int
    var column = 0
    var columns = 1
    /// Whether routine and real blocks overlap here, so each side takes half.
    var shared = false

    var isRoutine: Bool { if case .routine = kind { return true } else { return false } }
    var event: CalendarEvent? { if case .event(let e) = kind { return e } else { return nil } }
    var canMove: Bool { event?.editable ?? (task != nil) }
    var task: OrchidTask? { if case .task(let t) = kind { return t } else { return nil } }

    func overlaps(_ other: Block) -> Bool { start < other.end && other.start < end }
}

enum BlockLayout {
    /// Puts overlapping blocks side by side, the same way the planner does.
    static func pack(_ blocks: [Block]) -> [Block] {
        let items = blocks.sorted { ($0.start, -$0.end) < ($1.start, -$1.end) }
        var out: [Block] = [], cluster: [Block] = [], ends: [Int] = [], end = Int.min
        func flush() {
            for var b in cluster { b.columns = max(1, ends.count); out.append(b) }
            cluster = []; ends = []
        }
        for var item in items {
            if item.start >= end { flush() }
            if let free = ends.firstIndex(where: { $0 <= item.start }) {
                item.column = free; ends[free] = item.end
            } else {
                item.column = ends.count; ends.append(item.end)
            }
            cluster.append(item)
            end = max(end, item.end)
        }
        flush()
        return out
    }

    static func day(routine: [Block], real: [Block]) -> [Block] {
        let packed = pack(real)
        return routine.map { r in
            var r = r; r.shared = packed.contains { $0.overlaps(r) }; return r
        } + packed.map { b in
            var b = b; b.shared = routine.contains { $0.overlaps(b) }; return b
        }
    }
}
