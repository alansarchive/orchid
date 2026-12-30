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

struct EventEditor: View {
    @Bindable var model: AppModel
    let editable: Bool
    @FocusState private var titleFocused: Bool

    private var draft: EventDraft { model.draft ?? EventDraft(start: Date(), end: Date()) }
    private func bind<T>(_ key: WritableKeyPath<EventDraft, T>) -> Binding<T> {
        Binding(get: { draft[keyPath: key] }, set: { v in model.editDraft { $0[keyPath: key] = v } })
    }
    /// An all-day event's end is shown as its last day.
    private var start: Binding<Date> { Binding(get: { draft.start }, set: { v in model.editDraft { $0.move(start: v) } }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Event title", text: bind(\.title), axis: .vertical)
                .textFieldStyle(.plain).font(Theme.text(22, .semibold)).lineLimit(1...4)
                .focused($titleFocused)
                .onSubmit { model.saveDraft() }

            VStack(alignment: .leading, spacing: 10) {
                Toggle("All day", isOn: bind(\.allDay))
                moment("Starts", start, from: .distantPast)
                moment("Ends", bind(\.end), from: draft.start)
                HStack(spacing: 8) {
                    name("Repeats")
                    Choice(title: draft.repeats.rawValue) {
                        Picker("Repeats", selection: bind(\.repeats)) {
                            ForEach(Repeat.allCases.filter { $0 != .custom || draft.repeats == .custom }, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
            }
            Divider().overlay(Color.line)
            HStack(spacing: 8) {
                name("Calendar")
                Choice(title: model.calendars.first { $0.id == draft.calendarID }?.title ?? "Choose one", color: model.calendarColor(draft.calendarID)) {
                    Picker("Calendar", selection: bind(\.calendarID)) {
                        ForEach(model.calendars.filter { $0.editable || $0.id == draft.calendarID }) { c in
                            Label { Text(c.title) } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(hex: c.color)) }.tag(c.id)
                        }
                    }
                }
            }
            GuestField(model: model, draft: draft, editable: editable)
            PlaceField(text: bind(\.location))
            if draft.inGoogle { meet }
            if !draft.inGoogle || !draft.url.isEmpty { field("link", "Link", \.url) }
            if let link = URL(string: draft.url), link.scheme == "https" { Link("Open link", destination: link).font(Theme.text(13, .semibold)) }
            field("text.alignleft", "Notes", \.notes, lines: 3...12)

            if editable {
                Button { model.saveDraft() } label: { Text(draft.isNew ? "Add event" : "Save").font(Theme.text(14, .semibold)).frame(maxWidth: .infinity).padding(.vertical, 4) }
                    .buttonStyle(.glassProminent).keyboardShortcut(.return, modifiers: .command)
            } else {
                Text("This one belongs to someone else, so it can't be changed here.").font(Theme.text(13)).foregroundStyle(Color.mute)
            }
        }
        .disabled(!editable)
        .onAppear { if draft.isNew { titleFocused = true } }
        .onKeyPress(.escape) { model.closePanel(); return .handled }
    }

    private func name(_ s: String) -> some View { Text(s).foregroundStyle(Color.mute).frame(width: 62, alignment: .leading) }
    /// The day and the time in fields of their own, so neither is cut off.
    private func moment(_ label: String, _ date: Binding<Date>, from: Date) -> some View {
        HStack(spacing: 8) {
            name(label)
            DayField(label: label, date: date, from: from)
            if !draft.allDay {
                let c = Day.calendar.dateComponents([.hour, .minute], from: date.wrappedValue)
                TimeField(label: label, minute: (c.hour ?? 0) * 60 + (c.minute ?? 0)) { m in
                    guard var d = Day.calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date.wrappedValue) else { return }
                    // An end before the start is the next morning.
                    if d <= from { d = Day.calendar.date(byAdding: .day, value: 1, to: d) ?? d }
                    else if date.wrappedValue.timeIntervalSince(from) < 86_400, let sooner = Day.calendar.date(byAdding: .day, value: -1, to: d), sooner > from { d = sooner }
                    date.wrappedValue = d
                }
            }
        }
    }

    @ViewBuilder private var meet: some View {
        if let link = URL(string: draft.meet), link.scheme == "https" {
            Link(destination: link) { Label("Join Google Meet", systemImage: "video").font(Theme.text(13.5, .semibold)) }
        } else {
            Toggle("Add Google Meet", isOn: bind(\.addMeet))
        }
    }

    private func field(_ symbol: String, _ name: String, _ key: WritableKeyPath<EventDraft, String>, lines: ClosedRange<Int> = 1...3) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Color.mute).frame(width: 16)
            TextField(name, text: bind(key), axis: .vertical).textFieldStyle(.plain).lineLimit(lines)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.sky.opacity(0.07), in: .rect(cornerRadius: 10))
    }
}

/// A menu that shows what's chosen, and shortens it when there's no room.
struct Choice<Content: View>: View {
    let title: String
    var color: String?
    @ViewBuilder let content: Content
    @State private var over = false
    var body: some View {
        Menu { content.pickerStyle(.inline).labelsHidden() } label: {
            HStack(spacing: 7) {
                if let color { Circle().fill(Color(hex: color)).frame(width: 9, height: 9) }
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.mute)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color.sky.opacity(over ? 0.16 : 0.09), in: .rect(cornerRadius: 8)).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .onHover { over = $0 }.help(title)
    }
}
