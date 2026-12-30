import SwiftUI

/// A day, picked from a small calendar.
struct DayField: View {
    let label: String
    @Binding var date: Date
    let from: Date
    var zone = TimeZone.current
    private var words: Date.FormatStyle { var f = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day(); f.timeZone = zone; return f }
    @State private var open = false
    @State private var over = false
    /// Closes the calendar that's open, so Esc shuts that and not the event under it.
    static var close: (() -> Void)?
    var body: some View {
        Button { open = true } label: {
            Text(date.formatted(words)).lineLimit(1).fixedSize().monospacedDigit()
                .padding(.horizontal, 6).frame(height: 26)
                .background(Color.sky.opacity(open ? 0.24 : over ? 0.12 : 0), in: .rect(cornerRadius: 7)).contentShape(.rect)
        }
        .buttonStyle(.plain).focusable(false).onHover { over = $0 }
        .accessibilityLabel("\(label) on \(date.formatted(date: .complete, time: .omitted))")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            DatePicker(label, selection: Binding(get: { date }, set: { date = $0; open = false }), in: from..., displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().environment(\.font, nil).environment(\.timeZone, zone).padding(10)
                .onAppear { Self.close = { open = false } }.onDisappear { Self.close = nil }
        }
    }
}

/// What's typed in a field but not taken yet. Saving takes it first, however it's done, and closing drops it.
@MainActor enum Typing {
    static var open: [UUID: (Bool) -> Void] = [:]
    static func finish(_ keep: Bool) { let all = open.values; open = [:]; for f in all { f(keep) } }
}

/// A time you type, in any of the usual ways: 9, 930, 9:30, 9:30 pm, 21:30. The arrows go a quarter of an hour.
struct TimeField: View {
    let label: String
    let minute: Int
    let set: (Int) -> Void
    @State private var id = UUID()
    /// Only while something is typed. Otherwise the field shows the event's own time, so it's never out of date.
    @State private var typed: String?
    @State private var over = false
    @FocusState private var typing: Bool
    private var shown: String { typed ?? Clock.short(minute) }
    var body: some View {
        TextField(label, text: Binding(get: { shown }, set: { if $0 != shown { typed = $0; Typing.open[id] = take } }))
            .textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.center).monospacedDigit().focused($typing)
            .frame(width: Clock.uses24 ? 42 : 66).padding(.horizontal, 5).frame(height: 26)
            .background(Color.sky.opacity(typing ? 0.24 : over ? 0.12 : 0), in: .rect(cornerRadius: 7))
            .onHover { over = $0 }
            .onChange(of: minute) { if typing, typed == nil { selectAll() } }
            .onChange(of: typing) { if typing { selectAll() } else { take(true) } }
            .onSubmit { typing = false }
            .onExitCommand { take(false); typing = false }
            .onKeyPress(.upArrow) { step(15) }
            .onKeyPress(.downArrow) { step(-15) }
            .onDisappear { Typing.open[id] = nil }
            .accessibilityLabel(label + " at")
    }
    private func selectAll() { DispatchQueue.main.async { if typing { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) } } }
    private func take(_ keep: Bool) {
        Typing.open[id] = nil
        guard let t = typed else { return }
        typed = nil
        if keep, let m = Self.read(t, near: minute) { set(m) }
    }
    private func step(_ by: Int) -> KeyPress.Result {
        let m = ((Self.read(shown, near: minute) ?? minute) + by + 1440) % 1440
        take(false); set(m)
        return .handled
    }
    /// With no AM or PM and a 12-hour clock, the half of the day it's in now stays.
    static func read(_ text: String, near: Int) -> Int? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        let late = t.contains("p"), early = t.contains("a")
        let parts = t.split(whereSeparator: { !$0.isNumber }).map(String.init)
        guard let first = parts.first, first.count <= 4 else { return nil }
        var h: Int, m = 0
        if parts.count > 1, parts[1].count <= 2 { h = Int(first) ?? 99; m = Int(parts[1]) ?? 99 }
        else if first.count > 2 { h = Int(first.dropLast(2)) ?? 99; m = Int(first.suffix(2)) ?? 99 }
        else { h = Int(first) ?? 99 }
        guard h < 24 || (h == 24 && m == 0), m < 60 else { return nil }
        if late, h < 12 { h += 12 } else if early, h == 12 { h = 0 }
        else if !late, !early, !Clock.uses24, h > 0, h <= 12 { h = h % 12 + (near >= 720 ? 12 : 0) }
        return (h % 24) * 60 + m
    }
}
