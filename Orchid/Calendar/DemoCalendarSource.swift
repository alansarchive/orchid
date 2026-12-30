import Foundation

/// Made-up calendars for testing, used when Orchid starts with `-demo YES`. Nothing real is read or changed.
final class DemoCalendarSource: CalendarSource {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }
    var onChange: (() -> Void)?
    private var drafts: [EventDraft] = []
    private let list = [
        CalendarInfo(id: "a", title: "Personal", account: "one@example.com", color: "#7aa7ff", editable: true),
        CalendarInfo(id: "b", title: "Team", account: "two@example.com", color: "#ff5c8a", editable: true),
        CalendarInfo(id: "c", title: "Holidays", account: "one@example.com", color: "#9aa7a8", editable: false),
        CalendarInfo(id: "h2", title: "Holidays", account: "two@example.com", color: "#69c9a0", editable: false),
        CalendarInfo(id: "h3", title: "Holidays in the United States", account: "three@example.com", color: "#f0a35e", editable: false),
    ]

    init() {
        let w = Day.monday(Day.today)
        func add(_ cal: String, _ day: Int, _ a: Int, _ b: Int, _ title: String, _ r: Repeat = .never) {
            drafts.append(EventDraft(eventID: UUID().uuidString, title: title, calendarID: cal, start: Day.moment(w + day, a), end: Day.moment(w + day, b), repeats: r))
        }
        for d in 0..<5 { add("b", d, 570, 600, "Stand-up", .weekdays) }
        add("a", 0, 840, 900, "Dentist"); add("b", 1, 780, 870, "Design review"); add("b", 1, 810, 900, "Budget call")
        add("a", 2, 1140, 1260, "Dinner with a friend"); add("b", 3, 600, 840, "Team working session"); add("a", 4, 900, 960, "Haircut")
        add("a", 5, 1320, 1530, "Concert"); add("a", 6, 660, 675, "Quick call")
        if ProcessInfo.processInfo.arguments.contains("-busy") { for d in 0..<7 { add("a", d, 280, 340, "Early flight") } }
        // A call that's about to start, and one with its link in the notes.
        let soon = Day.nowMinute + 4
        if ProcessInfo.processInfo.arguments.contains("-soon") {
            drafts.append(EventDraft(eventID: "soon", title: "Weekly check-in", calendarID: "b", start: Day.moment(Day.today, soon), end: Day.moment(Day.today, soon + 45), notes: "Join here: https://us02web.zoom.us/j/1234567890?pwd=abc."))
        }
        if ProcessInfo.processInfo.arguments.contains("-short") {
            for (i, m) in [10, 15, 15, 20, 25, 30, 45, 15].enumerated() { let a = 600 + i * 45; add("a", Day.weekday(Day.today), a, a + m, "Short one of \(m) minutes"); add("b", 5, 600 + i * 15, 615 + i * 15, "Back to back \(i + 1)") }
        }
        if ProcessInfo.processInfo.arguments.contains("-during") { drafts.append(EventDraft(eventID: "during", title: "Planning", calendarID: "a", start: Day.moment(Day.today, soon - 60), end: Day.moment(Day.today, soon + 40))) }
        // Full days, for measuring.
        if ProcessInfo.processInfo.arguments.contains("-busy") {
            for d in -70..<120 { for i in 0..<10 { let a = 510 + i * 75; add(i % 2 == 0 ? "a" : "b", d, a, a + (i % 3 == 0 ? 110 : 60), "Meeting \(i + 1) about a longer subject") } }
        } else if Bench.isOn { for d in -30..<60 { for i in 0..<6 { add(i % 2 == 0 ? "a" : "b", d, 540 + i * 100, 600 + i * 100, "Something on \(i + 1) with a longer name") } } }
        var trip = EventDraft(eventID: "trip", title: "Holiday", calendarID: "c", start: Day.date(w + 4), end: Day.date(w + 5)); trip.allDay = true
        drafts.append(trip)
        if ProcessInfo.processInfo.arguments.contains("-busy") {
            // The same meeting in three calendars.
            for c in ["a", "b", "c"] { drafts.append(EventDraft(eventID: "same\(c)", title: "One meeting in three calendars", calendarID: c, start: Day.moment(w + 2, 900), end: Day.moment(w + 2, 1020))) }
            for c in ["c", "h2", "h3"] { for d in [1, 3] {
                var h = EventDraft(eventID: "\(c)\(d)", title: d == 1 ? "New Year's Eve" : "A holiday with quite a long name", calendarID: c, start: Day.date(w + d), end: Day.date(w + d + 1)); h.allDay = true
                drafts.append(h)
            } }
        }
    }

    func connect() async -> CalendarAccess { .allowed }
    func calendars() async -> [CalendarInfo] { list }
    func defaultCalendar() async -> String? { "a" }
    func events(days: ClosedRange<Int>) async -> [CalendarEvent] {
        drafts.compactMap { d in
            guard let c = list.first(where: { $0.id == d.calendarID }), let id = d.eventID else { return nil }
            var d = d; d.originalStart = d.start
            let at = Day.split(d.start), day = d.allDay ? Day.index(calendarDay: d.start) : at.day
            guard days.contains(day) else { return nil }
            return CalendarEvent(id: id, title: d.title, calendarID: c.id, calendarName: c.title, color: c.color, day: day, start: at.minute,
                                 end: at.minute + Int(d.end.timeIntervalSince(d.start) / 60), allDay: d.allDay, repeats: d.repeats != .never, cancelled: false, editable: c.editable, details: d, call: d.call)
        }
    }
    func save(_ draft: EventDraft, scope: RepeatScope) async throws -> String {
        var d = draft
        if let i = drafts.firstIndex(where: { $0.eventID == d.eventID && d.eventID != nil }) { drafts[i] = d; return d.eventID! }
        d.eventID = UUID().uuidString; drafts.append(d)
        return d.eventID!
    }
    func delete(_ draft: EventDraft, scope: RepeatScope) async throws { drafts.removeAll { $0.eventID == draft.eventID } }
}

extension OrchidData {
    static var demo: OrchidData {
        var d = OrchidData()
        let t = Day.today
        d.areas += [Area(key: "reading", name: "Reading", color: "#f2c6a0", task: false), Area(key: "routine", name: "Routine", color: "#c7b8ff", task: false)]
        d.routine = [RoutineBlock(days: [0, 1, 2, 3, 4, 5, 6], start: 510, end: 550, area: "routine", title: "Morning routine", note: "", open: false),
                     RoutineBlock(days: [0, 1, 2, 3, 4], start: 1080, end: 1140, area: "reading", title: "Reading", note: "An hour with a book.", open: false),
                     RoutineBlock(days: [0, 1, 2, 3, 4, 5, 6], start: 720, end: 750, area: "routine", title: "Lunch", note: "", open: false)]
        d.sleep = Array(repeating: SleepTimes(wake: 510, bed: 1470), count: 7)
        d.tasks = [OrchidTask(title: "Write the project outline", area: "work", minutes: 60, day: t, start: 960), OrchidTask(title: "Email the registrar", area: "school", minutes: 15, day: t),
                   OrchidTask(title: "Read chapter 4 and take notes for the seminar", area: "school", minutes: 90, day: t + 1, due: t + 2), OrchidTask(title: "Book flights", area: "personal", due: t - 1),
                   OrchidTask(title: "Send the budget to the team", area: "work", minutes: 30, day: t - 1, doneAt: Day.moment(t - 1, 900))]
        // A long list, with every kind of button and name.
        if ProcessInfo.processInfo.arguments.contains("-full") {
            let names = ["Ask the garden centre about the delivery of the apple trees", "Extra information for the bird survey (1500 characters)", "Results", "https://example.com/a/very/long/link/without/any/spaces/in/it"]
            for i in 0..<60 { d.tasks.append(OrchidTask(title: names[i % 4], area: ["work", "school", "personal"][i % 3], minutes: [90, 0, 105][i % 3], day: i % 4 == 2 ? nil : t - 1 + i % 3, due: i % 2 == 0 ? t - 1 : nil, start: i % 4 == 0 ? 1290 : nil)) }
        }
        return d
    }
}
