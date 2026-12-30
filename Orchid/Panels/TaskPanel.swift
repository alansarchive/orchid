import AppKit
import SwiftUI

struct TaskPanel: View {
    @Bindable var model: AppModel
    /// Areas you opened or folded yourself. The others open when something in them is planned or due today.
    @AppStorage("foldedAreas") private var folded = ""
    @AppStorage("openedAreas") private var opened = ""
    /// Folded while a filter is on, which lasts until it changes.
    @State private var tucked: Set<String> = []
    @State private var tight = false

    private var today: Int { model.today }
    private var open: [OrchidTask] { model.data.tasks.filter { !$0.isDone } }
    private var focusDay: Int { model.dayOpen ? model.selected : today }
    private func late(_ t: OrchidTask) -> Bool { min(t.day ?? .max, t.due ?? .max) < today }
    private func isToday(_ t: OrchidTask) -> Bool { t.day == today || t.due == today }
    private func passes(_ t: OrchidTask) -> Bool {
        switch model.filter { case .all: return true; case .today: return isToday(t); case .past: return late(t); case .untimed: return t.minutes == 0 }
    }

    var body: some View {
        let open = open, dated = open.filter(isToday), byArea = Dictionary(grouping: open.filter(passes), by: \.area)
        let counts: [TaskFilter: Int] = [.all: open.count, .today: dated.count, .past: open.filter(late).count, .untimed: open.filter { $0.minutes == 0 }.count]
        let done = model.filter == .all || model.filter == .today ? model.data.tasks.filter { t in t.doneAt.map { Day.split($0).day == today } ?? false } : []
        VStack(spacing: 0) {
            FilterBar(model: model, counts: counts) { model.filter = $0; tucked = [] }
            .padding(4).blueGlass(.capsule).padding(.horizontal, 10).padding(.top, 8)
            if focusDay >= today { FreeLine(model: model, day: focusDay).padding(.top, 9) }

            ScrollView {
                // Not a lazy stack: that one can go on measuring its rows forever when many change at once. Long lists come a piece at a time instead.
                VStack(alignment: .leading, spacing: 0) {
                    if model.filter == .today {
                        // One list, in the order of the day.
                        rows("today", dated.sorted { ($0.start ?? .max, $0.title) < ($1.start ?? .max, $1.title) })
                        if dated.isEmpty { note("Nothing planned for today yet. Set a task\u{2019}s day to today and it shows here.") }
                    } else {
                        let waiting = model.filter == .all && focusDay >= today ? open.filter { $0.day == focusDay && ($0.start == nil || $0.minutes == 0) } : []
                        if !waiting.isEmpty {
                            ListHead(name: "Needs a time", count: waiting.count, color: Color(hex: "#ffd166"), ink: Color(hex: "#ffe1a0"))
                            rows("waiting", waiting)
                        }
                        ForEach(model.data.areas.filter(\.task)) { area in
                            let list = (byArea[area.key] ?? []).sorted { ($0.day ?? $0.due ?? .max) < ($1.day ?? $1.due ?? .max) }
                            if model.filter == .all || !list.isEmpty { AreaSection(model: model, area: area, tasks: list, folded: fold(area.key)) }
                        }
                        if model.filter != .all, byArea.isEmpty { note(model.filter == .past ? "Nothing is behind." : "Every task has a time.") }
                    }
                    if !done.isEmpty {
                        ListHead(name: "Done today", count: done.count, color: Color.sky, ink: Color.mute)
                        rows("done", done)
                    }
                    if let p = model.craft.problem { Text(p).font(Theme.text(13)).foregroundStyle(Color(hex: "#ff9db8")).padding(12) }
                    if model.data.tasks.isEmpty { note("Press + on an area to add a task, or connect Craft in Settings, under Accounts.") }
                }
                .padding(EdgeInsets(top: 5, leading: 8, bottom: 40, trailing: 8))
            }
            .scrollIndicators(.never)
        }
        .environment(\.tightPanel, tight)
        .onGeometryChange(for: Bool.self) { $0.size.width < 343 } action: { tight = $0 }
    }

    /// The same task can be in two lists, so each row is known by its list as well.
    private func rows(_ list: String, _ tasks: [OrchidTask]) -> some View { RowList(model: model, name: list, tasks: tasks).id(list) }
    private func note(_ t: String) -> some View { Text(t).font(Theme.text(13)).foregroundStyle(Color.mute).fixedSize(horizontal: false, vertical: true).padding(12) }

    private func fold(_ key: String) -> Binding<Bool> {
        func has(_ list: String) -> Bool { list.split(separator: ",").contains(Substring(key)) }
        func with(_ list: String, _ on: Bool) -> String { (list.split(separator: ",").map(String.init).filter { $0 != key } + (on ? [key] : [])).sorted().joined(separator: ",") }
        return Binding(get: {
            if model.filter != .all { return tucked.contains(key) }
            return has(folded) || (!has(opened) && !model.data.tasks.contains { $0.area == key && !$0.isDone && isToday($0) })
        }, set: { on in
            if model.filter != .all { if on { tucked.insert(key) } else { tucked.remove(key) }; return }
            folded = with(folded, on); opened = with(opened, !on)
        })
    }
}

/// The panel is narrower than it normally is. A yes or no, so that resizing it doesn't go through every row at every step.
extension EnvironmentValues { @Entry var tightPanel = false }

private struct FilterBar: View {
    let model: AppModel, counts: [TaskFilter: Int], pick: (TaskFilter) -> Void
    @Environment(\.tightPanel) private var tight
    var body: some View {
        HStack(spacing: 0) { ForEach(TaskFilter.allCases, id: \.self) { f in FilterButton(name: f.rawValue, count: counts[f] ?? 0, on: model.filter == f, tight: tight) { pick(f) } } }
    }
}

private struct FilterButton: View {
    let name: String, count: Int, on: Bool, tight: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(name).font(Theme.text(13.5, on ? .semibold : .regular))
                if count > 0, !tight { Text("\(count)").font(Theme.text(12)).monospacedDigit().opacity(0.7) }
            }
            .lineLimit(1).fixedSize().foregroundStyle(on || over ? Color.white : Color.mute)
            .frame(maxWidth: .infinity, minHeight: 30).background(Color.sky.opacity(on ? 0.2 : over ? 0.12 : 0), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).focusable(false).onHover { over = $0 }.accessibilityLabel(name)
    }
}

/// What's left of the day after what's planned.
private struct FreeLine: View {
    let model: AppModel, day: Int
    var body: some View {
        let r = model.room(day)
        let free = r.free > 0 ? Clock.length(r.free) + " free" : r.planned > 0 && r.over == 0 ? "Fully planned" : "No free time"
        let planned = r.planned > 0 ? Clock.length(r.planned) + " planned" : nil, over = r.over > 0 ? Clock.length(r.over) + " won\u{2019}t fit" : nil
        // In a small panel the least urgent part goes, never half a word.
        ViewThatFits(in: .horizontal) {
            line(free, planned, over)
            line(free, over == nil ? planned : nil, over)
            line(free, nil, nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(Theme.text(13.5)).monospacedDigit().lineLimit(1).padding(.horizontal, 18)
        .help([free, planned, over].compactMap { $0 }.joined(separator: ", "))
    }
    private func line(_ free: String, _ planned: String?, _ over: String?) -> some View {
        HStack(spacing: 8) {
            Text(free).fontWeight(.semibold).foregroundStyle(.white)
            if let planned { Text(planned).foregroundStyle(Color.mute) }
            if let over { Text(over).foregroundStyle(Color(hex: "#ff9db8")) }
        }
        .fixedSize()
    }
}

private struct ListHead: View {
    let name: String, count: Int, color: Color, ink: Color
    var body: some View {
        HStack { Text(name); Text("\(count)").opacity(0.8) }.font(Theme.text(13, .semibold)).foregroundStyle(ink)
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).background(color.opacity(0.13), in: .rect(cornerRadius: 9)).padding(.top, 5)
    }
}

/// Rows of tasks, 30 at first and more when asked.
private struct RowList: View {
    let model: AppModel, name: String, tasks: [OrchidTask]
    @State private var most = 30
    @State private var over = false
    private struct Listed: Identifiable { let id: String, task: OrchidTask }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(tasks.prefix(most).map { Listed(id: name + $0.id.uuidString, task: $0) }) { TaskRow(model: model, task: $0.task) }
            if tasks.count > most {
                Button { most += 30 } label: { Text("Show \(min(30, tasks.count - most)) more of \(tasks.count - most)").font(Theme.text(12.5, .medium)).foregroundStyle(over ? .white : Color.mute).padding(.horizontal, 32).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(.rect) }
                    .buttonStyle(.plain).focusable(false).onHover { over = $0 }
            }
        }
    }
}

/// An area's name and its tasks.
struct AreaSection: View {
    let model: AppModel
    let area: Area
    let tasks: [OrchidTask]
    @Binding var folded: Bool
    @State private var adding = false
    @State private var over = false
    @State private var title = ""
    @FocusState private var typing: Bool

    @ViewBuilder var body: some View {
        let color = Color(hex: area.color), open = !folded && (!tasks.isEmpty || adding)
        HStack(spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.18)) { folded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.mute).rotationEffect(.degrees(open ? 90 : 0)).opacity(tasks.isEmpty ? 0 : 1)
                    RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 8, height: 8)
                    Text(area.name).lineLimit(1)
                    Text(tasks.isEmpty ? "No next task" : "\(tasks.count)").foregroundStyle(Color.mute).fontWeight(.medium).fixedSize()
                    Spacer(minLength: 0)
                    let time = tasks.reduce(0) { $0 + $1.minutes }
                    if time > 0 { Text(Clock.length(time)).foregroundStyle(Color.mute).fontWeight(.medium).monospacedDigit().fixedSize() }
                }
                .padding(.leading, 9).frame(height: 30).contentShape(.rect)
            }
            .buttonStyle(.plain).focusable(false)
            Button { folded = false; adding = true; typing = true } label: { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.mute).frame(width: 30, height: 30).contentShape(.rect) }
                .buttonStyle(.plain).focusable(false).help("Add a task to \(area.name)")
        }
        .font(Theme.text(13, .semibold))
        .background(color.opacity(over ? 0.21 : 0.13), in: .rect(cornerRadius: 9))
        .onHover { over = $0 }
        .padding(.top, 5)
        if open {
            RowList(model: model, name: area.key, tasks: tasks)
            if adding {
                TextField("New task", text: $title).textFieldStyle(.plain).focused($typing).padding(.horizontal, 32).frame(height: 34)
                    .onSubmit { model.addTask(title, area: area.key); if title.isEmpty { adding = false }; title = "" }
                    .onExitCommand { adding = false; title = "" }
                    .onChange(of: typing) { if !typing { model.addTask(title, area: area.key); title = ""; adding = false } }
            }
        }
    }
}

struct TaskRow: View {
    let model: AppModel
    let task: OrchidTask
    @Environment(\.tightPanel) private var tight
    @State private var over = false
    @State private var overTick = false
    @State private var overTitle = false
    @State private var overChip: String?

    /// Goes down a little when pressed.
    private struct Dip: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.85 : 1).animation(.spring(duration: 0.2, bounce: 0.4), value: configuration.isPressed) }
    }

    var body: some View {
        let color = Color(hex: model.area(task.area).color)
        HStack(alignment: .top, spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.2)) { model.toggle(task.id) } } label: {
                ZStack {
                    Circle().fill(color.opacity(overTick ? 0.35 : 0))
                    Circle().strokeBorder(color.opacity(0.8), lineWidth: 1.7)
                    if task.isDone { Circle().fill(color); Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color.darkInk) }
                }
                .frame(width: 17, height: 17).scaleEffect(overTick ? 1.12 : 1).animation(.spring(duration: 0.2, bounce: 0.45), value: overTick)
                .frame(width: 32, height: 30).contentShape(.rect)
            }
            .buttonStyle(Dip()).onHover { overTick = $0 }.focusable(false).accessibilityLabel(task.isDone ? "Mark not done" : "Mark done")
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).strikethrough(task.isDone).underline(overTitle && !task.isDone, color: Color.sky.opacity(0.5)).foregroundStyle(task.isDone ? Color.mute : .white).padding(.top, 5).onHover { overTitle = $0 }.frame(maxWidth: .infinity, alignment: .leading)
                // In a small panel what's set is one line, and the buttons come when you're on the row.
                if tight, !over {
                    Text(set).font(Theme.text(12.5)).monospacedDigit().foregroundStyle(Color.mute).lineLimit(1).frame(height: 23)
                } else if tight {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 3) { first; second }
                        VStack(alignment: .leading, spacing: 3) { HStack(spacing: 3) { first }; HStack(spacing: 3) { second } }
                    }
                } else { HStack(spacing: 3) { first; second } }
            }
        }
        .padding(EdgeInsets(top: 3, leading: 0, bottom: 6, trailing: 6))
        .background(Color.sky.opacity(over ? 0.08 : 0), in: .rect(cornerRadius: 9))
        .onHover { over = $0 }
        .contextMenu {
            if task.craft == nil { Button("Delete Task", role: .destructive) { model.deleteTask(task.id) } }
            else { Button("Drop Task") { model.drop(task.id) } }
        }
    }

    /// What's set, in a few words: "1h · tmrw · due Dec 27".
    private var set: AttributedString {
        var all: [AttributedString] = []
        func add(_ t: String, _ late: Bool = false) { var a = AttributedString(t); if late { a.foregroundColor = Color(hex: "#ff9db8") }; all.append(a) }
        if task.minutes > 0 { add(Clock.length(task.minutes)) }
        if let d = task.day { add(name(d), d < model.today) }
        if let d = task.due { add("due " + name(d), d < model.today) }
        if let s = task.start { add(Clock.short(s)) }
        if all.isEmpty { add("No time") }
        return all.dropFirst().reduce(all[0]) { $0 + AttributedString(" \u{00b7} ") + $1 }
    }
    @ViewBuilder private var first: some View {
        chip(task.minutes == 0 ? "Time" : Clock.length(task.minutes), set: task.minutes > 0) {
            lengths
        }
        chip(task.day.map(name) ?? "Day", set: task.day != nil, late: (task.day ?? .max) < model.today) { days(task.day) { d in model.change(task.id) { $0.day = d; $0.start = nil } } }
    }
    @ViewBuilder private var second: some View {
        chip(task.due.map { "due " + name($0) } ?? "Due", set: task.due != nil, late: (task.due ?? .max) < model.today) { days(task.due) { d in model.change(task.id) { $0.due = d } } }
        if let day = task.day {
            chip(task.start.map(Clock.short) ?? "Start", set: task.start != nil) {
                starts(day)
            }
        }
    }

    private func name(_ day: Int) -> String {
        switch day - model.today { case 0: return "today"; case 1: return "tmrw"; case -1: return "yesterday"; default: return Day.date(day).formatted(.dateTime.month(.abbreviated).day()) }
    }
    private var lengths: [RowChoice] {
        var all: [RowChoice] = []
        for m in [15, 20, 30, 45, 60, 90, 120, 180] { all.append(RowChoice(Clock.length(m), on: m == task.minutes) { model.change(task.id) { $0.minutes = m } }) }
        if task.minutes > 0 { all.append(.line); all.append(RowChoice("No time") { model.change(task.id) { $0.minutes = 0 } }) }
        return all
    }
    private func starts(_ day: Int) -> [RowChoice] {
        var all: [RowChoice] = []
        for m in stride(from: 480, to: 1440, by: 30) { all.append(RowChoice(Clock.short(m), on: m == task.start) { model.change(task.id) { $0.start = m }; model.need(day...day) }) }
        if task.start != nil { all.append(.line); all.append(RowChoice("Take off the calendar") { model.change(task.id) { $0.start = nil } }) }
        return all
    }
    private func days(_ now: Int?, _ pick: @escaping (Int?) -> Void) -> [RowChoice] {
        var all: [RowChoice] = []
        for i in 0..<14 {
            let d = model.today + i, name = i == 0 ? "Today" : i == 1 ? "Tomorrow" : Day.date(d).formatted(.dateTime.weekday().month(.abbreviated).day())
            all.append(RowChoice(name, on: now == d) { pick(d) })
        }
        // Craft has no known way to take a date off again.
        if task.craft == nil { all.append(.line); all.append(RowChoice("None") { pick(nil) }) }
        return all
    }
    /// The menu is only made when it's opened. A menu of SwiftUI's own is a good deal of work for every row, whenever the panel changes size.
    private func chip(_ text: String, set: Bool, late: Bool = false, menu: @escaping () -> [RowChoice]) -> some View {
        let on = overChip == text, back: Double = on ? 0.24 : set ? 0.12 : 0
        let ink: Color = late ? Color(hex: "#ff9db8") : set || on ? .white : Color.mute.opacity(0.8)
        return Text(text).font(Theme.text(12.5, .medium)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(ink)
            .padding(.horizontal, 7).frame(height: 23)
            .background(Color.sky.opacity(back), in: .rect(cornerRadius: 7))
            .onHover { overChip = $0 ? text : overChip == text ? nil : overChip }
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.sky.opacity(set ? 0 : 0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .contentShape(.rect)
            .onTapGesture(coordinateSpace: .local) { p in
                // Right under the button, wherever in it you clicked.
                let m = NSEvent.mouseLocation
                RowMenu.open(menu(), at: NSPoint(x: m.x - p.x, y: m.y - (23 - p.y) - 4))
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(text).accessibilityAddTraits(.isButton)
            .accessibilityAction { RowMenu.open(menu(), at: NSEvent.mouseLocation) }
    }
}

/// A menu made at the moment it opens.
private struct RowChoice {
    var title: String, on = false, act: () -> Void = {}
    init(_ title: String, on: Bool = false, act: @escaping () -> Void) { self.title = title; self.on = on; self.act = act }
    static var line: RowChoice { RowChoice("-") {} }
}
@MainActor private final class RowMenu: NSObject {
    private let choices: [RowChoice]
    private init(_ c: [RowChoice]) { choices = c }
    static func open(_ choices: [RowChoice], at point: NSPoint) {
        let menu = NSMenu(), me = RowMenu(choices)
        menu.autoenablesItems = false
        for (i, c) in choices.enumerated() {
            if c.title == "-" { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: c.title, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = me; item.tag = i; item.state = c.on ? .on : .off
            menu.addItem(item)
        }
        menu.appearance = NSAppearance(named: .darkAqua)
        // After the click is over, and belonging to the window, so VoiceOver finds it too.
        DispatchQueue.main.async {
            // popUp returns once it's closed, so `me` lives long enough.
            withExtendedLifetime(me) {
                if let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView {
                    _ = menu.popUp(positioning: nil, at: view.convert(window.convertPoint(fromScreen: point), from: nil), in: view)
                } else { _ = menu.popUp(positioning: nil, at: point, in: nil) }
            }
        }
    }
    @objc private func pick(_ item: NSMenuItem) { choices[item.tag].act() }
}
