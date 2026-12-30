import SwiftUI
import AppKit
import Observation

enum MainView { case week, month }
/// The pages in the sidebar: where you've been, now, and where you're going.
enum Place { case back, now, ahead, context }
enum TaskFilter: String, CaseIterable { case all = "All", today = "Today", past = "Past", untimed = "No time" }

@MainActor @Observable
final class AppModel {
    // What's on screen
    var place: Place = .now
    var view: MainView = .week
    var dayOpen = false
    var selected = Day.today
    var visible: ClosedRange<Int> = Day.monday(Day.today)...(Day.monday(Day.today) + 6)
    var month = Day.today
    var sidebarShown: Bool { didSet { UserDefaults.standard.set(sidebarShown, forKey: "sidebar") } }
    var sidebarPeek = false
    /// The chat with Orion, beside the sidebar. In a small window it lies over the calendar.
    var chatShown = false
    var chatFloats = false
    var tasksShown: Bool { didSet { UserDefaults.standard.set(tasksShown, forKey: "tasks") } }
    var panelWidth: CGFloat { didSet { UserDefaults.standard.set(Double(panelWidth), forKey: "panelWidth") } }
    /// The block open in the right panel. `draft` is the editable copy when it's an event.
    var detail: Block?
    var draft: EventDraft?
    var question: ScopeQuestion?
    var mail: MailQuestion?
    var defaultCalendar: String? { didSet { UserDefaults.standard.set(defaultCalendar, forKey: "defaultCalendar") } }
    var helpShown = false
    var presenting: Bool { didSet { UserDefaults.standard.set(presenting, forKey: "presenting") } }
    var presentFrom = UnitPoint.center
    /// The toolbar without its dates, in a small window.
    var tightBar = false
    var filter: TaskFilter = .all

    var panelShown: Bool { tasksShown || detail != nil || draft != nil }

    // Data
    var data: OrchidData { didSet { if !DemoCalendarSource.isOn { store.save(data) }; revision += 1 } }
    /// What you did, for Back.
    var log: LogData { didSet { if !DemoCalendarSource.isOn, log != oldValue { store.save(log, "log") } } }
    var access: CalendarAccess = .waiting
    var calendars: [CalendarInfo] = []
    var hidden: Set<String> { didSet { UserDefaults.standard.set(Array(hidden), forKey: "hiddenCalendars"); revision += 1 } }
    private(set) var events: [Int: [CalendarEvent]] = [:]
    private(set) var revision = 0
    var minute = Day.nowMinute
    var today = Day.today
    var problem: String?

    @ObservationIgnored let store = Store()
    @ObservationIgnored private let google = GoogleSource()
    @ObservationIgnored private lazy var source = AllCalendars(mac: DemoCalendarSource.isOn ? DemoCalendarSource() : MacCalendarSource(), google: google)
    let accounts = GoogleAccounts()
    let people = People()
    let craft = Craft()
    let ahead = Ahead()
    let updater = Updater()
    let orion = Orion()
    let memory = Memory()
    let beeper = Beeper()
    @ObservationIgnored private var craftRead = Date.distantPast
    /// Tasks on their way to Craft. What Craft says about them has to wait.
    @ObservationIgnored private var sending: [String: Int] = [:]
    @ObservationIgnored weak var weekGrid: CalendarGrid?
    @ObservationIgnored weak var dayGrid: CalendarGrid?
    @ObservationIgnored weak var monthGrid: MonthGrid?
    /// The calendar that's in front.
    var grid: CalendarGrid? { dayOpen ? dayGrid : weekGrid }
    @ObservationIgnored private var loaded: ClosedRange<Int>?
    @ObservationIgnored private var refreshed = Date.distantPast
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var nudged: Task<Void, Never>?
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var keys: Any?

    init() {
        let d = UserDefaults.standard
        sidebarShown = d.object(forKey: "sidebar") as? Bool ?? true
        tasksShown = d.object(forKey: "tasks") as? Bool ?? true
        panelWidth = CGFloat(d.object(forKey: "panelWidth") as? Double ?? 344)
        presenting = d.bool(forKey: "presenting") && !DemoCalendarSource.isOn
        hidden = Set(d.stringArray(forKey: "hiddenCalendars") ?? [])
        defaultCalendar = d.string(forKey: "defaultCalendar")
        data = DemoCalendarSource.isOn ? .demo : store.load()
        log = DemoCalendarSource.isOn ? .demo : store.load("log", or: LogData())
        problem = store.problem
    }

    // MARK: Start

    func start() async {
        guard clock == nil else { return }
        clock = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let used = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return used ? nil : event
        }
        source.onChange = { [weak self] in
            MainActor.assumeIsolated {
                // The Mac's calendars often say so many times in a row.
                self?.nudged?.cancel()
                self?.nudged = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { self?.reload() } }
            }
        }
        google.onProblem = { [weak self] text in Task { @MainActor in if self?.accounts.problem != text { self?.accounts.problem = text; self?.problem = text } } }
        craft.onChange = { [weak self] in self?.craftChanged() }
        accounts.onChange = { [weak self] in self?.accountsChanged() }
        google.use(accounts.emails)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(after: 30) }
        }
        access = await source.connect()
        reload()
        readCraft(after: 0)
        if !accounts.emails.isEmpty { people.update(accounts.emails) }
    }

    private func accountsChanged() {
        accounts.problem = nil
        google.use(accounts.emails)
        people.update(accounts.emails)
        Task { access = await source.connect(); reload() }
    }

    /// Google doesn't tell Orchid when something changed, so it's asked again now and then.
    private func refresh(after seconds: TimeInterval) {
        readCraft(after: min(seconds, 60))
        guard !accounts.emails.isEmpty, Date().timeIntervalSince(refreshed) > seconds, question == nil, mail == nil else { return }
        reload()
    }

    private func tick() {
        let m = Day.nowMinute, t = Day.today
        if m != minute { minute = m; weekGrid?.moveNow(); dayGrid?.moveNow() }
        refresh(after: 180)
        updater.check()
        orion.rest(open: chatShown); orion.dictation.rest()
        if chatShown || place == .context { memory.sync(after: 120) }
        if t != today { today = t; revision += 1 }
    }

    // MARK: Events

    /// Counts refreshes you asked for, to turn the button.
    var refreshes = 0 { didSet { readCraft(after: 0) } }
    func reload() {
        loaded = nil; refreshed = Date()
        guard access == .allowed else { return }
        Task {
            calendars = await source.calendars()
            if !calendars.contains(where: { $0.id == defaultCalendar && $0.editable }) {
                defaultCalendar = await source.defaultCalendar() ?? calendars.first { $0.editable }?.id
            }
        }
        need(visible)
    }

    /// Loads around what's on screen, well before you scroll there.
    func need(_ days: ClosedRange<Int>) {
        guard access == .allowed else { return }
        if let loaded, loaded.lowerBound <= days.lowerBound - 14, loaded.upperBound >= days.upperBound + 14 { return }
        let want = (days.lowerBound - 60)...(days.upperBound + 60)
        loaded = want
        loading?.cancel()
        loading = Task {
            if events.isEmpty {
                // What's on this Mac comes first, and Google's answer follows.
                let quick = await source.quick(days: want)
                if Task.isCancelled { return }
                await take(quick)
            }
            let found = await source.events(days: want)
            if Task.isCancelled { return }
            await take(found)
        }
    }

    func timed(_ day: Int) -> [CalendarEvent] { shown(day).filter { !$0.allDay } }
    func allDay(_ day: Int) -> [CalendarEvent] { shown(day).filter(\.allDay) }

    /// A day's events, each one once: a holiday or a meeting that's on several calendars comes from the one you can change, if there is one.
    private func shown(_ day: Int) -> [CalendarEvent] {
        if onceAt != revision { onceAt = revision; once = [:] }
        if let done = once[day] { return done }
        let out = single(events[day] ?? [])
        once[day] = out
        return out
    }
    private func single(_ list: [CalendarEvent]) -> [CalendarEvent] {
        struct Same: Hashable { let title: String, start: Int, end: Int, allDay: Bool }
        var at: [Same: Int] = [:], out: [CalendarEvent] = []
        for e in list where !hidden.contains(e.calendarID) {
            let key = Same(title: e.title.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: .whitespaces), start: e.start, end: e.end, allDay: e.allDay)
            if let i = at[key], out[i].calendarID != e.calendarID { if e.editable, !out[i].editable { out[i] = e } } else { at[key] = out.count; out.append(e) }
        }
        return out
    }
    @ObservationIgnored private var once: [Int: [CalendarEvent]] = [:]
    @ObservationIgnored private var onceAt = -1

    /// Always in the same order, and only taken over when something is different, so nothing is painted again for no reason.
    private func take(_ found: [CalendarEvent]) async {
        let old = events
        let new = await Task.detached(priority: .userInitiated) { () -> [Int: [CalendarEvent]]? in
            let g = Dictionary(grouping: found, by: \.day).mapValues { $0.sorted { ($0.start, -$0.end, $0.title, $0.id, $0.calendarID) < ($1.start, -$1.end, $1.title, $1.id, $1.calendarID) } }
            return g == old ? nil : g
        }.value
        if let new, !Task.isCancelled { events = new; revision += 1 }
    }

    func area(_ key: String) -> Area {
        data.areas.first { $0.key == key } ?? Area(key: key, name: "Miscellaneous", color: "#a9c3da", task: true)
    }

    /// Days whose usual plan is put away, with P, so what's really on has the whole width.
    private(set) var noPlan = Set(UserDefaults.standard.array(forKey: "noPlan") as? [Int] ?? [])
    func hidePlan(_ day: Int) {
        if noPlan.remove(day) == nil { noPlan.insert(day) }
        if !DemoCalendarSource.isOn { UserDefaults.standard.set(noPlan.sorted(), forKey: "noPlan") }
        revision += 1
    }

    func routine(_ day: Int) -> [Block] {
        data.routine.filter { $0.days.contains(Day.weekday(day)) }.map {
            Block(id: "r\(day)-\($0.start)-\($0.title)", kind: .routine($0), title: $0.title, color: area($0.area).color, day: day, start: $0.start, end: $0.end)
        }
    }

    func real(_ day: Int) -> [Block] {
        timed(day).map { Block(id: $0.id, kind: .event($0), title: $0.title, color: $0.color, day: day, start: $0.start, end: $0.end) }
        + data.tasks.filter { $0.day == day && $0.start != nil }.map {
            let start = $0.start ?? 0
            return Block(id: $0.id.uuidString, kind: .task($0), title: $0.title, color: area($0.area).color, day: day, start: start, end: start + max(15, $0.minutes == 0 ? 30 : $0.minutes))
        }
    }

    func blocks(_ day: Int) -> [Block] {
        var list = real(day)
        // What Orion drafted, see-through until you say yes.
        for p in orion.waiting {
            for i in list.indices where p.takes(list[i]) { list[i].mark = .going }
            if let g = p.ghost(day, color: p.kind.isEvent ? calendarColor(p.calendar ?? p.home ?? "") : area(p.area ?? "misc").color) { list.append(g) }
        }
        // The event being made shows as a block straight away.
        if let draft, draft.isNew, !draft.allDay {
            let at = Day.split(draft.start)
            if at.day == day || (at.day == day + 1 && at.minute < GridMetrics.end - 1440) {
                let from = at.minute + (at.day - day) * 1440
                list.append(Block(id: Block.draftID, kind: .draft, title: draft.title.isEmpty ? "New event" : draft.title, color: calendarColor(draft.calendarID),
                                  day: day, start: from, end: min(GridMetrics.end, from + max(15, Int(draft.end.timeIntervalSince(draft.start) / 60)))))
            }
        }
        // A column runs on to 6 the next morning, so it also shows what starts by then. The rest of a long event is already there.
        let here = Set(timed(day).map(\.details))
        list += timed(day + 1).filter { $0.start < GridMetrics.end - 1440 && !here.contains($0.details) }.map {
            Block(id: $0.id, kind: .event($0), title: $0.title, color: $0.color, day: day, start: $0.start + 1440, end: min(GridMetrics.end, $0.end + 1440))
        }
        return BlockLayout.day(routine: noPlan.contains(day) ? [] : routine(day), real: list)
    }
    func calendarColor(_ id: String) -> String { calendars.first { $0.id == id }?.color ?? "#7aa7ff" }

    /// What's left of a day: open time until 22:00 around everything with a place, less the tasks still waiting for one.
    func room(_ day: Int) -> (free: Int, over: Int, planned: Int) {
        let from = day == today ? max(minute, wake(day)) : wake(day), to = min(1320, bed(day))
        let open = data.tasks.filter { $0.day == day && !$0.isDone && $0.minutes > 0 }
        let set = open.filter { $0.start != nil && $0.start! + $0.minutes > from }, loose = open.filter { t in !set.contains { $0.id == t.id } }.reduce(0) { $0 + $1.minutes }
        var busy = timed(day).filter { !$0.cancelled }.map { ($0.start, $0.end) } + set.map { ($0.start!, $0.start! + $0.minutes) }
        for b in routine(day) { busy.append((b.start, b.end)) }
        var at = from, free = 0
        for (a, b) in busy.sorted(by: { $0.0 < $1.0 }) where b > at && a < to { if a > at { free += a - at }; at = max(at, b) }
        if to > at { free += to - at }
        return (max(0, free - loose), max(0, loose - free), open.reduce(0) { $0 + $1.minutes })
    }
    private func wake(_ day: Int) -> Int { data.sleep.count == 7 ? data.sleep[Day.weekday(day)].wake : 510 }
    private func bed(_ day: Int) -> Int { data.sleep.count == 7 ? data.sleep[Day.weekday(day)].bed : 1470 }

    /// What's on now and what's next: tasks first, then the calendar, then the routine.
    func nowAndNext() -> (now: Block?, next: Block?) {
        let real = real(today).filter { if case .event(let e) = $0.kind { return !e.cancelled } else { return $0.task?.isDone != true } }
        let routine = routine(today).filter { if case .routine(let r) = $0.kind { return !r.open } else { return true } }
        func rank(_ b: Block) -> Int { b.task != nil ? 0 : b.isRoutine ? 2 : 1 }
        let all = (real + routine).sorted { ($0.start, rank($0)) < ($1.start, rank($1)) }
        let now = all.filter { $0.start <= minute && $0.end > minute }.min { rank($0) < rank($1) }
        let next = all.first { $0.start > minute && $0.start >= (now?.end ?? 0) } ?? all.first { $0.start > minute }
        return (now, next)
    }

    // MARK: Tasks

    func change(_ id: UUID, _ edit: (inout OrchidTask) -> Void) {
        guard let i = data.tasks.firstIndex(where: { $0.id == id }) else { return }
        let was = data.tasks[i]
        var now = was
        edit(&now)
        guard now != was else { return }
        data.tasks[i] = now
        noteMoves()
        send(now, was: was)
        if detail?.task?.id == id {
            detail = real(data.tasks[i].day ?? -1).first { $0.id == id.uuidString }
        }
    }
    func toggle(_ id: UUID) {
        change(id) { $0.doneAt = $0.doneAt == nil ? Date() : nil }
        guard let t = data.tasks.first(where: { $0.id == id }) else { return }
        if t.isDone { if !presenting, (log.times[t.key]?.took ?? 0) == 0 { asking = t } } else if asking?.id == id { asking = nil }
    }
    /// The task that was just ticked, while Orchid asks how long it took. Craft isn't told.
    var asking: OrchidTask?
    func took(_ minutes: Int) {
        guard let t = asking else { return }
        log.times[t.key] = .init(took: min(1440, max(1, minutes)), guess: t.minutes)
        asking = nil
    }

    func addTask(_ title: String, area: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        data.tasks.append(OrchidTask(title: clean, area: area))
    }
    /// Craft is the record for its own tasks: they're read from there, and what you change here is sent there and read back.
    /// Only the start time is Orchid's own.
    private func readCraft(after seconds: TimeInterval) {
        guard craft.ready, Date().timeIntervalSince(craftRead) >= seconds else { return }
        craftRead = Date()
        Task {
            do { let items = try await craft.read(); craft.problem = nil; await take(items) }
            catch { craft.problem = error.localizedDescription }
        }
    }
    private func craftChanged() {
        if craft.ready { readCraft(after: 0) } else { data.tasks.removeAll { $0.craft != nil } }
    }
    @ObservationIgnored private var takes = 0
    private func take(_ items: [Craft.Item]) async {
        takes += 1
        let mine = takes, before = data
        let found = await Task.detached(priority: .userInitiated) { Craft.tasks(items, in: before) }.value
        // A newer answer is on its way.
        guard mine == takes else { return }
        // What you changed in the meantime stays as you made it.
        func known(_ list: [OrchidTask]) -> [String: OrchidTask] { Dictionary(list.compactMap { t in t.craft.map { ($0, t) } }, uniquingKeysWith: { a, _ in a }) }
        let was = known(before.tasks), now = known(data.tasks)
        let new = found.compactMap { t -> OrchidTask? in
            guard let id = t.craft else { return nil }
            return sending[id] != nil || now[id] != was[id] ? now[id] : t
        }
        let all = data.tasks.filter { $0.craft == nil } + new
        guard all != data.tasks else { return }
        data.tasks = all
        noteMoves()
        if let id = detail?.task?.id { detail = all.first { $0.id == id }.flatMap { t in real(t.day ?? -1).first { $0.id == t.id.uuidString } } }
    }
    private func send(_ now: OrchidTask, was: OrchidTask) {
        guard let id = now.craft else { return }
        var changes: [Craft.Change] = []
        if now.isDone != was.isDone { changes.append(.state(now.isDone ? "done" : "todo")) }
        if now.minutes != was.minutes { changes.append(.minutes(now.minutes)) }
        if let d = now.day, d != was.day { changes.append(.day(d)) }
        if let d = now.due, d != was.due { changes.append(.due(d)) }
        if !changes.isEmpty { send(id, changes) }
    }
    private func send(_ id: String, _ changes: [Craft.Change]) {
        sending[id, default: 0] += 1
        let before = line
        line = Task {
            // One at a time, in the order you made them.
            await before?.value
            var items: [Craft.Item]?
            do { items = try await craft.write(id, changes) }
            catch { problem = "That wasn't changed in Craft. " + error.localizedDescription; items = try? await craft.read() }
            sending[id] = sending[id].flatMap { $0 > 1 ? $0 - 1 : nil }
            craftRead = Date()
            if let p = craft.problem { problem = p; craft.problem = nil }
            if let items { await take(items) }
        }
    }
    @ObservationIgnored private var line: Task<Void, Never>?

    /// Marks a Craft task canceled there. It isn't deleted, and Command Z brings it back.
    func drop(_ id: UUID) {
        guard let t = data.tasks.first(where: { $0.id == id }), let craftID = t.craft else { return }
        data.tasks.removeAll { $0.id == id }
        if detail?.task?.id == id { detail = nil }
        send(craftID, [.state("canceled")])
        remember("Undo drop") { .keep(t) }
    }
    func deleteTask(_ id: UUID) {
        data.tasks.removeAll { $0.id == id }
        if detail?.task?.id == id { detail = nil }
    }

    // MARK: Making and changing events

    /// Opens a block in the right panel, finishing whatever was open there first.
    func open(_ block: Block?) {
        if let block, block.id == detail?.id { return }
        if block?.mark == .coming { openChat(); return }
        finishEditing()
        guard question == nil else { return }
        slide { detail = block; draft = block?.event?.details }
    }

    /// Counts the events you started, so each one gets fresh fields.
    private(set) var making = 0
    func startEvent(day: Int, from: Int, to: Int) {
        finishEditing()
        guard question == nil else { return }
        guard access == .allowed, let calendar = defaultCalendar else { problem = "Orchid needs a calendar it can add to. Check Settings, then Calendars."; return }
        making += 1
        slide {
            detail = nil
            draft = EventDraft(calendarID: calendar, start: Day.moment(day, from), end: Day.moment(day, to))
        }
        revision += 1
    }

    func editDraft(_ edit: (inout EventDraft) -> Void) {
        guard var d = draft else { return }
        edit(&d)
        if d.end <= d.start { d.end = d.start.addingTimeInterval(d.allDay ? 0 : 900) }
        draft = d
        if d.isNew { revision += 1 }
    }

    func closePanel() {
        Typing.finish(false)
        let wasNew = draft?.isNew == true
        slide { detail = nil; draft = nil }
        if wasNew { revision += 1 }
    }

    /// Clicking away keeps what was typed; an untouched new event just goes.
    func finishEditing() {
        Typing.finish(true)
        guard let d = draft else { detail = nil; return }
        if d.isNew ? !d.title.trimmingCharacters(in: .whitespaces).isEmpty : d != detail?.event?.details { saveDraft() } else { closePanel() }
    }

    func saveDraft() {
        Typing.finish(true)
        guard let d = draft else { return }
        if d.isNew { commit(d, was: nil, scope: .this); closePanel(); return }
        guard let old = detail?.event else { closePanel(); return }
        if d == old.details { closePanel(); return }
        change(old, to: d)
        if question == nil { closePanel() }
    }

    /// Saves a change to an existing event, asking first when it repeats.
    func change(_ event: CalendarEvent, to new: EventDraft) {
        if event.repeats { question = ScopeQuestion(event: event, new: new) } else { commit(new, was: event.details, scope: .this) }
    }

    func deleteEvent(_ event: CalendarEvent) {
        if event.repeats { question = ScopeQuestion(event: event, new: nil); return }
        remove(event.details, scope: .this)
        closePanel()
    }

    func answer(_ scope: RepeatScope?) {
        guard let q = question else { return }
        question = nil
        guard let scope else { reload(); return }
        if let new = q.new { commit(new, was: q.event.details, scope: scope) } else { remove(q.event.details, scope: scope) }
        closePanel()
    }

    private func commit(_ new: EventDraft, was old: EventDraft?, scope: RepeatScope) {
        guard new.inGoogle, new.hasOthers || old?.hasOthers == true else { write(new, was: old, scope: scope); return }
        let open = detail
        ask(MailQuestion(title: old == nil ? "Email the invitation to your guests?" : "Email your guests about this change?") { [weak self] send in
            guard let self else { return }
            guard let send else {
                // Nothing was saved, so what was typed comes back.
                if old == nil || open != nil { detail = open; draft = new }
                reload(); return
            }
            var new = new; new.notify = send
            write(new, was: old, scope: scope)
        })
    }

    private func ask(_ q: MailQuestion) {
        // A question about repeats may still be closing.
        askSoon = true
        Task { try? await Task.sleep(for: .milliseconds(250)); mail = q; askSoon = false }
    }
    func answerMail(_ send: Bool?) {
        guard let q = mail else { return }
        mail = nil
        q.then(send)
    }

    /// Shows a change at once; the reload after saving confirms it.
    private func place(_ new: EventDraft, was old: EventDraft?) {
        if let old { for day in events.keys { events[day]?.removeAll { $0.details.eventID == old.eventID && $0.details.originalStart == old.originalStart } } }
        guard let c = calendars.first(where: { $0.id == new.calendarID }) else { return }
        for e in CalendarEvent.days(new, key: new.eventID ?? "new", calendar: c, repeats: false, editable: false) { events[e.day, default: []].append(e) }
        revision += 1
    }

    private func write(_ new: EventDraft, was old: EventDraft?, scope: RepeatScope) {
        if scope == .this { place(new, was: old) }
        saving += 1
        Task {
            defer { saving -= 1 }
            do {
                let id = try await source.save(new, scope: scope)
                if let old {
                    // Undo only covers changes that can be put back exactly.
                    if scope == .this, old.repeats == .never, new.repeats == .never, !new.hasOthers, !old.hasOthers { remember("Undo change") { var back = old; back.eventID = id; back.originalStart = new.start; back.cameFrom = new.calendarID; return .save(back) } }
                } else if !new.hasOthers {
                    remember("Undo new event") { var made = new; made.eventID = id; made.originalStart = new.start; made.cameFrom = new.calendarID; return .delete(made) }
                }
            } catch { problem = "That change wasn't saved. " + error.localizedDescription }
            reload()
        }
    }

    private func remove(_ old: EventDraft, scope: RepeatScope) {
        guard old.inGoogle, old.hasOthers else { erase(old, scope: scope); return }
        ask(MailQuestion(title: "Email your guests that this is cancelled?") { [weak self] send in
            guard let send else { return }
            var old = old; old.notify = send
            self?.erase(old, scope: scope)
        })
    }

    private func erase(_ old: EventDraft, scope: RepeatScope) {
        if scope == .this { for day in events.keys { events[day]?.removeAll { $0.details.eventID == old.eventID && $0.details.originalStart == old.originalStart } }; revision += 1 }
        saving += 1
        Task {
            defer { saving -= 1 }
            do {
                try await source.delete(old, scope: scope)
                if old.repeats == .never, old.guests.isEmpty { remember("Undo delete") { var back = old; back.eventID = nil; back.originalStart = nil; back.cameFrom = nil; return .save(back) } }
            } catch { problem = "That event wasn't deleted. " + error.localizedDescription }
            reload()
        }
    }

    // MARK: Before quitting

    @ObservationIgnored private var saving = 0
    @ObservationIgnored private var askSoon = false
    private var asksYou: Bool { askSoon || question != nil || mail != nil }
    var isSaving: Bool { saving > 0 || !sending.isEmpty }

    /// Finishes what you're typing, then waits for every change to reach Google or Craft.
    /// Nil when it's safe to quit. Otherwise why not, and nothing at all when a question on screen already says it.
    func settle(for seconds: Double) async -> String? {
        finishEditing()
        if asksYou { return "" }
        let until = Date().addingTimeInterval(seconds)
        while isSaving {
            if Date() > until { return "A change is still being saved. Try again in a moment." }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return asksYou || problem != nil ? "" : nil
    }
    /// False when there's nothing to wait for or to ask.
    var hasUnfinished: Bool { finishEditing(); return asksYou || isSaving }

    enum Reverse {
        case save(EventDraft), delete(EventDraft), keep(OrchidTask), task(OrchidTask), unmake(UUID)
        /// Everything one yes to Orion did, taken back together.
        indirect case many([Reverse], [UUID])
    }
    @ObservationIgnored private var undos: [Reverse] = []
    private(set) var undoName: String?
    private func remember(_ name: String, _ make: () -> Reverse) { undos.append(make()); undoName = name }
    func undo() {
        guard let last = undos.popLast() else { return }
        undoName = undos.isEmpty ? nil : "Undo"
        if case .keep(let t) = last {
            data.tasks.append(t)
            if let id = t.craft { send(id, [.state(t.isDone ? "done" : "todo")]) }
            return
        }
        saving += 1
        Task {
            defer { saving -= 1 }
            do {
                try await reverse(last)
            } catch { problem = "That couldn't be undone. " + error.localizedDescription }
            reload()
        }
    }

    private func reverse(_ r: Reverse) async throws {
        switch r {
        case .save(let d): _ = try await source.save(d, scope: .this)
        case .delete(let d): try await source.delete(d, scope: .this)
        case .keep(let t):
            data.tasks.append(t)
            if let id = t.craft { send(id, [.state(t.isDone ? "done" : "todo")]) }
        case .task(let t):
            change(t.id) { $0.day = t.day; $0.start = t.start; $0.due = t.due; $0.minutes = t.minutes; $0.doneAt = t.doneAt }
            if asking?.id == t.id { asking = nil }
        case .unmake(let id):
            let craftID = data.tasks.first { $0.id == id }?.craft
            deleteTask(id)
            if let craftID { send(craftID, [.state("canceled")]) }
        case .many(let all, let drafts):
            var bad: Error?
            for b in all.reversed() { do { try await reverse(b) } catch { bad = error } }
            if let bad { throw bad }
            orion.undone(drafts, self)
        }
    }

    // MARK: What Orion drafted

    /// Paints the calendar again when the drafts change.
    func drafted() { revision += 1 }
    /// The events on any days, also ones that aren't loaded.
    func lookUp(_ days: ClosedRange<Int>) async -> [CalendarEvent] {
        guard access == .allowed else { return [] }
        return single(await source.events(days: days)).sorted { ($0.day, $0.start, $0.title) < ($1.day, $1.start, $1.title) }
    }

    /// Makes drafts real, after your yes. Each one is checked against what's there now, and guests are never emailed without asking.
    func carryOut(_ list: [Proposal]) async -> [UUID: Proposal.Outcome] {
        var out: [UUID: Proposal.Outcome] = [:]
        finishEditing()
        guard !asksYou else { return Dictionary(list.map { ($0.id, .waiting) }, uniquingKeysWith: { a, _ in a }) }

        var steps: [(p: Proposal, old: EventDraft?, new: EventDraft?)] = []
        for p in list where p.kind.isEvent {
            var old: EventDraft?
            if p.kind != .addEvent {
                guard let was = p.wasStart else { out[p.id] = .failed("Orchid can't tell which event this was."); continue }
                let day = Day.split(was).day
                old = await lookUp((day - 1)...(day + 1)).first { $0.editable && $0.details.eventID == p.target && p.matches($0.details) }?.details
                guard old != nil else { out[p.id] = .failed("This event was changed or moved since. Ask Orion again."); continue }
            }
            let new = p.kind == .removeEvent ? nil : p.applied(to: old)
            guard new != nil || p.kind == .removeEvent else { out[p.id] = .failed("Something is missing from this draft."); continue }
            steps.append((p, old, new))
        }
        let reached = steps.filter { s in [s.old, s.new].contains { $0.map { $0.inGoogle && $0.hasOthers } ?? false } }
        var notify = false
        if !reached.isEmpty {
            let title = reached.count > 1 ? "Email the guests about these \(reached.count) changes?" : reached[0].new == nil ? "Email your guests that this is cancelled?" : reached[0].old == nil ? "Email the invitation to your guests?" : "Email your guests about this change?"
            let answer: Bool? = await withCheckedContinuation { c in ask(MailQuestion(title: title) { c.resume(returning: $0) }) }
            guard let answer else { return Dictionary(list.map { ($0.id, .waiting) }, uniquingKeysWith: { a, _ in a }) }
            notify = answer
        }

        var backs: [Reverse] = [], undoable: [UUID] = []
        saving += 1
        defer { saving -= 1 }
        for (p, old, new) in steps {
            do {
                var back: Reverse?
                if var new {
                    new.notify = notify
                    if p.reach == .this { place(new, was: old) }
                    let id = try await source.save(new, scope: p.reach)
                    if !new.hasOthers, old?.hasOthers != true {
                        if var was = old {
                            if p.reach == .this, was.repeats == .never, new.repeats == .never { was.eventID = id; was.originalStart = new.start; was.cameFrom = new.calendarID; back = .save(was) }
                        } else { new.eventID = id; new.originalStart = new.start; new.cameFrom = new.calendarID; back = .delete(new) }
                    }
                } else if var old {
                    old.notify = notify
                    if p.reach == .this { for day in events.keys { events[day]?.removeAll { $0.details.eventID == old.eventID && $0.details.originalStart == old.originalStart } }; revision += 1 }
                    try await source.delete(old, scope: p.reach)
                    if old.repeats == .never, old.guests.isEmpty { var was = old; was.eventID = nil; was.originalStart = nil; was.cameFrom = nil; back = .save(was) }
                }
                if let back { backs.append(back); undoable.append(p.id) }
                out[p.id] = .done(note: back == nil ? "⌘Z can't undo this one." : nil)
            } catch { out[p.id] = .failed(error.localizedDescription) }
        }
        for p in list where !p.kind.isEvent {
            do {
                let back = try await carryOutTask(p)
                if let back { backs.append(back); undoable.append(p.id) }
                out[p.id] = .done(note: back == nil ? "⌘Z can't undo this one." : nil)
            } catch { out[p.id] = .failed(error.localizedDescription) }
        }
        if !backs.isEmpty { remember(backs.count == 1 ? "Undo Orion's change" : "Undo Orion's changes") { .many(backs, undoable) } }
        if !steps.isEmpty { reload() }
        return out
    }

    private func carryOutTask(_ p: Proposal) async throws -> Reverse? {
        if p.kind == .addTask {
            guard craft.ready else {
                let t = OrchidTask(title: p.title, area: p.area ?? "misc", minutes: p.minutes ?? 0, day: p.day, due: p.due, start: p.at)
                data.tasks.append(t); noteMoves()
                return .unmake(t.id)
            }
            let (id, items) = try await craft.add(p.title, minutes: p.minutes ?? 0, day: p.day, due: p.due)
            craftRead = Date()
            await take(items)
            guard let t = data.tasks.first(where: { $0.craft == id }) else { return nil }
            if let at = p.at { change(t.id) { $0.start = at } }
            return .unmake(t.id)
        }
        guard let t = data.tasks.first(where: { $0.key == p.target }) else { throw CalendarProblem("This task isn't there any more.") }
        if p.kind == .tickTask { if !t.isDone { toggle(t.id) }; return .task(t) }
        guard !t.isDone, p.matches(t) else { throw CalendarProblem("This task was changed since. Ask Orion again.") }
        if p.kind == .dropTask {
            deleteTask(t.id)
            if let id = t.craft { send(id, [.state("canceled")]) }
            return .keep(t)
        }
        change(t.id) {
            if let d = p.day, d != $0.day { $0.day = d; $0.start = nil }
            if let at = p.at { $0.start = at }
            if let n = p.minutes { $0.minutes = n }
            if let d = p.due { $0.due = d }
        }
        // Craft can change a date but not take one away again.
        return t.craft != nil && ((t.day == nil && p.day != nil) || (t.due == nil && p.due != nil)) ? nil : .task(t)
    }

    /// A block dropped somewhere else, or stretched, on the grid.
    func moved(_ block: Block, day: Int, start: Int, end: Int) {
        if let task = block.task {
            change(task.id) { $0.day = day; $0.start = start; if end - start != block.end - block.start { $0.minutes = end - start } }
        } else if let event = block.event {
            var new = event.details
            // Moved by as much as the block was: a block can be only the part of a long event that fits its day.
            func shift(_ d: Date, by minutes: Int) -> Date {
                let at = Day.split(d), days = day - block.day
                if days == 0 && minutes == 0 { return d }
                let all = (at.day + days) * 1440 + at.minute + minutes
                return Day.moment(all / 1440, all % 1440)
            }
            new.start = shift(new.start, by: start - block.start); new.end = shift(new.end, by: end - block.end)
            guard new != event.details else { return }
            draft = nil; detail = nil
            place(new, was: event.details)
            change(event, to: new)
        }
    }

    // MARK: Moving around

    // Back: this week or month, and the ones before it.
    var backMonth = false
    var backOff = 0
    func openBack() { finishEditing(); place = .back; ahead.read(self) }
    func openAhead(_ area: String? = nil) { finishEditing(); ahead.area = area; place = .ahead; ahead.read(self) }
    func openContext() { finishEditing(); place = .context }
    func moveBack(_ by: Int) {
        let to = backOff + by
        guard to <= 0, to >= backOff || (Back.range(backOff, month: backMonth, today: today).lowerBound > (log.first ?? today)) else { return }
        backOff = to
    }

    /// Remembers when a task's day is pushed to a later one, for Back.
    private func noteMoves() {
        var moves = log.moves
        for t in data.tasks where !t.isDone {
            guard let day = t.day else { continue }
            var m = moves[t.key] ?? LogData.Moves(day: day, count: 0, log: [])
            if day > m.day { m.count += 1; m.log = Array((m.log + [.init(from: m.day, to: day, on: today)]).suffix(20)) }
            m.day = day
            moves[t.key] = m
        }
        if moves != log.moves { log.moves = moves }
    }

    func openDay(_ day: Int? = nil) {
        if let day { selected = day }
        finishEditing(); view = .week; dayOpen = true
    }
    func closeDay() { finishEditing(); dayOpen = false }
    func goToday() {
        place = .now; selected = today; month = today
        if view == .week { if dayOpen { closeDay() }; grid?.goNow(animated: true) } else { show(.week); grid?.goNow(animated: false) }
    }
    /// From a day in the month to its week.
    func showWeek(of day: Int) { show(.week); selected = day; grid?.show(day) }
    func page(_ by: Int) {
        if view == .month {
            let first = Day.calendar.date(byAdding: .month, value: by, to: Day.date(month))!
            month = Day.index(calendarDay: first)
        } else { grid?.page(by) }
    }
    func show(_ v: MainView) {
        place = .now; dayOpen = false
        finishEditing()
        if v == .month { month = selected }
        view = v
    }
    func toggleTasks() { slide { tasksShown.toggle() } }
    func toggleSidebar() { slide { sidebarPeek = false; sidebarShown.toggle(); if !sidebarShown { chatShown = false } } }

    /// The parts themselves are moved by the stage; this is for what changes inside them.
    func slide(_ change: () -> Void) { withAnimation(.smooth(duration: 0.28), change) }

    // The panel's edge: 240 to 480, resting at 344, closing when it's pulled well past the narrowest.
    func resizePanel(_ raw: CGFloat) { panelWidth = abs(raw - 344) < 9 ? 344 : min(480, max(240, raw)) }
    func resetPanel() { slide { panelWidth = 344 } }
    func shutPanel(back width: CGFloat) {
        weekGrid?.didResize(); dayGrid?.didResize()
        // An event being typed is kept, the same as when you click away.
        if draft != nil || detail != nil { finishEditing() }
        slide { tasksShown = false }
        panelWidth = width
    }

    func present(from point: UnitPoint = .center) {
        guard !presenting else { return }
        finishEditing(); presentFrom = point; presenting = true
    }

    // MARK: Keys

    private func handle(_ event: NSEvent) -> Bool {
        if let close = DayField.close {
            guard event.keyCode == 53 else { return false }
            close(); return true
        }
        guard NSApp.keyWindow?.identifier?.rawValue.hasPrefix("main") == true else { return false }
        if NSApp.keyWindow?.firstResponder is NSText {
            // Esc leaves the chat, also while you're typing in it.
            if event.keyCode == 53, chatShown, orion.typing { closeChat(); return true }
            if orion.typing, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command, event.charactersIgnoringModifiers?.lowercased() == "d" { if !event.isARepeat { orion.dictation.press(self) }; return true }
            // Pictures and files go with the message.
            if orion.typing, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command, event.charactersIgnoringModifiers?.lowercased() == "v" { return orion.paste() }
            return false
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if presenting { return PresentKeys.handle?(event) ?? false }
        if ahead.looking != nil {
            switch event.keyCode {
            case 53: ahead.looking = nil
            case 123: ahead.move(-1, self)
            case 124: if ahead.question < 3 { ahead.move(1, self) }
            default: break
            }
            return true
        }
        switch event.keyCode {
        case 53 where place == .back && !helpShown: place = .now; return true
        case 123 where place == .back: moveBack(-1); return true
        case 124 where place == .back: moveBack(1); return true
        case 53 where place == .ahead && !helpShown: if ahead.area != nil { ahead.area = nil } else if ahead.months { ahead.months = false } else { place = .now }; return true
        case 123 where place == .ahead: ahead.step(-1, self); return true
        case 124 where place == .ahead: ahead.step(1, self); return true
        case 53 where place == .context && !helpShown: place = .now; return true
        case 123 where place == .context, 124 where place == .context: return false
        case 125, 126, 51, 117, 36: if place != .now { return false }
        default: break
        }
        switch event.keyCode {
        case 53: // Esc
            if helpShown { helpShown = false } else if asking != nil { asking = nil } else if draft != nil || detail != nil { closePanel() } else if dayOpen { closeDay() } else if view == .month { show(.week) } else if chatShown { closeChat() } else { return false }
            return true
        case 123: if view == .week { grid?.select(selected - 1) } else { page(-1) }; return true
        case 124: if view == .week { grid?.select(selected + 1) } else { page(1) }; return true
        case 125: grid?.scrollHours(1); return true
        case 126: grid?.scrollHours(-1); return true
        case 51, 117: // Delete
            guard let e = detail?.event, e.editable else { return false }
            deleteEvent(e); return true
        case 36: grid?.showHovered(); return true
        default: break
        }
        if place == .back {
            switch key {
            case "[": moveBack(-1); return true
            case "]": moveBack(1); return true
            case "w": backMonth = false; backOff = 0; return true
            case "m": backMonth = true; backOff = 0; return true
            case "1", "2", "3", "4", "t", "r", "c", "d", "?": break
            default: return false
            }
        }
        if place == .ahead || place == .context, !["1", "2", "3", "4", "t", "r", "c", "d", "?"].contains(key) { return false }
        switch key {
        case "1": openBack()
        case "2": place = .now
        case "3": openAhead()
        case "4": openContext()
        case " ":
            if event.isARepeat { return true }
            if view == .week, let p = grid?.pointOnNowLine() { present(from: p) }
            else if view == .month { return false }
            else if dayOpen { closeDay() } else { openDay() }
        case "t": goToday()
        case "w": show(.week)
        case "m": show(.month)
        case "s": toggleTasks()
        case "c": openChat()
        case "d": if !event.isARepeat { openChat(); orion.dictation.press(self) }
        case "r": refreshes += 1; reload()
        case "[": page(-1)
        case "]": page(1)
        case "h": grid?.select(selected - 1)
        case "l": grid?.select(selected + 1)
        case "j": grid?.scrollHours(1)
        case "k": grid?.scrollHours(-1)
        case "p": if view == .week { hidePlan(selected) }
        case "?": helpShown.toggle()
        default: return false
        }
        return true
    }
}

/// "Just this one, this and later ones, or all of them?"
struct ScopeQuestion {
    var event: CalendarEvent
    /// nil means delete.
    var new: EventDraft?
}

/// Asked before Google emails anyone.
struct MailQuestion {
    var title: String
    var then: (Bool?) -> Void
}
