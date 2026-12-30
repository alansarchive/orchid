import Foundation

/// What you did and how long it took. It has its own file beside Orchid's other data, with days counted like everywhere else.
struct LogData: Codable, Equatable {
    struct Entry: Codable, Equatable { var day: Int, start: Int, end: Int, area: String, title: String }
    struct Time: Codable, Equatable { var took: Int, guess: Int }
    struct Session: Codable, Equatable { var day: Int, minutes: Int, note: String }
    struct Move: Codable, Equatable { var from: Int, to: Int, on: Int }
    struct Moves: Codable, Equatable { var day: Int, count: Int, log: [Move] }
    struct Aim: Codable, Equatable { var hours: Double, from: Int }
    struct Note: Codable, Equatable { var day: Int, lines: [String] }

    /// The first day that's kept.
    var first: Int?
    var entries: [Entry] = []
    /// How far into a day its recap goes, by the day.
    var reach: [Int: Int] = [:]
    /// Days with something said about them but no hours, such as a block that was skipped.
    var seen: [Int]?
    /// By the task's key.
    var times: [String: Time] = [:]
    var work: [String: [Session]] = [:]
    var moves: [String: Moves] = [:]
    /// Hours a week, for paid work only.
    var aims: [String: Aim] = [:]
    var notes: [Note] = []
    /// Areas that only count as everything else, such as meals.
    var other: [String] = ["routine", "meal", "date"]

    // For Ahead. All of these can be missing.
    struct Page: Codable, Equatable { var id: String, link: String? = nil }
    struct Mark: Codable, Equatable { var area: String, day: Int, text: String }
    struct Look: Codable, Equatable { var last: Int, count: Int }
    struct Group: Codable, Equatable { var name: String, areas: [String] }
    struct Link: Codable, Equatable { var title: String, url: String }
    /// The Craft page with your words about an area. "all" is everything together, and "recaps" has the days' notes.
    var pages: [String: Page]?
    /// Fixed dates on an area's path.
    var marks: [Mark]?
    /// When you last looked ahead.
    var looks: [String: Look]?
    var groups: [Group]?
    /// Areas that open with what you're doing, not where it's going.
    var tasksFirst: [String]?
    var links: [String: Link]?
}

/// A week or a month, looked back on.
struct Back {
    struct DaySum { var day = 0, reach = 0, total = 0, planned: [String: Int] = [:], all: [String: Int] = [:], logged: [String: Int] = [:] }
    struct Row: Identifiable {
        enum Kind { case done, open, log, slipped }
        var id: String, kind: Kind, title: String, when: String, time = "", faint = "", day: Int?
    }
    struct Section: Identifiable { var area: Area, done: Int, minutes: Int, aim: Int, rows: [Row]; var id: String { area.key } }
    struct Base: Identifiable { var area: Area, planned: Int, minutes: Int; var id: String { area.key } }

    var range: ClosedRange<Int>
    var days: [DaySum] = []
    var finished: [Int: Int] = [:]
    var came = 0, fell = 0
    var sections: [Section] = []
    var base: [Base] = []
    var quiet: [String] = []
    var notes: [LogData.Note] = []
    var done: [(task: OrchidTask, day: Int)] = []

    static let rest = Area(key: "rest", name: "Everything else", color: "#8ea3b8", task: false)

    static func range(_ off: Int, month: Bool, today: Int) -> ClosedRange<Int> {
        if !month { let a = Day.monday(today) + off * 7; return a...(a + 6) }
        let c = Day.calendar, d = Day.date(today)
        let first = c.date(byAdding: .month, value: off, to: c.date(from: c.dateComponents([.year, .month], from: d))!)!
        return Day.index(calendarDay: first)...(Day.index(calendarDay: c.date(byAdding: .month, value: 1, to: first)!) - 1)
    }

    /// Minutes covered by some stretches, so what overlaps counts once.
    static func cover(_ list: [(Int, Int)]) -> Int {
        var n = 0, at = Int.min / 2
        for (a, b) in list.sorted(by: { $0.0 < $1.0 }) { n += max(0, b - max(a, at)); at = max(at, b) }
        return n
    }

    private static func label(_ day: Int, month: Bool) -> String { month ? short(day) : weekday.string(from: Day.date(day)) }
    static func short(_ day: Int) -> String { date.string(from: Day.date(day)) }
    static func full(_ day: Int) -> String { long.string(from: Day.date(day)) }
    private static func formatter(_ t: String) -> DateFormatter { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate(t); return f }
    static let weekday = formatter("EEE")
    private static let date = formatter("MMMd"), long = formatter("EEEEMMMMd")

    @MainActor init(_ m: AppModel, off: Int, month: Bool) { self.init(m, range: Back.range(off, month: month, today: m.today), month: month) }
    @MainActor init(_ m: AppModel, range r: ClosedRange<Int>, month: Bool) {
        let today = m.today, log = m.log
        range = r
        let areas = m.data.areas, tasks = m.data.tasks, find = m.areaFinder()
        let other = Set(log.other), first = log.first ?? .min
        let baseline = areas.filter { !$0.task && !other.contains($0.key) }, known = Set(areas.map(\.key)).subtracting(other)
        let entries = Dictionary(grouping: log.entries, by: \.day)
        func home(_ k: String) -> String { known.contains(k) ? k : Back.rest.key }

        for day in r {
            var s = DaySum(day: day), at: [String: [(Int, Int)]] = [:]
            if day <= today, day >= first {
                let mine = entries[day] ?? []
                s.reach = log.reach[day] ?? (mine.isEmpty && log.seen?.contains(day) != true ? 0 : 1800)
                if day == today { s.reach = min(s.reach, m.minute) }
                for b in m.routine(day) where b.end <= s.reach {
                    if case .routine(let p) = b.kind, baseline.contains(where: { $0.key == p.area }) { s.planned[p.area, default: 0] += b.end - b.start }
                }
                for e in mine { at[home(e.area), default: []].append((e.start, e.end)) }
                // A recap already says what happened, so the calendar only fills in what it didn't reach. Repeating events count when they're logged.
                for e in m.timed(day) where !e.repeats && !e.cancelled && e.start >= (log.reach[day] ?? 0) && (day < today || e.start <= m.minute) {
                    at[find(e.title).map(home) ?? Back.rest.key, default: []].append((e.start, max(e.end, e.start + 15)))
                }
            }
            for (k, l) in at {
                s.all[k] = Back.cover(l)
                s.logged[k] = Back.cover(l.filter { $0.0 < s.reach })
            }
            s.total = Back.cover(at.values.flatMap { $0 })
            days.append(s)
        }

        // The day it was worked on: its last session, or the day it was ticked.
        func doneDay(_ t: OrchidTask) -> Int { log.work[t.key]?.map(\.day).max() ?? t.doneAt.map { Day.split($0).day } ?? 0 }
        let done = tasks.filter { $0.isDone && r.contains(doneDay($0)) }
        for t in done { finished[doneDay(t), default: 0] += 1 }
        self.done = done.map { ($0, doneDay($0)) }.sorted { $0.1 < $1.1 }
        var slips: [(task: OrchidTask, was: Int, count: Int)] = []
        for t in tasks where !done.contains(where: { $0.id == t.id }) {
            let moves = log.moves[t.key]
            let was = moves?.log.first { r.contains($0.from) && $0.on >= $0.from }?.from ?? (t.isDone ? nil : [t.day, t.due].compactMap { $0 }.filter { r.contains($0) && $0 < today }.min())
            if let was { slips.append((t, was, moves?.count ?? 0)) }
        }
        slips.sort { $0.was < $1.was }
        came = done.count; fell = slips.count

        // An area's time on a day is its log or its tasks' own times, whichever says more, so nothing counts twice.
        var spent: [String: [Int: Int]] = [:], sessions: [String: [LogData.Session]] = [:]
        for t in tasks {
            let l = log.work[t.key] ?? [], n = l.reduce(0) { $0 + $1.minutes }
            for s in l where r.contains(s.day) { spent[t.area, default: [:]][s.day, default: 0] += s.minutes; sessions[t.key, default: []].append(s) }
            if t.isDone, let took = log.times[t.key]?.took, took > n, r.contains(doneDay(t)) { spent[t.area, default: [:]][doneDay(t), default: 0] += took - n }
        }
        func minutes(_ k: String) -> Int { days.reduce(0) { $0 + max(k == "misc" || k == "personal" ? 0 : $1.all[k] ?? 0, spent[k]?[$1.day] ?? 0) } }
        func guess(_ t: OrchidTask) -> String { let g = log.times[t.key]?.guess ?? 0; let v = g > 0 ? g : t.minutes; return v > 0 ? "guessed " + Clock.length(v) : "" }
        func worked(_ t: OrchidTask) -> String { let n = (sessions[t.key] ?? []).reduce(0) { $0 + $1.minutes }; return n > 0 ? Clock.length(n) : "" }

        for a in areas where a.task {
            var rows: [Row] = []
            let mine = done.filter { $0.area == a.key }.sorted { (doneDay($0), $0.doneAt ?? .distantPast) < (doneDay($1), $1.doneAt ?? .distantPast) }
            for t in mine {
                let took = log.times[t.key]?.took ?? (log.work[t.key] ?? []).reduce(0) { $0 + $1.minutes }
                rows.append(Row(id: t.key, kind: .done, title: t.title, when: Back.label(doneDay(t), month: month), time: took > 0 ? Clock.length(took) : "", faint: guess(t), day: doneDay(t)))
            }
            for t in tasks where t.area == a.key && !done.contains(where: { $0.id == t.id }) && !slips.contains(where: { $0.task.id == t.id }) {
                guard let last = sessions[t.key]?.map(\.day).max() else { continue }
                rows.append(Row(id: t.key, kind: .open, title: t.title, when: Back.label(last, month: month), time: worked(t), faint: t.isDone ? "" : "still open", day: last))
            }
            let aim = log.aims[a.key].flatMap { $0.hours > 0 && r.lowerBound >= $0.from ? Int($0.hours * (month ? 240 : 60)) : nil } ?? 0
            // Paid work says what was done in its hours.
            if log.aims[a.key] != nil {
                for d in days {
                    let said = log.notes.filter { $0.day == d.day }.flatMap(\.lines).compactMap { Back.about(a, $0) }
                    let h = d.all[a.key] ?? 0
                    guard h > 0 || !said.isEmpty else { continue }
                    let lines = said.isEmpty ? (entries[d.day] ?? []).filter { $0.area == a.key }.map { Back.about(a, $0.title) ?? $0.title }.filter { !$0.isEmpty } : said
                    for (i, l) in (lines.isEmpty ? ["Work"] : lines).enumerated() {
                        rows.append(Row(id: "log\(d.day)-\(i)", kind: .log, title: l.prefix(1).uppercased() + l.dropFirst(), when: Back.label(d.day, month: month), time: i == 0 && h > 0 ? Clock.length(h) : "", day: d.day))
                    }
                }
            }
            for s in slips where s.task.area == a.key {
                let t = s.task
                var when = "was " + Back.label(s.was, month: month)
                if t.isDone { when += ", done " + Back.short(doneDay(t)) } else if let d = t.day, d >= today, d != s.was { when += ", now " + (d == today ? "today" : Back.short(d)) }
                rows.append(Row(id: t.key, kind: .slipped, title: t.title, when: when, time: s.count > 1 ? "" : worked(t), faint: s.count > 1 ? "moved \(s.count) times" : guess(t), day: t.day ?? s.was))
            }
            let n = minutes(a.key)
            if rows.isEmpty, aim == 0, n == 0 { if a.key != "misc" && a.key != "personal" { quiet.append(a.name) } }
            else { sections.append(Section(area: a, done: mine.count, minutes: n, aim: aim, rows: rows)) }
        }
        for a in baseline + [Back.rest] {
            let p = days.reduce(0) { $0 + ($1.planned[a.key] ?? 0) }, n = days.reduce(0) { $0 + ($1.all[a.key] ?? 0) }
            if p > 0 || n > 0 { base.append(Base(area: a, planned: p, minutes: n)) }
        }
        let paid = areas.filter { log.aims[$0.key] != nil }
        notes = log.notes.filter { r.contains($0.day) }.sorted { $0.day > $1.day }.compactMap { n in
            let l = n.lines.filter { line in !paid.contains { Back.about($0, line) != nil } }
            return l.isEmpty ? nil : LogData.Note(day: n.day, lines: l)
        }
    }

    /// "Work: wrote the memo" is about Work.
    private static func about(_ a: Area, _ line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let head = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard !head.isEmpty, head == a.key.lowercased() || head == a.name.lowercased() || a.name.lowercased().hasPrefix(head + " ") else { return nil }
        return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }

    /// What keeps happening, once there's enough to go by.
    @MainActor static func patterns(_ m: AppModel) -> (words: [String], faint: Bool) {
        let log = m.log, today = m.today
        let logged = Dictionary(grouping: log.entries, by: \.day)
        let full = Set(log.reach.keys).union(logged.keys).union(log.seen ?? []).filter { $0 < today && (log.reach[$0] ?? 1800) >= 1320 }.count
        if full < 14 { return (["These start after 14 fully logged days. You have \(full)."], true) }
        var out: [String] = [], by: [String: (took: Int, guess: Int, n: Int)] = [:]
        for t in m.data.tasks { if let v = log.times[t.key], v.took > 0, v.guess > 0 { let g = by[t.area] ?? (0, 0, 0); by[t.area] = (g.took + v.took, g.guess + v.guess, g.n + 1) } }
        for (k, g) in by.sorted(by: { $0.key < $1.key }) where g.n >= 4 {
            let x = Double(g.took) / Double(g.guess)
            if x >= 1.25 || x <= 0.8 { out.append("\(m.area(k).name) tasks take \(String(format: "%g", (x * 10).rounded() / 10)) times your guess, over \(g.n) tasks.") }
        }
        let weeks = (1...3).map { Back(m, off: -$0, month: false).days }
        for a in m.data.areas where !a.task && !log.other.contains(a.key) {
            if weeks.allSatisfy({ w in let p = w.reduce(0) { $0 + ($1.planned[a.key] ?? 0) }, d = w.reduce(0) { $0 + ($1.logged[a.key] ?? 0) }; return p >= 60 && d * 4 < p }) { out.append("\(a.name) got under a quarter of its planned hours three weeks in a row.") }
        }
        for t in m.data.tasks where !t.isDone { if let n = log.moves[t.key]?.count, n >= 3 { out.append("\u{201C}\(t.title)\u{201D} has moved \(n) times.") } }
        return out.isEmpty ? (["Nothing stands out yet."], true) : (out, false)
    }
}

extension AppModel {
    /// Finds the area some words are about: by your own words for it first, then by its name.
    func areaFinder() -> (String) -> String? {
        let words = (data.craftWords ?? []).compactMap { w in (try? Regex(w.words).ignoresCase()).map { ($0, w.area) } }
        let named = data.areas.filter(\.task)
        return { text in words.first { text.contains($0.0) }?.1 ?? named.first { text.localizedCaseInsensitiveContains($0.name) }?.key }
    }
}

extension LogData {
    /// A made-up week.
    static var demo: LogData {
        var l = LogData()
        let t = Day.today, m = Day.monday(t)
        l.first = m - 14
        l.aims = ["work": Aim(hours: 10, from: m - 14)]
        for w in [m - 7, m] { for d in w..<min(t, w + 7) {
            l.reach[d] = 1500
            l.entries += [Entry(day: d, start: 600, end: 690, area: "work", title: "Work: planning"), Entry(day: d, start: 780, end: 870, area: "school", title: "Seminar reading"), Entry(day: d, start: 1080, end: 1125, area: "reading", title: "Reading"), Entry(day: d, start: 720, end: 750, area: "routine", title: "Lunch")]
        } }
        if t > m { l.notes = [Note(day: t - 1, lines: ["Work: drafted the outline", "The library closed early, so the reading moved."])] }
        l.pages = ["all": Page(id: "all"), "work": Page(id: "work"), "school": Page(id: "school"), "reading": Page(id: "reading"), "personal": Page(id: "personal")]
        l.marks = [Mark(area: "school", day: t + 20, text: "Term starts"), Mark(area: "school", day: t + 75, text: "Midterms")]
        l.looks = ["work": Look(last: t - 20, count: 2), "school": Look(last: t - 3, count: 1)]
        l.notes.append(Note(day: m - 6, lines: ["A long lunch with an old friend."]))
        return l
    }
}
