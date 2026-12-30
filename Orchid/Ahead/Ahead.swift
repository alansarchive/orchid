import Foundation
import Observation

/// Where each area is going. Your words live in Craft, a page for each area; Orchid reads them, and you write them there.
@MainActor @Observable
final class Ahead {
    struct Words: Equatable { var going: [String] = [], horizon: [String] = [], open: [String] = [], now: [String] = [], past: [Craft.Line] = [] }
    struct Stop: Identifiable { var day: Int, wholeMonth: Bool, lines: [String]; var id: Int { day } }

    private(set) var words: [String: Words] = [:]
    private(set) var loading = false
    var problem: String?
    /// The area that's open, "all" for everything together, or nil for the overview.
    var area: String?
    /// A look ahead that's going on, and which question it's at.
    var looking: String?
    var question = 0
    /// The months instead of the areas, how wide a day is there, and a count that goes up to bring today back.
    var months = false
    var zoom: CGFloat = 7
    var back = 0
    @ObservationIgnored private(set) lazy var lanes: [Lane] = DemoCalendarSource.isOn ? Lane.demo : Store().load("months", or: [])
    func zoom(_ by: CGFloat) { zoom = min(24, max(2.5, zoom * by)) }
    @ObservationIgnored private var asked = Date.distantPast

    static let everything = Area(key: "all", name: "Everything together", color: "#ffffff", task: false)

    func groups(_ m: AppModel) -> [(name: String, areas: [Area])] {
        let pages = m.log.pages ?? [:], has = m.data.areas.filter { pages[$0.key] != nil }
        guard let g = m.log.groups else { return [("Areas", has.filter(\.task)), ("Baseline", has.filter { !$0.task })].filter { !$0.1.isEmpty } }
        return g.map { g in (g.name, g.areas.compactMap { k in has.first { $0.key == k } }) }.filter { !$0.1.isEmpty }
    }
    func all(_ m: AppModel) -> [Area] { groups(m).flatMap(\.areas) }
    func find(_ key: String, _ m: AppModel) -> Area { key == "all" ? Self.everything : m.area(key) }

    /// Left and right go through the areas, starting from everything together.
    func step(_ by: Int, _ m: AppModel) {
        guard let area else { return }
        let keys = ["all"] + all(m).map(\.key), i = (keys.firstIndex(of: area) ?? 0) + by
        if keys.indices.contains(i) { self.area = keys[i] }
    }

    // MARK: Reading

    func read(_ m: AppModel, after seconds: TimeInterval = 120) {
        if DemoCalendarSource.isOn, !GoogleAPI.isFake { words = Self.demo; return }
        guard let pages = m.log.pages, !pages.isEmpty, !loading, Date().timeIntervalSince(asked) > seconds else { return }
        guard m.craft.ready else { problem = "Connect Craft in Settings, under Accounts, to see your words here."; return }
        asked = Date(); loading = true
        Task {
            var wrong: String?
            // A few at a time, so Craft isn't asked for everything at once.
            for some in stride(from: 0, to: pages.count, by: 4).map({ Array(pages.sorted { $0.key < $1.key }.dropFirst($0).prefix(4)) }) {
                await withTaskGroup(of: Void.self) { group in
                    for (key, page) in some {
                        group.addTask { @MainActor in
                            do {
                                let lines = try await m.craft.page(page.id)
                                if key == "recaps" { let notes = Self.notes(lines); if !notes.isEmpty, notes != m.log.notes { m.log.notes = notes } }
                                else { let w = Self.sort(lines); if w != self.words[key] { self.words[key] = w } }
                            } catch { wrong = error.localizedDescription }
                        }
                    }
                }
            }
            problem = wrong.map { "Some of your words couldn\u{2019}t load. " + $0 }
            loading = false
        }
    }

    private static let heads: [(String, WritableKeyPath<Words, [String]>)] = [
        ("^where it.?s going", \.going), ("^what.?s on the horizon", \.horizon), ("^what i.?m still figuring", \.open), ("^what that means", \.now),
        ("^how it all fits", \.going), ("^what.?s growing", \.horizon), ("^what to let go", \.open)]
    static func sort(_ lines: [Craft.Line]) -> Words {
        var w = Words(), at: WritableKeyPath<Words, [String]>?, past = false
        for l in lines {
            if l.heading {
                func like(_ p: String) -> Bool { l.text.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
                if let h = heads.first(where: { like($0.0) }) { at = h.1; past = false; continue }
                if like("^earlier thoughts") { at = nil; past = true; continue }
                if past { w.past.append(l); continue }
            }
            if past { w.past.append(l) } else if let at { w[keyPath: at].append(l.text) }
        }
        return w
    }

    /// One heading for each date, with what came up that day under it.
    static func notes(_ lines: [Craft.Line]) -> [LogData.Note] {
        var out: [LogData.Note] = [], day: Int?
        for l in lines {
            if l.heading { day = date(l.text); if let day { out.append(.init(day: day, lines: [])) } }
            else if day != nil { out[out.count - 1].lines.append(l.text) }
        }
        return out
    }
    private static func date(_ t: String) -> Int? {
        for f in ["MMMM d, yyyy", "yyyy-MM-dd", "MMM d, yyyy", "EEEE, MMMM d, yyyy"] {
            let p = DateFormatter(); p.locale = Locale(identifier: "en_US_POSIX"); p.dateFormat = f
            if let d = p.date(from: t) { return Day.index(calendarDay: d) }
        }
        return nil
    }

    // MARK: An area's path

    /// "March 5, 2027: the conference" or "June 2027: move out" has a place on the path.
    static func dated(_ t: String, today: Int) -> (day: Int, wholeMonth: Bool, text: String)? {
        let gap = #"\s*(?::|–|—|-)\s*"#
        if let m = t.firstMatch(of: try! Regex(#"^(\d{4})-(\d\d)-(\d\d)"# + gap + "(.+)")), let y = Int(m[1].substring ?? ""), let mo = Int(m[2].substring ?? ""), let d = Int(m[3].substring ?? ""),
           let date = Day.calendar.date(from: DateComponents(year: y, month: mo, day: d)) { return (Day.index(calendarDay: date), false, String(m[4].substring ?? "")) }
        guard let m = t.firstMatch(of: try! Regex(#"^([A-Za-z]{3,9})\.?(?: (\d{1,2})(?:st|nd|rd|th)?)?(?:,? (\d{4}))?"# + gap + "(.+)")), let name = m[1].substring?.lowercased() else { return nil }
        let names = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        guard let i = names.firstIndex(where: { $0.hasPrefix(name) }) else { return nil }
        let d = m[2].substring.flatMap { Int($0) }, year = m[3].substring.flatMap { Int($0) }
        if d == nil, year == nil { return nil }
        func day(_ y: Int) -> Int? {
            if let d { return Day.calendar.date(from: DateComponents(year: y, month: i + 1, day: d)).map { Day.index(calendarDay: $0) } }
            return Day.calendar.date(from: DateComponents(year: y, month: i + 2, day: 1)).map { Day.index(calendarDay: $0) - 1 }
        }
        let y = year ?? Day.calendar.component(.year, from: Day.date(today))
        guard var at = day(y) else { return nil }
        // With no year, a date well behind today is next year's.
        if year == nil, at < today - 90 { at = day(y + 1) ?? at }
        return (at, d == nil, String(m[4].substring ?? ""))
    }
    func path(_ key: String, _ m: AppModel) -> [Stop] {
        var by: [Int: Stop] = [:]
        func add(_ day: Int, _ t: String, _ month: Bool) { var s = by[day] ?? Stop(day: day, wholeMonth: false, lines: []); s.lines.append(t); if month { s.wholeMonth = true }; by[day] = s }
        for x in m.log.marks ?? [] where x.area == key { add(x.day, x.text, false) }
        for h in words[key]?.horizon ?? [] { if let d = Self.dated(h, today: m.today) { add(d.day, d.text, d.wholeMonth) } }
        return by.values.sorted { $0.day < $1.day }
    }
    func next(_ key: String, _ m: AppModel) -> Stop? { path(key, m).first { $0.day >= m.today } }

    // MARK: Looking ahead

    /// The area that has waited longest, then the one with the nearest date.
    func turn(_ m: AppModel) -> String? {
        let ranks = all(m).map { (key: $0.key, last: m.log.looks?[$0.key]?.last ?? .min, next: next($0.key, m)?.day ?? .max) }
        return ranks.min { ($0.last, $0.next) < ($1.last, $1.next) }?.key
    }
    func start(_ key: String) { question = 0; looking = key }
    func move(_ by: Int, _ m: AppModel) {
        guard let key = looking else { return }
        let to = question + by
        if to > 3 {
            var l = m.log.looks ?? [:]
            if l[key]?.last != m.today { l[key] = .init(last: m.today, count: (l[key]?.count ?? 0) + 1); m.log.looks = l }
            looking = nil; area = key; return
        }
        if to >= 0 { question = to }
    }

    static func away(_ day: Int, _ today: Int) -> String {
        let n = day - today, a = abs(n)
        if n == 0 { return "today" }; if n == 1 { return "tomorrow" }; if n == -1 { return "yesterday" }
        let t = a < 14 ? "\(a) days" : a < 60 ? "\(Int((Double(a) / 7).rounded())) weeks" : "\(Int((Double(a) / 30.4).rounded())) months"
        return n > 0 ? "in " + t : t + " ago"
    }

    private static let demo: [String: Words] = [
        "all": Words(going: ["A calmer spring, with fewer things done better."], horizon: ["More time outside."], open: ["The second club."]),
        "work": Words(going: ["A project that runs without me by summer.", "The outline is the start of that."], horizon: ["March 2027: hand over the first part", "A bigger team."], open: ["Who takes it on after me?"], now: ["Write the outline this week."], past: [.init(text: "October", heading: true), .init(text: "It was still an idea then.", heading: false)]),
        "school": Words(going: ["Finish the seminar well and pick next year's classes."], horizon: ["Mar 5, 2027: the conference"], open: ["Is one more class too much?"] + (1...12).map { "Question \($0): what would make this easier, who could help with it, and what could wait until the summer?" })]
}
