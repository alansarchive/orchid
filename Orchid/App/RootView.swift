import SwiftUI
import AppKit

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            WindowGlass().ignoresSafeArea()
            HStack(spacing: 0) {
                Sidebar(model: model).frame(width: model.sidebarShown ? Theme.sidebar : 0, alignment: .trailing).clipped().allowsHitTesting(model.sidebarShown).accessibilityHidden(!model.sidebarShown)
                CalendarCard(model: model)
                    .padding(.vertical, Theme.gap)
                    .padding(.leading, model.sidebarShown ? 0 : Theme.gap)
                    .padding(.trailing, model.panelShown ? 0 : Theme.gap)
                RightPanel(model: model)
            }
            if !model.sidebarShown { SidebarEdge(model: model) }
            if model.helpShown { HelpCard(model: model).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading) }
            if model.presenting { PresentView(model: model).transition(.identity).zIndex(10) }
        }
        .ignoresSafeArea()
        .font(Theme.text(14))
        .foregroundStyle(Color.ink)
        .tint(Color.sky)
        .preferredColorScheme(.dark)
        .background(WindowSetup(showButtons: (model.sidebarShown || model.sidebarPeek) && !model.presenting))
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
    }
}

/// The rounded window everything sits in, with the floating toolbar on top.
struct CalendarCard: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .topTrailing) {
            CardLayer(edge: false)
            CalendarGridView(model: model, revision: model.revision, selected: model.selected, toolbarWidth: model.toolbarWidth)
                .opacity(model.view == .week ? 1 : 0)
                .allowsHitTesting(model.view == .week)
            if model.view == .month { MonthView(model: model) }
            Toolbar(model: model)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.toolbarWidth = $0 }
                .padding(8)
            if model.dayOpen { DayLine(model: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(14) }
            if model.access == .denied { AccessNote().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .overlay(CardLayer(edge: true).allowsHitTesting(false))
    }
}

/// The card's back and shadow, or its thin edge. Plain layers, because SwiftUI would paint the whole card again for every frame it changes width.
private struct CardLayer: NSViewRepresentable {
    let edge: Bool
    func makeNSView(context: Context) -> Card { Card(edge: edge) }
    func updateNSView(_ v: Card, context: Context) {}

    final class Card: NSView {
        private let shape = CALayer()
        init(edge: Bool) {
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            layer?.masksToBounds = false
            shape.cornerRadius = Theme.radius; shape.cornerCurve = .continuous
            if edge {
                shape.borderWidth = 1; shape.borderColor = Theme.sky.withAlphaComponent(0.13).cgColor
            } else {
                shape.backgroundColor = Theme.window.cgColor
                shape.shadowColor = .black; shape.shadowOpacity = 0.3; shape.shadowRadius = 15; shape.shadowOffset = CGSize(width: 0, height: -6)
            }
            layer?.addSublayer(shape)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            shape.frame = bounds
            if shape.shadowOpacity > 0 { shape.shadowPath = CGPath(roundedRect: bounds, cornerWidth: min(Theme.radius, bounds.width / 2), cornerHeight: min(Theme.radius, bounds.height / 2), transform: nil) }
            CATransaction.commit()
        }
    }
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
            Text(title).font(Theme.text(14, .semibold)).lineLimit(1).fixedSize().padding(.leading, 10).padding(.trailing, 6)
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
        .glassEffect(.regular.tint(Color(nsColor: Theme.window).opacity(0.35)), in: .capsule)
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
    }
}

/// Now and next, while a day is open.
struct DayLine: View {
    let model: AppModel
    var body: some View {
        if model.selected == model.today {
            let pair = model.nowAndNext()
            HStack(spacing: 16) {
                if let now = pair.now { part("Now", now.title, "until " + Clock.short(now.end)) } else { part("Now", "Nothing planned", "") }
                if let next = pair.next { part("Next", next.title, Clock.short(next.start)) }
            }
            .padding(.horizontal, 18).frame(height: 40)
            .glassEffect(.regular, in: .capsule)
        }
    }
    private func part(_ label: String, _ title: String, _ time: String) -> some View {
        HStack(spacing: 7) {
            Text(label).font(Theme.text(14, .semibold)).foregroundStyle(Color.sky)
            Text(title).font(Theme.text(14, .semibold)).lineLimit(1)
            Text(time).foregroundStyle(Color.mute).monospacedDigit().fixedSize()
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
            Spacer().frame(height: 44)
            SideButton("calendar", "Calendar", on: true) { model.goToday() }
            Spacer()
            SideButton("arrow.clockwise", "Refresh (R)") { model.reload() }
            SideButton("sidebar.left", model.sidebarShown ? "Hide sidebar (⌘S)" : "Keep sidebar (⌘S)") { model.toggleSidebar() }
            SideButton("keyboard", "Shortcuts (?)") { model.helpShown.toggle() }
            SettingsLink { SideIcon(symbol: "gearshape", on: false) }.buttonStyle(.plain).focusable(false).help("Settings (⌘,)")
        }
        .padding(.bottom, 12)
        .frame(width: Theme.sidebar)
        .frame(maxHeight: .infinity)
    }
}

struct SideButton: View {
    let symbol: String, name: String, on: Bool, action: () -> Void
    init(_ symbol: String, _ name: String, on: Bool = false, action: @escaping () -> Void) { self.symbol = symbol; self.name = name; self.on = on; self.action = action }
    var body: some View {
        Button(action: action) { SideIcon(symbol: symbol, on: on) }.buttonStyle(.plain).focusable(false).help(name).accessibilityLabel(name)
    }
}

struct SideIcon: View {
    let symbol: String, on: Bool
    @State private var over = false
    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .regular))
            .foregroundStyle(on ? Color.sky : over ? .white : Color.mute.opacity(0.8))
            .frame(width: 38, height: 38)
            .background(Color.sky.opacity(on ? 0.16 : over ? 0.1 : 0), in: .rect(cornerRadius: 11))
            .contentShape(.rect(cornerRadius: 11))
            .onHover { over = $0 }
    }
}

/// With the sidebar away, the left edge brings it back over the calendar while the mouse is there.
struct SidebarEdge: View {
    @Bindable var model: AppModel
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.sky.opacity(0.45)).frame(width: 4, height: 44).padding(.leading, 2)
                .frame(width: 10).frame(maxHeight: .infinity).contentShape(.rect)
                .onTapGesture { model.toggleSidebar() }
                .onHover { if $0 { withAnimation(.snappy(duration: 0.15)) { model.sidebarPeek = true } } }
            if model.sidebarPeek {
                Sidebar(model: model)
                    .glassEffect(.regular, in: .rect(cornerRadius: 18))
                    .padding(4)
                    .onHover { if !$0 { withAnimation(.snappy(duration: 0.12)) { model.sidebarPeek = false } } }
                    .transition(.move(edge: .leading))
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct HelpCard: View {
    let model: AppModel
    private let rows = [("Drag", "Make an event on empty time, move one, or pull its edge"), ("Click", "Open an event or task on the right"), ("Space", "Open or close the day under your mouse"),
                        ("Red line", "Click it, or press Space on it, for Present"), ("T  W  M", "Today, week, month"), ("[  ]", "Back and forward"), ("← →", "Move between days"),
                        ("↑ ↓", "Scroll the hours"), ("S", "Tasks"), ("⌘S", "Sidebar"), ("⌘Z", "Undo a calendar change"), ("Delete", "Delete the open event"), ("Esc", "Close what's open")]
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
    let showButtons: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        let show = showButtons
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.isOpaque = false; w.backgroundColor = .clear
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = false
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = !show }
        }
    }
}
