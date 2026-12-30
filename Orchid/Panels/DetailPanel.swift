import SwiftUI

struct DetailPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    if let e = model.detail?.event, e.editable {
                        Button { model.deleteEvent(e) } label: { Image(systemName: "trash").frame(width: 30, height: 30) }.buttonStyle(.plain).foregroundStyle(Color.mute).help("Delete (⌫)").accessibilityLabel("Delete")
                    }
                    Spacer()
                    Button { model.closePanel() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30) }
                        .buttonStyle(.plain).foregroundStyle(Color.mute).help("Close without saving (Esc)")
                }
                if model.draft != nil { EventEditor(model: model, editable: model.detail?.event?.editable ?? true).id(model.detail?.id ?? "new\(model.making)").transition(.identity) }
                else if let b = model.detail { summary(b) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            // Never wider than the panel, whatever is in it.
            .containerRelativeFrame(.horizontal, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder private func summary(_ b: Block) -> some View {
        Text(b.title).font(Theme.text(22, .semibold)).textSelection(.enabled)
        Text(Day.date(b.day).formatted(.dateTime.weekday(.wide).month().day()) + " · " + Clock.range(b.start, b.end)).foregroundStyle(Color.sky)
        if case .routine(let r) = b.kind {
            Label(model.area(r.area).name, systemImage: "circle.fill").foregroundStyle(Color(hex: b.color))
            if !r.note.isEmpty { Text(r.note).foregroundStyle(Color.mute) }
        }
        if let t = b.task { TaskRow(model: model, task: t) }
    }
}

/// The event as a list of quiet rows. A row is only its icon and its words until you point at it or fill it in.
struct EventEditor: View {
    @Bindable var model: AppModel
    let editable: Bool
    @FocusState private var titleFocused: Bool
    @State private var copied = false

    private var draft: EventDraft { model.draft ?? EventDraft(start: Date(), end: Date()) }
    private func bind<T>(_ key: WritableKeyPath<EventDraft, T>) -> Binding<T> {
        Binding(get: { draft[keyPath: key] }, set: { v in model.editDraft { $0[keyPath: key] = v } })
    }
    private var start: Binding<Date> { Binding(get: { draft.start }, set: { v in model.editDraft { $0.move(start: v) } }) }
    private var calendar: CalendarInfo? { model.calendars.first { $0.id == draft.calendarID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Event title", text: bind(\.title), axis: .vertical)
                .textFieldStyle(.plain).font(Theme.text(22, .semibold)).lineLimit(1...4)
                .focused($titleFocused)
                .onSubmit { model.saveDraft() }
                .disabled(!editable).padding(.bottom, 4)
            rule
            when.disabled(!editable)
            rule
            VStack(alignment: .leading, spacing: 2) {
                GuestField(model: model, draft: draft, editable: editable).disabled(!editable)
                call
                PlaceField(text: bind(\.location)).disabled(!editable)
                if !draft.inGoogle || !draft.url.isEmpty { field("link", "Link", \.url).disabled(!editable) }
                if draft.call?.url.absoluteString != draft.url, let link = URL(string: draft.url), link.scheme == "https" { Link("Open link", destination: link).font(Theme.text(13, .semibold)).padding(.leading, 34) }
            }
            rule
            field("text.alignleft", "Notes", \.notes, lines: 1...12).disabled(!editable)
            rule
            settings.disabled(!editable)

            if editable {
                Button { model.saveDraft() } label: { Text(draft.isNew ? "Add event" : "Save").font(Theme.text(14, .semibold)).frame(maxWidth: .infinity).padding(.vertical, 4) }
                    .buttonStyle(.glassProminent).keyboardShortcut(.return, modifiers: .command).padding(.top, 6)
            } else {
                Text("This one belongs to someone else, so it can't be changed here.").font(Theme.text(13)).foregroundStyle(Color.mute)
            }
        }
        .onAppear { if draft.isNew { titleFocused = true } }
        .onKeyPress(.escape) { model.closePanel(); return .handled }
    }

    private var rule: some View { Rectangle().fill(Color.line).frame(height: 1) }

    // MARK: When

    private var zone: TimeZone { draft.shownZone.flatMap(TimeZone.init(identifier:)) ?? .current }
    private static func clock(_ zone: TimeZone) -> Calendar { var c = Day.calendar; c.timeZone = zone; return c }
    /// The days are only both shown when they differ.
    private var twoDays: Bool { draft.allDay || !Self.clock(zone).isDate(draft.start, inSameDayAs: draft.end) }

    private var when: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !draft.allDay {
                Row("clock") {
                    HStack(spacing: 2) {
                        time("Starts", start, from: .distantPast)
                        Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Color.mute).padding(.horizontal, 4)
                        time("Ends", bind(\.end), from: draft.start)
                        Text(Clock.length(max(0, Int(draft.end.timeIntervalSince(draft.start) / 60)))).foregroundStyle(Color.mute).monospacedDigit().lineLimit(1).padding(.leading, 6)
                    }
                }
            }
            Row(draft.allDay ? "clock" : nil) {
                HStack(spacing: 2) {
                    DayField(label: "Starts", date: start, from: .distantPast, zone: zone)
                    if twoDays {
                        Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Color.mute).padding(.horizontal, 4)
                        DayField(label: "Ends", date: bind(\.end), from: draft.start, zone: zone)
                    }
                }
            }
            if let other = elsewhere { Row(nil) { Text(other).foregroundStyle(Color.mute).font(Theme.text(12.5)).fixedSize(horizontal: false, vertical: true).padding(.leading, 6) } }
            Row(nil) {
                // On two lines when the panel is too small for whole words.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) { wholeDay; again }.fixedSize()
                    VStack(alignment: .leading, spacing: 0) { HStack(spacing: 2) { wholeDay }; again }
                }
            }
        }
    }
    @ViewBuilder private var wholeDay: some View {
        Quiet("All day", on: draft.allDay) { model.editDraft { $0.allDay.toggle() } }
        if !draft.allDay { Quiet(pick: draft.shownZone == nil && draft.zone == nil ? "Time zone" : Self.city(draft.shownZone ?? draft.zone ?? ""), on: draft.shownZone != nil, menu: zones) }
    }
    private var again: some View { Quiet(pick: draft.repeats == .never ? "Repeat" : draft.repeats.rawValue, on: draft.repeats != .never, menu: repeats) }

    private func time(_ label: String, _ date: Binding<Date>, from: Date) -> some View {
        let cal = Self.clock(zone), c = cal.dateComponents([.hour, .minute], from: date.wrappedValue)
        return TimeField(label: label, minute: (c.hour ?? 0) * 60 + (c.minute ?? 0)) { m in
            guard var d = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date.wrappedValue) else { return }
            // An end before the start is the next morning.
            if d <= from { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
            else if date.wrappedValue.timeIntervalSince(from) < 86_400, let sooner = cal.date(byAdding: .day, value: -1, to: d), sooner > from { d = sooner }
            date.wrappedValue = d
        }
    }

    // MARK: Time zones

    private static func city(_ id: String) -> String { (id.split(separator: "/").last.map(String.init) ?? id).replacingOccurrences(of: "_", with: " ") }
    /// With another time zone's times in the fields, the same moment here.
    private var elsewhere: String? {
        guard !draft.allDay else { return nil }
        func range(_ z: TimeZone) -> String {
            let c = Self.clock(z)
            func t(_ d: Date) -> String { let p = c.dateComponents([.hour, .minute], from: d); return Clock.short((p.hour ?? 0) * 60 + (p.minute ?? 0)) }
            return t(draft.start) + "\u{2013}" + t(draft.end)
        }
        if draft.shownZone != nil, zone.secondsFromGMT(for: draft.start) != TimeZone.current.secondsFromGMT(for: draft.start) {
            var f = Date.FormatStyle.dateTime.weekday(.abbreviated); f.timeZone = .current
            let same = Self.clock(zone).component(.weekday, from: draft.start) == Day.calendar.component(.weekday, from: draft.start)
            return range(.current) + " for you" + (same ? "" : ", " + draft.start.formatted(f))
        }
        if draft.shownZone == nil, let z = draft.zone.flatMap(TimeZone.init(identifier:)), z.secondsFromGMT(for: draft.start) != TimeZone.current.secondsFromGMT(for: draft.start) { return range(z) + " in " + Self.city(z.identifier) }
        return nil
    }
    private static let usualZones = ["America/Los_Angeles", "America/Denver", "America/Chicago", "America/New_York", "America/Sao_Paulo", "Europe/London", "Europe/Paris", "Europe/Athens", "Africa/Lagos", "Asia/Dubai", "Asia/Kolkata", "Asia/Singapore", "Asia/Shanghai", "Asia/Seoul", "Asia/Tokyo", "Australia/Sydney", "Pacific/Auckland"]
    private func zones() -> [RowChoice] {
        let at = draft.start, here = TimeZone.current, now = draft.shownZone ?? draft.zone ?? here.identifier
        func choice(_ id: String) -> RowChoice {
            let off = ((TimeZone(identifier: id) ?? here).secondsFromGMT(for: at) - here.secondsFromGMT(for: at)) / 60
            let far = off == 0 ? "same as here" : (off > 0 ? "+" : "\u{2212}") + Clock.length(abs(off))
            return RowChoice("\(Self.city(id))   \(far)", on: id == now) { pick(id) }
        }
        var all = [RowChoice("Here, " + Self.city(here.identifier), on: now == here.identifier) { pick(draft.zone == nil ? nil : here.identifier) }, .line]
        all += Self.usualZones.filter { $0 != here.identifier }.map(choice)
        all.append(.line)
        let rest = Dictionary(grouping: TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }) { $0.split(separator: "/").first.map(String.init) ?? "" }
        all.append(RowChoice("More", more: rest.sorted { $0.key < $1.key }.map { RowChoice($0.key, more: $0.value.sorted().map(choice)) }))
        return all
    }
    /// A new event keeps the time you see, now meant there. One that's already set stays at its moment, and only shows the time there.
    private func pick(_ id: String?) {
        model.editDraft { d in
            let from = Self.clock(d.shownZone.flatMap(TimeZone.init(identifier:)) ?? .current), to = Self.clock(id.flatMap(TimeZone.init(identifier:)) ?? .current)
            if d.isNew, let s = to.date(from: from.dateComponents([.year, .month, .day, .hour, .minute], from: d.start)) { d.move(start: s) }
            d.shownZone = id
        }
    }

    // MARK: Video call

    private var always: Bool { model.meetFor.contains(draft.calendarID) }
    private func ways() -> [RowChoice] {
        [RowChoice("Google Meet", symbol: "video") { model.editDraft { $0.addMeet = true } }, .line,
         RowChoice("Always when I add guests on \(calendar?.title ?? "this calendar")", on: always) { if always { model.meetFor.remove(draft.calendarID) } else { model.meetFor.insert(draft.calendarID); if draft.hasOthers { model.editDraft { $0.addMeet = true } } } }]
    }
    @ViewBuilder private var call: some View {
        if let c = draft.call {
            Row("video") {
                HStack(spacing: 4) {
                    Button { model.join(c, as: draft.account, id: model.detail?.id) } label: { Text("Join " + c.kind.rawValue).font(Theme.text(13.5, .semibold)).foregroundStyle(Color(nsColor: Theme.darkInk)).lineLimit(1).padding(.horizontal, 12).frame(height: 26).background(Color.sky, in: .capsule).contentShape(.capsule) }
                        .buttonStyle(.plain).focusable(false).help("Join (\u{2318}J)")
                    Spacer(minLength: 0)
                    IconButton(copied ? "checkmark" : "doc.on.doc", copied ? "Copied" : "Copy link") { copy(c) }
                    if editable, removable(c) { IconButton("xmark", "Remove the call") { remove(c) } }
                }
            }
            Text(short(c.url)).font(Theme.text(12.5)).foregroundStyle(Color.mute).lineLimit(1).truncationMode(.middle).textSelection(.enabled).padding(.leading, 34)
        } else if draft.addMeet {
            Row("video") {
                HStack(spacing: 6) {
                    Text("Google Meet").lineLimit(1).fixedSize().padding(.leading, 6)
                    ViewThatFits(in: .horizontal) {
                        Text("link comes with \(draft.isNew ? "Add event" : "Save")").fixedSize()
                        Text("link follows").fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .font(Theme.text(12.5)).foregroundStyle(Color.mute).lineLimit(1)
                    Spacer(minLength: 0)
                    IconButton("xmark", "No call") { model.editDraft { $0.addMeet = false } }
                }
            }
        } else if editable, draft.inGoogle {
            // With guests and nowhere to meet, one click is enough.
            let offer = draft.hasOthers && draft.location.isEmpty
            Row("video") {
                HStack(spacing: 0) {
                    if offer { Quiet("Add Google Meet?", on: true) { model.editDraft { $0.addMeet = true } }; Spacer(minLength: 0) }
                    Quiet(pick: offer ? "\u{22EF}" : "Video call", name: offer ? "Video call choices" : nil, wide: !offer, menu: ways)
                }
            }
        }
    }
    private func short(_ u: URL) -> String { u.absoluteString.replacingOccurrences(of: "https://", with: "") }
    private func copy(_ c: CallLink) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.url.absoluteString, forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
    }
    /// A link inside the notes is taken out there, by you.
    private func removable(_ c: CallLink) -> Bool { !draft.meet.isEmpty || CallLink.find(draft.url) == c || CallLink.find(draft.location) == c }
    private func remove(_ c: CallLink) {
        model.editDraft { d in if !d.meet.isEmpty { d.meet = ""; d.addMeet = false } else if CallLink.find(d.url) == c { d.url = "" } else { d.location = "" } }
    }

    // MARK: Calendar, busy, reminders

    private func repeats() -> [RowChoice] {
        Repeat.allCases.filter { $0 != .custom || draft.repeats == .custom }.map { r in RowChoice(r.rawValue, on: r == draft.repeats) { model.editDraft { $0.repeats = r } } }
    }
    private func places() -> [RowChoice] {
        var all: [RowChoice] = []
        let mine = Dictionary(grouping: model.calendars.filter { $0.editable || $0.id == draft.calendarID }, by: \.account)
        for account in mine.keys.sorted() {
            if !all.isEmpty { all.append(.line) }
            for c in mine[account] ?? [] {
                all.append(RowChoice(c.title, on: c.id == draft.calendarID, color: c.color) { model.editDraft { d in d.calendarID = c.id; if !d.inGoogle { d.addMeet = false } } })
            }
        }
        return all
    }
    private func busy() -> [RowChoice] {
        [RowChoice("Busy", on: draft.busy) { model.editDraft { $0.busy = true } }, RowChoice("Free", on: !draft.busy) { model.editDraft { $0.busy = false } }]
    }
    private func visibility() -> [RowChoice] {
        Visibility.allCases.map { v in RowChoice(v.name, on: v == draft.visibility) { model.editDraft { $0.visibility = v } } }
    }
    private var mine: [Int] { draft.alerts ?? calendar?.alerts ?? [] }
    private func reminders() -> [RowChoice] {
        let now = mine
        var all: [RowChoice] = []
        for m in [0, 5, 10, 15, 30, 60, 120, 1440, 10_080] where !now.contains(m) {
            all.append(RowChoice(m == 0 ? "When it starts" : Clock.span(m) + " before") { model.editDraft { $0.alerts = (now + [m]).sorted() } })
        }
        if draft.inGoogle, draft.alerts != nil { all.append(.line); all.append(RowChoice("The calendar's usual ones") { model.editDraft { $0.alerts = nil } }) }
        return all
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Circle().fill(Color(hex: model.calendarColor(draft.calendarID))).frame(width: 10, height: 10).frame(width: 18)
                Quiet(pick: calendar?.title ?? "Choose a calendar", name: "Calendar", on: true, wide: true, menu: places)
            }
            Row(nil) {
                HStack(spacing: 2) {
                    Quiet(pick: draft.busy ? "Busy" : "Free", on: true, menu: busy)
                    if draft.inGoogle {
                        Quiet(pick: draft.visibility.name, on: draft.visibility != .usual, menu: visibility)
                    }
                }
            }
            ForEach(mine.sorted(), id: \.self) { m in
                Row(m == mine.min() ? "bell" : nil) {
                    HStack(spacing: 0) {
                        Text(m == 0 ? "When it starts" : Clock.span(m) + " before").padding(.leading, 6)
                        Spacer(minLength: 0)
                        if editable { IconButton("xmark", "Remove this reminder") { model.editDraft { $0.alerts = mine.filter { $0 != m } } } }
                    }
                }
            }
            if editable {
                Row(mine.isEmpty ? "bell" : nil) {
                    Quiet(pick: mine.isEmpty ? "Reminders" : "Add another", name: "Add a reminder", wide: true, menu: reminders)
                }
            }
        }
    }

    private func field(_ symbol: String, _ name: String, _ key: WritableKeyPath<EventDraft, String>, lines: ClosedRange<Int> = 1...3) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Color.mute).frame(width: 18)
            TextField(name, text: bind(key), axis: .vertical).textFieldStyle(.plain).lineLimit(lines).padding(.horizontal, 6)
        }
        .padding(.vertical, 6).lightsUp()
    }
}

/// An icon, or its empty place, and what's in the row.
private struct Row<Content: View>: View {
    let symbol: String?
    @ViewBuilder let content: Content
    init(_ symbol: String?, @ViewBuilder content: () -> Content) { self.symbol = symbol; self.content = content() }
    var body: some View {
        HStack(spacing: 10) {
            Group { if let symbol { Image(systemName: symbol).foregroundStyle(Color.mute) } else { Color.clear.frame(height: 1) } }.frame(width: 18)
            content
        }
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    }
}

/// Words you can click. They're only dim until they say something.
private struct Quiet: View {
    let text: String
    var name: String?
    var on = false, wide = false
    var act: (() -> Void)?
    var menu: (() -> [RowChoice])?
    @State private var over = false
    init(_ text: String, on: Bool = false, act: @escaping () -> Void) { self.text = text; self.on = on; self.act = act }
    init(pick text: String, name: String? = nil, on: Bool = false, wide: Bool = false, menu: @escaping () -> [RowChoice]) { self.text = text; self.name = name; self.on = on; self.wide = wide; self.menu = menu }
    var body: some View {
        let label = Text(text).lineLimit(1).truncationMode(.middle).foregroundStyle(on || over ? Color.white : Color.mute)
            .padding(.horizontal, 6).frame(maxWidth: wide ? .infinity : nil, alignment: .leading).frame(height: 26)
            .background(Color.sky.opacity(over ? 0.12 : 0), in: .rect(cornerRadius: 7))
        Group {
            if let menu { label.opensMenu(name ?? text, height: 26, menu) } else { Button { act?() } label: { label.contentShape(.rect) }.buttonStyle(.plain).focusable(false) }
        }
        .onHover { over = $0 }.help(text)
    }
}

private struct IconButton: View {
    let symbol: String, name: String, act: () -> Void
    @State private var over = false
    init(_ symbol: String, _ name: String, act: @escaping () -> Void) { self.symbol = symbol; self.name = name; self.act = act }
    var body: some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 26).background(Color.sky.opacity(over ? 0.14 : 0), in: .rect(cornerRadius: 7)).contentShape(.rect) }
            .buttonStyle(.plain).focusable(false).foregroundStyle(over ? Color.white : Color.mute).onHover { over = $0 }.help(name).accessibilityLabel(name)
    }
}

extension View {
    /// A soft light behind a row while you point at it or type in it.
    func lightsUp(_ on: Bool = false) -> some View { modifier(LightsUp(on: on)) }
}
private struct LightsUp: ViewModifier {
    let on: Bool
    @State private var over = false
    func body(content: Content) -> some View {
        content.background(Color.sky.opacity(on ? 0.12 : over ? 0.08 : 0), in: .rect(cornerRadius: 8)).onHover { over = $0 }
    }
}
