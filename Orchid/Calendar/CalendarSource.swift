@preconcurrency import EventKit
import AppKit

/// Where events come from: this Mac's calendars, or Google.
protocol CalendarSource: AnyObject {
    var onChange: (() -> Void)? { get set }
    func connect() async -> CalendarAccess
    func calendars() async -> [CalendarInfo]
    func events(days: ClosedRange<Int>) async -> [CalendarEvent]
    func defaultCalendar() async -> String?
    /// Creates or updates, and returns the event's id.
    func save(_ draft: EventDraft, scope: RepeatScope) async throws -> String
    func delete(_ draft: EventDraft, scope: RepeatScope) async throws
}

struct CalendarProblem: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum CalendarAccess { case waiting, allowed, denied }

/// The calendars in the Mac's Calendar accounts (iCloud, Google, Exchange).
/// macOS doesn't let apps add guests to these, so guests are shown but can't be changed here.
final class MacCalendarSource: CalendarSource, @unchecked Sendable {
    var onChange: (() -> Void)?
    private let store = EKEventStore()
    private let queue = DispatchQueue(label: "orchid.calendars", qos: .userInitiated)
    private var observer: NSObjectProtocol?

    func connect() async -> CalendarAccess {
        let allowed = (try? await store.requestFullAccessToEvents()) ?? false
        if allowed, observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                self?.onChange?()
            }
        }
        return allowed ? .allowed : .denied
    }

    func calendars() async -> [CalendarInfo] {
        await run { store in
            store.calendars(for: .event).map {
                CalendarInfo(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "On this Mac", color: Self.hex($0.color), editable: $0.allowsContentModifications)
            }.sorted { ($0.account, $0.title) < ($1.account, $1.title) }
        }
    }

    func events(days: ClosedRange<Int>) async -> [CalendarEvent] {
        await run { store in
            let from = Day.date(days.lowerBound), to = Day.date(days.upperBound + 2)
            let found = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            return found.flatMap(Self.convert).filter { days.contains($0.day) }
        }
    }

    func defaultCalendar() async -> String? {
        await run { $0.defaultCalendarForNewEvents?.calendarIdentifier }
    }

    func save(_ draft: EventDraft, scope: RepeatScope) async throws -> String {
        try await run { store in
            Result {
                let event = try draft.isNew ? EKEvent(eventStore: store) : Self.find(draft, scope, store)
                guard let calendar = store.calendar(withIdentifier: draft.calendarID) else { throw CalendarProblem("That calendar isn't there anymore.") }
                if event.calendar != calendar { event.calendar = calendar }
                event.title = draft.title.isEmpty ? "(no title)" : draft.title
                event.isAllDay = draft.allDay
                if scope == .all, let from = draft.originalStart, let first = event.startDate {
                    // The whole series moves by as much as this one repeat did.
                    event.startDate = first.addingTimeInterval(draft.start.timeIntervalSince(from))
                    event.endDate = event.startDate.addingTimeInterval(draft.end.timeIntervalSince(draft.start))
                } else {
                    event.startDate = draft.start
                    event.endDate = draft.end
                }
                event.location = draft.location.isEmpty ? nil : draft.location
                event.notes = draft.notes.isEmpty ? nil : draft.notes
                event.url = draft.url.isEmpty ? nil : URL(string: draft.url)
                if event.availability != .notSupported, (event.availability == .free) == draft.busy { event.availability = draft.busy ? .busy : .free }
                if let alerts = draft.alerts, alerts != Self.alerts(event) {
                    // Alarms at a set moment, or at a place, aren't shown, so they stay.
                    event.alarms = (event.alarms ?? []).filter { !Self.before($0) } + alerts.map { EKAlarm(relativeOffset: -Double($0) * 60) }
                }
                if let z = draft.shownZone, !draft.allDay { event.timeZone = TimeZone(identifier: z) }
                if draft.repeats != .custom, draft.repeats != Self.rule(event), scope != .this || draft.isNew || !event.hasRecurrenceRules {
                    event.recurrenceRules = Self.rules(draft.repeats)
                }
                try store.save(event, span: scope == .this ? .thisEvent : .futureEvents, commit: true)
                return event.eventIdentifier ?? ""
            }
        }.get()
    }

    func delete(_ draft: EventDraft, scope: RepeatScope) async throws {
        try await run { store in
            Result { try store.remove(Self.find(draft, scope, store), span: scope == .this ? .thisEvent : .futureEvents, commit: true) }
        }.get()
    }

    private static func before(_ a: EKAlarm) -> Bool { a.absoluteDate == nil && a.structuredLocation == nil && a.relativeOffset <= 0 }
    private static func alerts(_ e: EKEvent) -> [Int] { (e.alarms ?? []).filter(before).map { Int(-$0.relativeOffset / 60) }.sorted() }

    /// The exact repeat that was opened, or the first of the series when all of it is meant.
    private static func find(_ draft: EventDraft, _ scope: RepeatScope, _ store: EKEventStore) throws -> EKEvent {
        let gone = CalendarProblem("That event isn't on the calendar anymore.")
        guard let id = draft.eventID else { throw gone }
        if scope != .all, let start = draft.originalStart {
            let near = store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: start.addingTimeInterval(86_400), calendars: nil)
            if let hit = store.events(matching: near).first(where: { $0.eventIdentifier == id && abs($0.startDate.timeIntervalSince(start)) < 60 }) { return hit }
            throw gone
        }
        guard let first = store.event(withIdentifier: id) else { throw gone }
        return first
    }

    private static func rules(_ r: Repeat) -> [EKRecurrenceRule]? {
        func every(_ f: EKRecurrenceFrequency, _ n: Int = 1) -> [EKRecurrenceRule] { [EKRecurrenceRule(recurrenceWith: f, interval: n, end: nil)] }
        switch r {
        case .never, .custom: return nil
        case .daily: return every(.daily)
        case .weekly: return every(.weekly)
        case .biweekly: return every(.weekly, 2)
        case .monthly: return every(.monthly)
        case .yearly: return every(.yearly)
        case .weekdays:
            let days = [EKWeekday.monday, .tuesday, .wednesday, .thursday, .friday].map { EKRecurrenceDayOfWeek($0) }
            return [EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: days, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil)]
        }
    }

    private static func rule(_ event: EKEvent) -> Repeat {
        guard let rules = event.recurrenceRules, let r = rules.first else { return .never }
        guard rules.count == 1, r.recurrenceEnd == nil, (r.setPositions ?? []).isEmpty, (r.daysOfTheMonth ?? []).count <= 1 else { return .custom }
        let days = Set((r.daysOfTheWeek ?? []).map(\.dayOfTheWeek))
        switch (r.frequency, r.interval) {
        case (.daily, 1): return .daily
        case (.weekly, 1): return days.count <= 1 ? .weekly : days == [.monday, .tuesday, .wednesday, .thursday, .friday] ? .weekdays : .custom
        case (.weekly, 2): return days.count <= 1 ? .biweekly : .custom
        case (.monthly, 1): return days.isEmpty ? .monthly : .custom
        case (.yearly, 1): return .yearly
        default: return .custom
        }
    }

    private static func answer(_ s: EKParticipantStatus) -> String {
        switch s { case .accepted: return "accepted"; case .declined: return "declined"; case .tentative: return "tentative"; default: return "needsAction" }
    }

    private func run<T>(_ work: @escaping (EKEventStore) -> T) async -> T {
        await withCheckedContinuation { done in
            queue.async { [self] in done.resume(returning: work(store)) }
        }
    }

    private static func hex(_ color: NSColor?) -> String {
        guard let c = color?.usingColorSpace(.sRGB) else { return "#7aa7ff" }
        return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    private static func convert(_ event: EKEvent) -> [CalendarEvent] {
        guard let start = event.startDate, let end = event.endDate, let calendar = event.calendar else { return [] }
        let info = CalendarInfo(id: calendar.calendarIdentifier, title: calendar.title, account: calendar.source?.title ?? "", color: hex(calendar.color), editable: calendar.allowsContentModifications)
        var draft = EventDraft(eventID: event.eventIdentifier, originalStart: start, title: event.title ?? "", calendarID: info.id,
                               start: start, end: end, allDay: event.isAllDay, repeats: rule(event), location: event.location ?? "", notes: event.notes ?? "",
                               url: event.url?.absoluteString ?? "",
                               guests: (event.attendees ?? []).map {
                                   let mail = $0.url.absoluteString.replacingOccurrences(of: "mailto:", with: "")
                                   return Guest(name: $0.name ?? mail, email: mail, answer: answer($0.participantStatus), me: $0.isCurrentUser)
                               })
        draft.busy = event.availability != .free
        draft.alerts = alerts(event)
        draft.zone = event.timeZone.flatMap { $0.identifier == TimeZone.current.identifier ? nil : $0.identifier }
        // Someone else's invitation can't be moved from here.
        return CalendarEvent.days(draft, key: event.eventIdentifier ?? event.calendarItemIdentifier, calendar: info, repeats: event.hasRecurrenceRules,
                                  cancelled: event.status == .canceled, editable: info.editable && (event.organizer == nil || event.organizer?.isCurrentUser == true))
    }
}

extension CalendarEvent {
    /// An event as the grid shows it: one piece for each day it's on.
    static func days(_ d: EventDraft, key: String, calendar: CalendarInfo, repeats: Bool, cancelled: Bool = false, editable: Bool) -> [CalendarEvent] {
        var draft = d; draft.cameFrom = calendar.id
        let call = d.call
        func make(_ day: Int, _ s: Int, _ e: Int, allDay: Bool) -> CalendarEvent {
            CalendarEvent(id: "\(key)@\(Int(d.start.timeIntervalSince1970))#\(day)", title: d.title.isEmpty ? "(no title)" : d.title,
                          calendarID: calendar.id, calendarName: calendar.title, color: calendar.color,
                          day: day, start: s, end: e, allDay: allDay, repeats: repeats, cancelled: cancelled, editable: editable, details: draft, call: call)
        }
        if d.allDay || d.end.timeIntervalSince(d.start) >= 86_400 {
            let first = Day.index(calendarDay: d.start)
            let last = max(first, Day.index(calendarDay: d.allDay ? d.end : d.end.addingTimeInterval(-1)))
            return (first...last).map { make($0, 0, 0, allDay: true) }
        }
        let at = Day.split(d.start)
        let stop = at.minute + max(15, Int(d.end.timeIntervalSince(d.start) / 60))
        let edge = GridMetrics.end
        if stop <= edge { return [make(at.day, at.minute, stop, allDay: false)] }
        // Runs past the bottom of the column, so the rest continues on the next day.
        return [make(at.day, at.minute, edge, allDay: false), make(at.day + 1, Day.startHour * 60, max(stop - 1440, Day.startHour * 60 + 15), allDay: false)]
    }
}

enum GridMetrics {
    static let start = 240          // 4 AM
    static let end = 1800           // 6 AM the next morning
    /// How tall a minute is. It follows from the window's height and the level that's chosen.
    nonisolated(unsafe) static var perMinute: CGFloat = 1.6
    static var height: CGFloat { CGFloat(end - start) * perMinute }
    /// The levels: how many hours fit under the date pills, and the least an hour's minute can be in a small window, so words stay readable.
    static let levels: [(hours: CGFloat, least: CGFloat)] = [(14, 1.12), (16, 0.96), (19, 0.83), (24, 0.72)]
    static let head: CGFloat = 48
    static func fitting(_ height: CGFloat, level: Int) -> CGFloat {
        if ProcessInfo.processInfo.arguments.contains("-tall") { return 1.6 }
        let l = levels[min(max(0, level), levels.count - 1)]
        return max(l.least, (height - head) / (l.hours * 60))
    }
    static let axis: CGFloat = 44
    static func y(_ minute: Int) -> CGFloat { CGFloat(minute - start) * perMinute }
}
