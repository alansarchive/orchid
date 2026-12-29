@preconcurrency import EventKit
import AppKit

/// Where events come from. Google sign-in can become a second source beside this one.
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

    private static func status(_ s: EKParticipantStatus) -> String {
        switch s { case .accepted: return "Going"; case .declined: return "Not going"; case .tentative: return "Maybe"; default: return "No answer yet" }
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
        let key = (event.eventIdentifier ?? event.calendarItemIdentifier) + "@\(Int(start.timeIntervalSince1970))"
        let draft = EventDraft(eventID: event.eventIdentifier, originalStart: start, title: event.title ?? "", calendarID: calendar.calendarIdentifier,
                               start: start, end: end, allDay: event.isAllDay, repeats: rule(event), location: event.location ?? "", notes: event.notes ?? "",
                               url: event.url?.absoluteString ?? "",
                               guests: (event.attendees ?? []).map { Guest(name: $0.name ?? $0.url.absoluteString.replacingOccurrences(of: "mailto:", with: ""), status: status($0.participantStatus)) })
        // Someone else's invitation can't be moved from here.
        let editable = calendar.allowsContentModifications && (event.organizer == nil || event.organizer?.isCurrentUser == true)
        func make(_ day: Int, _ s: Int, _ e: Int, allDay: Bool) -> CalendarEvent {
            CalendarEvent(id: "\(key)#\(day)", title: event.title?.isEmpty == false ? event.title : "(no title)",
                          calendarID: calendar.calendarIdentifier, calendarName: calendar.title, color: hex(calendar.color),
                          day: day, start: s, end: e, allDay: allDay, repeats: event.hasRecurrenceRules,
                          cancelled: event.status == .canceled, editable: editable, details: draft)
        }
        if event.isAllDay || end.timeIntervalSince(start) >= 86_400 {
            let first = Day.index(calendarDay: start)
            let last = max(first, Day.index(calendarDay: end.addingTimeInterval(-1)))
            return (first...last).map { make($0, 0, 0, allDay: true) }
        }
        let at = Day.split(start)
        let stop = at.minute + max(15, Int(end.timeIntervalSince(start) / 60))
        let edge = GridMetrics.end
        if stop <= edge { return [make(at.day, at.minute, stop, allDay: false)] }
        // Runs past the bottom of the column, so the rest continues on the next day.
        return [make(at.day, at.minute, edge, allDay: false), make(at.day + 1, Day.startHour * 60, max(stop - 1440, Day.startHour * 60 + 15), allDay: false)]
    }
}

enum GridMetrics {
    static let start = 240          // 4 AM
    static let end = 1800           // 6 AM the next morning
    static let perMinute: CGFloat = 1.6
    static let height = CGFloat(end - start) * perMinute
    static let axis: CGFloat = 44
    static func y(_ minute: Int) -> CGFloat { CGFloat(minute - start) * perMinute }
}
