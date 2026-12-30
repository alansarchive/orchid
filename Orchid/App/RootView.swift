import SwiftUI
import AppKit

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            WindowGlass().ignoresSafeArea()
            Stage(model: model, revision: model.revision, selected: model.selected, sidebar: model.sidebarShown, chat: model.chatShown, panel: model.panelShown, width: model.panelWidth, view: model.view, month: model.month, day: model.dayOpen)
            if model.place == .back { PageRoom(lead: model.lead) { BackPage(model: model) }.transition(.opacity) }
            if model.place == .ahead { PageRoom(lead: model.lead) { AheadPage(model: model) }.transition(.opacity) }
            if model.place == .context { PageRoom(lead: model.lead) { ContextPage(model: model) }.transition(.opacity) }
            if !model.sidebarShown { SidebarEdge(model: model) }
            if model.ahead.looking != nil { LookAhead(model: model).transition(.opacity).zIndex(9) }
            if model.helpShown { HelpCard(model: model).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading) }
            if model.updater.asking, !model.presenting { UpdateCard(model: model).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).transition(.opacity) }
            if let t = model.asking, !model.presenting { TookPill(model: model, task: t).id(t.id).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).transition(.move(edge: .bottom).combined(with: .opacity)) }
            if model.presenting { PresentView(model: model).transition(.identity).zIndex(10) }
        }
        .ignoresSafeArea()
        .orchidStyle()
        .preferredColorScheme(.dark)
        .background(WindowSetup(peek: model.sidebarPeek && !model.sidebarShown, away: model.presenting))
        .confirmationDialog(model.question?.new == nil ? "Delete a repeating event" : "Change a repeating event",
                            isPresented: Binding(get: { model.question != nil }, set: { if !$0 { model.answer(nil) } })) {
            Button("Just this one") { model.answer(.this) }
            Button("This and later ones") { model.answer(.following) }
            Button("All of them") { model.answer(.all) }
            Button("Cancel", role: .cancel) { model.answer(nil) }
        }
        .background(Color.clear.confirmationDialog(model.mail?.title ?? "", isPresented: Binding(get: { model.mail != nil }, set: { if !$0 { model.answerMail(nil) } })) {
            Button("Send email") { model.answerMail(true) }
            Button("Save without emailing") { model.answerMail(false) }
            Button("Go back", role: .cancel) { model.answerMail(nil) }
        })
        .alert("Orchid", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") { model.problem = nil }
        } message: { Text(model.problem ?? "") }
        .background(Color.clear.alert("Updates", isPresented: Binding(get: { model.updater.word != nil }, set: { if !$0 { model.updater.word = nil } })) {
            Button("OK") { model.updater.word = nil }
        } message: { Text(model.updater.word ?? "") })
    }
}

/// Holds Back or Ahead beside the sidebar. The page is only moved during the slide, at its full width,
/// and laid out again once: at the start when it gets wider, at the end when it gets narrower.
struct PageRoom<Page: View>: View {
    /// The room at its left.
    let lead: CGFloat
    @ViewBuilder let page: Page
    @State private var tight: CGFloat?
    var body: some View {
        page
            .padding(EdgeInsets(top: Theme.gap, leading: Theme.gap, bottom: Theme.gap, trailing: tight ?? lead))
            .transaction(value: tight) { $0.animation = nil }
            .geometryGroup()
            .offset(x: lead - Theme.gap)
            .task(id: lead) {
                if lead > (tight ?? lead) { try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return } }
                if tight != lead { tight = lead }
            }
    }
}

extension View {
    /// See-through blue glass with a thin light rim, as on the planner's toolbar.
    func blueGlass<S: InsettableShape>(_ shape: S) -> some View {
        glassEffect(.clear.tint(Color(nsColor: Theme.glass)), in: shape).overlay(shape.strokeBorder(Color.sky.opacity(0.22)).allowsHitTesting(false))
    }
    /// The type and colours everything starts from.
    func orchidStyle() -> some View { font(Theme.text(14)).foregroundStyle(Color.ink).tint(Color.sky) }
}

struct Toolbar: View {
    let model: AppModel

    // Made once: they're slow to set up, and this is read with every day that goes by.
    private static func formatter(_ t: String) -> DateFormatter { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate(t); return f }
    private static let months = formatter("MMMM yyyy"), days = formatter("MMMM d yyyy")
    private static let spans: DateIntervalFormatter = { let i = DateIntervalFormatter(); i.dateTemplate = "MMM d"; return i }()

    private var title: String {
        if model.view == .month { return Self.months.string(from: Day.date(model.month)) }
        if model.dayOpen { return Self.days.string(from: Day.date(model.selected)) }
        return Self.spans.string(from: Day.date(model.visible.lowerBound), to: Day.date(model.visible.upperBound))
    }

    var body: some View {
        HStack(spacing: 2) {
            if !model.tightBar { Text(title).font(Theme.text(14, .semibold)).lineLimit(1).fixedSize().padding(.leading, 10).padding(.trailing, 6) }
            PillButton(symbol: "chevron.left", help: "Back ([)") { model.page(-1) }
            PillButton("Today", help: "Today (T)") { model.goToday() }
            PillButton(symbol: "chevron.right", help: "Forward (])") { model.page(1) }
            Bar()
            PillButton("Week", on: model.view == .week, help: "Week (W)") { model.show(.week) }
            PillButton("Month", on: model.view == .month, help: "Month (M)") { model.show(.month) }
            Bar()
            PillButton("Tasks", on: model.tasksShown, help: "Tasks (S)") { model.toggleTasks() }
        }
        .padding(4)
        .blueGlass(.capsule)
    }

    private struct Bar: View {
        var body: some View { Rectangle().fill(Color.sky.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 4) }
    }
}

struct PillButton: View {
    var title: String?
    var symbol: String?
    var on = false
    var help = ""
    var action: () -> Void
    @State private var over = false

    init(_ title: String, on: Bool = false, help: String = "", action: @escaping () -> Void) { self.title = title; self.on = on; self.help = help; self.action = action }
    init(symbol: String, help: String, action: @escaping () -> Void) { self.symbol = symbol; self.help = help; self.action = action }

    var body: some View {
        Button(action: action) {
            Group {
                if let title { Text(title).font(Theme.text(13.5, on ? .semibold : .regular)).fixedSize() }
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
            }
            .foregroundStyle(on || over ? Color.white : Color.mute)
            .padding(.horizontal, symbol == nil ? 11 : 0)
            .frame(minWidth: 30, minHeight: 30)
            .background(Color.sky.opacity(on ? 0.2 : over ? 0.12 : 0), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { over = $0 }
        .help(help)
        .accessibilityLabel(title ?? help)
    }
}

/// Now, next and the time left, over today when it's open.
struct DayLine: View {
    let model: AppModel
    var body: some View {
        if model.selected == model.today {
            let pair = model.nowAndNext(), room = model.room(model.today)
            HStack(spacing: 0) {
                if let now = pair.now { LinePart(label: "Now", title: now.title, time: "until " + Clock.short(now.end)) { show(now) } }
                else { LinePart(label: "Now", title: "Open", time: pair.next.map { "until " + Clock.short($0.start) } ?? "", action: nil) }
                if let next = pair.next { rule; LinePart(label: "Next", title: next.title, time: Clock.short(next.start)) { show(next) } }
                rule
                Text(room.over > 0 ? Clock.length(room.over) + " won’t fit" : room.free > 0 ? Clock.length(room.free) + " free left" : "No free time left")
                    .foregroundStyle(room.over > 0 ? Color(hex: "#ff9db8") : Color.mute).monospacedDigit().fixedSize().padding(.horizontal, 11)
            }
            .padding(.horizontal, 6).frame(height: 40)
            .blueGlass(.capsule)
        }
    }
    private var rule: some View { Rectangle().fill(Color.sky.opacity(0.2)).frame(width: 1, height: 18).padding(.horizontal, 2) }
    private func show(_ b: Block) { model.dayGrid?.scroll(to: b.start); model.open(b) }

    private struct LinePart: View {
        let label: String, title: String, time: String
        let action: (() -> Void)?
        @State private var over = false
        var body: some View {
            Button { action?() } label: {
                HStack(spacing: 7) {
                    Text(label).font(Theme.text(14, .semibold)).foregroundStyle(Color.sky)
                    Text(title).font(Theme.text(14, .semibold)).foregroundStyle(.white).lineLimit(1).frame(maxWidth: 220).fixedSize()
                    if !time.isEmpty { Text(time).foregroundStyle(Color.mute).monospacedDigit().fixedSize() }
                }
                .padding(.horizontal, 11).frame(height: 30)
                .background(Color.sky.opacity(over && action != nil ? 0.12 : 0), in: .capsule).contentShape(.capsule)
            }
            .buttonStyle(.plain).focusable(false).disabled(action == nil).onHover { over = $0 }
        }
    }
}

struct AccessNote: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("Orchid can't see your calendars yet").font(Theme.text(18, .semibold))
            Text("Turn it on in System Settings, under Privacy & Security, then Calendars.").foregroundStyle(Color.mute)
            Button("Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) }
                .buttonStyle(.glassProminent)
        }
        .padding(28).glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

// MARK: Sidebar

struct Sidebar: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 6) {
            Spacer().frame(height: 54)
            SideButton("clock.arrow.circlepath", "Back (1)", on: model.place == .back) { model.openBack() }
            SideButton("calendar", "Calendar (2)", on: model.place == .now) { if model.place == .now { model.goToday() } else { model.place = .now } }
            SideButton("binoculars", "Ahead (3)", on: model.place == .ahead) { model.openAhead() }
            SideButton("text.book.closed", "Context (4)", on: model.place == .context) { model.openContext() }
            SideButton("sparkles", "Orion (C)", on: false) { if model.chatShown { model.closeChat() } else { model.openChat() } }
            Spacer()
            if model.updater.state == .ready, !model.updater.asking { SideButton("arrow.down.circle.fill", "Update Orchid") { model.updater.asking = true } }
            SideButton("arrow.clockwise", "Refresh (R)", turns: model.refreshes) { model.refreshes += 1; model.reload() }
            SideButton("sidebar.left", model.sidebarShown ? "Hide sidebar (⌘S)" : "Keep sidebar (⌘S)") { model.toggleSidebar() }
            SideButton("keyboard", "Shortcuts (?)") { model.helpShown.toggle() }
            SettingsLink { SideIcon(symbol: "gearshape", tip: "Settings (⌘,)", on: false) }.buttonStyle(.plain).focusable(false).accessibilityLabel("Settings")
        }
        .padding(.bottom, 12)
        .frame(width: Theme.sidebar)
        .frame(maxHeight: .infinity)
    }
}

struct SideButton: View {
    let symbol: String, name: String, on: Bool, turns: Int, action: () -> Void
    init(_ symbol: String, _ name: String, on: Bool = false, turns: Int = 0, action: @escaping () -> Void) { self.symbol = symbol; self.name = name; self.on = on; self.turns = turns; self.action = action }
    var body: some View {
        Button(action: action) { SideIcon(symbol: symbol, tip: name, on: on, turns: turns) }.buttonStyle(.plain).focusable(false).accessibilityLabel(name)
    }
}

struct SideIcon: View {
    let symbol: String, tip: String, on: Bool
    var turns = 0
    @State private var over = false
    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .regular))
            .rotationEffect(.degrees(Double(turns) * 360)).animation(.linear(duration: 0.8), value: turns)
            .foregroundStyle(on ? Color.sky : over ? .white : Color.mute.opacity(0.8))
            .frame(width: 38, height: 38)
            .background(Color.sky.opacity(on ? 0.16 : over ? 0.1 : 0), in: .rect(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.sky.opacity(on ? 0.22 : 0)))
            // The page you're on has a lit mark at the window's edge.
            .overlay(alignment: .leading) { if on { UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3).fill(Color.sky).frame(width: 3, height: 16).shadow(color: .sky, radius: 5).offset(x: -(Theme.sidebar - 38) / 2) } }
            .contentShape(.rect(cornerRadius: 11))
            .overlay(alignment: .leading) {
                Text(tip).font(Theme.text(13, .medium)).foregroundStyle(.white).fixedSize()
                    .padding(.horizontal, 9).frame(height: 27)
                    .background(Color(nsColor: Theme.raised).opacity(0.94), in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.sky.opacity(0.25)))
                    .offset(x: over ? 50 : 46).opacity(over ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
            }
            .animation(.easeOut(duration: 0.12), value: over)
            .onHover { over = $0 }
    }
}

/// With the sidebar away, the left edge brings it back over the calendar while the mouse is there.
struct SidebarEdge: View {
    @Bindable var model: AppModel
    @State private var over = false
    @State private var wait: Task<Void, Never>?

    /// A moment before it comes out, so passing by doesn't bring it, and a little longer before it leaves.
    private func peek(_ on: Bool) {
        wait?.cancel()
        wait = Task {
            try? await Task.sleep(for: .milliseconds(on ? 70 : 220))
            // Toggled in the meantime: there's nothing to bring out any more.
            guard !Task.isCancelled, !(on && model.sidebarShown) else { return }
            withAnimation(.snappy(duration: on ? 0.15 : 0.12)) { model.sidebarPeek = on }
        }
    }
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(over ? Color.sky : Color.sky.opacity(0.45)).frame(width: 4, height: 44).scaleEffect(y: over ? 1.3 : 1).animation(.easeOut(duration: 0.15), value: over).padding(.leading, 2)
                .frame(width: 10).frame(maxHeight: .infinity, alignment: .center).contentShape(.rect)
                .onTapGesture { wait?.cancel(); model.toggleSidebar() }
                .onHover { over = $0 }
            if model.sidebarPeek {
                Sidebar(model: model)
                    .glassEffect(.regular.tint(Color(nsColor: Theme.glass)), in: .rect(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.sky.opacity(0.22)).allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.3), radius: 16, y: 4)
                    .padding(Theme.gap)
                    .transition(.move(edge: .leading))
            }
        }
        .frame(maxHeight: .infinity)
        // One place to watch, the edge and the sidebar together: with two, the sidebar coming over the edge told the edge the mouse had left.
        .contentShape(.rect)
        .onHover { peek($0) }
        .onDisappear { wait?.cancel() }
    }
}

struct HelpCard: View {
    let model: AppModel
    private let rows = [("Drag", "Make an event on empty time, move one, or pull its edge"), ("Click", "Open an event or task on the right"), ("Space", "Open or close the day under your mouse"),
                        ("Red line", "Click it, or press Space on it, for Present"), ("T  W  M", "Today, week, month"), ("[  ]", "Back and forward"), ("← →", "Move between days"),
                        ("↑ ↓", "Scroll the hours"), ("S", "Tasks"), ("C", "Chat with Orion"), ("D", "Dictate to Orion, or ⌘D while you type"), ("4", "What Orion knows"), ("P", "Hide or show the plan on the selected day"), ("⌘S", "Sidebar"), ("⌘Z", "Undo a calendar change"), ("Delete", "Delete the open event"), ("Esc", "Close what's open")]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Keyboard and mouse").font(Theme.text(16, .semibold)).padding(.bottom, 3)
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.0).font(Theme.text(14, .semibold)).foregroundStyle(Color.sky).frame(width: 76, alignment: .leading)
                    Text(row.1).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18).frame(width: 400, alignment: .leading)
        .glassEffect(.regular.tint(Color(nsColor: Theme.raised).opacity(0.5)), in: .rect(cornerRadius: 20))
    }
}

// MARK: Window

/// The desktop shows softly through, under the planner's blue.
struct WindowGlass: View {
    var body: some View {
        ZStack {
            Behind()
            LinearGradient(colors: [Color(hex: "#143c60").opacity(0.82), Color(hex: "#103252").opacity(0.86)], startPoint: .top, endPoint: .bottom)
            EllipticalGradient(colors: [Color(hex: "#408cc4").opacity(0.38), Color(hex: "#408cc4").opacity(0)], center: .topTrailing, startRadiusFraction: 0, endRadiusFraction: 0.56)
            EllipticalGradient(colors: [Color(hex: "#3470b0").opacity(0.34), Color(hex: "#3470b0").opacity(0)], center: .bottomLeading, startRadiusFraction: 0, endRadiusFraction: 0.5)
        }
    }
    private struct Behind: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let v = NSVisualEffectView(); v.material = .underWindowBackground; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState; return v
        }
        func updateNSView(_ v: NSVisualEffectView, context: Context) {}
    }
}

struct WindowSetup: NSViewRepresentable {
    /// The sidebar is out for a moment, floating a little way in.
    let peek: Bool
    /// Nothing but the picture shows, in Present.
    let away: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.isOpaque = false; w.backgroundColor = .clear
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = false
            Lights.shared.keep(w, peek: peek, away: away)
        }
    }

    /// Keeps the three window dots centred over the sidebar's icons, with the same room left, right and above.
    /// They are part of the sidebar: it takes them along, frame by frame, and they're gone when it is.
    @MainActor final class Lights: NSObject {
        static let all = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
        private weak var window: NSWindow?
        static let shared = Lights()
        private var out: CGFloat = 1, peek = false, away = false, floated = false
        /// How much of the sidebar shows, from 0 to 1.
        func follow(_ part: CGFloat) { if part != out { out = part; place() } }
        func keep(_ w: NSWindow, peek: Bool, away: Bool) {
            self.peek = peek; self.away = away
            if window == nil {
                window = w
                for b in Self.all.compactMap({ w.standardWindowButton($0) }) {
                    b.postsFrameChangedNotifications = true
                    NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: b)
                }
                for n in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] { NotificationCenter.default.addObserver(self, selector: #selector(place), name: n, object: w) }
            }
            place(); moved()
        }
        /// The window puts its dots back whenever it lays itself out, one by one, and again once they come out of hiding.
        @objc private func moved() {
            guard !placing else { return }
            place()
            guard !again else { return }
            again = true
            DispatchQueue.main.async { [weak self] in self?.again = false; self?.place() }
        }
        private var placing = false, again = false
        @objc private func place() {
            guard let w = window, !placing else { return }
            placing = true
            defer { placing = false }
            let full = w.styleMask.contains(.fullScreen), floats = out == 0 && peek, seen: CGFloat = full || floats ? 1 : out
            for b in Self.all.compactMap({ w.standardWindowButton($0) }) {
                let hide = !full && (away || seen == 0)
                if b.isHidden != hide { b.isHidden = hide }
                if b.alphaValue != seen { b.alphaValue = seen }
                if floats, !full, !floated {
                    // They come out with the floating sidebar, also when it was still sliding away as the pointer got there.
                    let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.15
                    b.layer?.add(a, forKey: "comes")
                } else if floated, !floats || full { b.layer?.removeAnimation(forKey: "comes") }
            }
            floated = floats && !full
            guard !full else { return }
            let inset = floats ? Theme.gap : 0, shift = floats ? 0 : -(Theme.sidebar * (1 - out)).rounded()
            for (i, b) in Self.all.enumerated() {
                guard let b = w.standardWindowButton(b), let box = b.superview else { continue }
                let s = b.frame.size, step = s.width + 6, room = (Theme.sidebar - step * 2 - s.width) / 2
                let top = room + inset
                let o = NSPoint(x: shift + room + inset + step * CGFloat(i), y: box.isFlipped ? top : box.bounds.height - top - s.height)
                if abs(b.frame.minX - o.x) > 0.1 || abs(b.frame.minY - o.y) > 0.1 { b.setFrameOrigin(o) }
            }
        }
    }
}
