import SwiftUI
import AppKit

/// The window's main parts, side by side: sidebar, calendar card, panel. They are placed by hand, so while a panel slides
/// each part only moves, and SwiftUI has nothing to work out until it's over.
struct Stage: NSViewRepresentable {
    let model: AppModel
    // Read here so a change to any of them comes through `updateNSView`.
    let revision: Int, selected: Int, sidebar: Bool, chat: Bool, panel: Bool, width: CGFloat, view: MainView, month: Int, day: Bool

    func makeNSView(context: Context) -> StageView { StageView(model: model) }
    func updateNSView(_ v: StageView, context: Context) { v.update(revision: revision, selected: selected) }
}

final class StageView: FlippedView {
    private let model: AppModel
    private let week: CalendarGrid, day: CalendarGrid
    /// The grid that's in front, or on its way there.
    private var grid: CalendarGrid { opened ? day : week }
    private let dayCard = FlippedView(), veil = Veil()
    private let close: Part
    private var opened = false
    private var flight = 0
    private let back = CardLayer(edge: false), rim = CardLayer(edge: true)
    private let month: MonthGrid
    private let side: Part, bar: Part, line: Part, note: Part, panel: Part, chat: Part
    private let chatBox = FlippedView()
    private let panelBox = FlippedView()
    private let grip: PanelEdge

    /// The room left and right of the card, and how much of the panel shows.
    private struct Room: Equatable { var left: CGFloat = 0, right: CGFloat = 0, panel: CGFloat = 0, chat: CGFloat = 0 }
    private var now = Room(), goal = Room(), from = Room()
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var ready = false
    private var fullBar: CGFloat = 0

    init(model: AppModel) {
        self.model = model
        week = CalendarGrid(model: model); day = CalendarGrid(model: model, isDay: true)
        model.weekGrid = week; model.dayGrid = day
        close = Part.fitted(CloseDay(model: model))
        side = Part(Sidebar(model: model)); month = MonthGrid(model: model); model.monthGrid = month; bar = Part.fitted(Toolbar(model: model))
        line = Part.fitted(LinePart(model: model)); note = Part.fitted(NotePart(model: model)); panel = Part(RightPanel(model: model)); chat = Part(OrionPanel(model: model))
        grip = PanelEdge(model: model)
        super.init(frame: .zero)
        wantsLayer = true
        side.sizingOptions = []; panel.sizingOptions = []; chat.sizingOptions = []
        chatBox.wantsLayer = true; chatBox.layer?.cornerCurve = .continuous; chatBox.isHidden = true
        chatBox.addSubview(chat)
        panelBox.wantsLayer = true
        panelBox.layer?.cornerCurve = .continuous
        panelBox.addSubview(panel)
        for v in [back, week, veil, dayCard, month, rim, bar, line, close, note, panelBox, grip, chatBox, side] as [NSView] { addSubview(v) }
        dayCard.wantsLayer = true
        dayCard.layer?.backgroundColor = Theme.raised.cgColor
        dayCard.layer?.cornerRadius = Theme.radius; dayCard.layer?.cornerCurve = .continuous
        dayCard.layer?.shadowColor = .black; dayCard.layer?.shadowRadius = 30; dayCard.layer?.shadowOffset = CGSize(width: 0, height: 20)
        dayCard.addSubview(day)
        dayCard.isHidden = true; veil.isHidden = true; line.isHidden = true; close.isHidden = true
        for p in [bar, line, note, close] { p.resized = { [weak self] in self?.needsLayout = true } }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Below this the panel slides over the calendar instead of taking its room.
    private var narrow: Bool { bounds.width < 720 }
    /// Never so wide that the calendar is too small for its own toolbar.
    private var panelWidth: CGFloat { min(model.panelWidth, max(240, narrow ? bounds.width - 60 : bounds.width - left - 352)) }
    /// The chat takes its own room, unless that leaves too little for the calendar.
    private var floats: Bool { bounds.width < Theme.sidebar + Theme.chat + 352 + (model.panelShown ? 240 : Theme.gap) }
    private var left: CGFloat { model.sidebarShown ? Theme.sidebar + (model.chatShown && !floats ? Theme.chat : 0) : Theme.gap }
    private var wanted: Room {
        Room(left: left,
             right: model.panelShown && !narrow ? panelWidth : Theme.gap,
             panel: model.panelShown ? panelWidth : 0,
             chat: model.chatShown ? Theme.chat : 0)
    }
    private func card(_ r: Room) -> NSRect { NSRect(x: r.left, y: Theme.gap, width: max(60, bounds.width - r.left - r.right), height: max(60, bounds.height - 2 * Theme.gap)) }

    func update(revision: Int, selected: Int) {
        week.alphaValue = model.view == .week ? 1 : 0
        let monthly = model.view == .month
        if month.isHidden == monthly {
            month.isHidden = !monthly
            if monthly { month.frame = card(now) } else { month.close(); week.frame = card(now) }
        }
        if monthly { month.update(revision: revision) }
        let next = wanted
        if ready, next != goal {
            if week.resizing || Still.on {
                stop(); goal = next; now = next; needsLayout = true
            } else {
                goal = next; from = now; began = 0
                tighten()
                if card(goal).width != card(now).width {
                    if monthly { month.willSlide(to: card(goal).width) } else { grid.willSlide(by: card(goal).width - card(now).width) }
                }
                if link == nil {
                    link = displayLink(target: self, selector: #selector(step))
                    link?.add(to: .main, forMode: .common)
                }
            }
        }
        week.update(revision: revision, selected: selected, toolbarWidth: bar.fit.width)
        if opened || model.dayOpen { day.update(revision: revision, selected: selected, toolbarWidth: 0) }
        if model.dayOpen != opened { fly(open: model.dayOpen) }
        let isNew = model.draft?.isNew == true
        if isNew, !typing { startTyping(5) }
        typing = isNew
    }

    /// A new event's title takes the keyboard as soon as its field is there.
    private var typing = false
    private func startTyping(_ tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, model.draft?.isNew == true else { return }
            func field(_ v: NSView) -> NSView? {
                if let f = v as? NSTextField, f.isEditable { return f }
                if let t = v as? NSTextView, t.isEditable { return t }
                for s in v.subviews { if let f = field(s) { return f } }
                return nil
            }
            if window?.firstResponder is NSText { return }
            if let f = field(panel) { window?.makeFirstResponder(f) } else if tries > 0 { startTyping(tries - 1) }
        }
    }

    // MARK: Opening a day

    /// The day grows out of its own column as one card, over the week going soft and dark, and goes back the same way.
    /// Only the finished card is moved, so nothing is worked out along the way.
    private func fly(open: Bool) {
        flight += 1
        let mine = flight, c = card(now), still = Still.on || model.view != .week || !ready
        for l in [dayCard.layer, day.layer, veil.layer] { l?.removeAllAnimations() }
        opened = open
        if open {
            week.isHidden = false
            dayCard.isHidden = false; veil.isHidden = false
            dayCard.frame = c; day.frame = dayCard.bounds; veil.frame = c
            day.update(revision: model.revision, selected: model.selected, toolbarWidth: 0)
            day.open(model.selected, hours: week.hours)
        } else {
            week.isHidden = false; week.frame = c
            week.layoutSubtreeIfNeeded()
            week.reveal(model.selected, hours: day.hours)
        }
        bar.isHidden = open; line.isHidden = !open; close.isHidden = !open
        arrange()

        let done = { [weak self] in
            guard let self, flight == mine else { return }
            veil.isHidden = true; dayCard.isHidden = !open; week.isHidden = open
            dayCard.layer?.shadowOpacity = 0
            if !open { for l in [dayCard.layer, day.layer] { l?.removeAllAnimations() } }
        }
        if still { done(); return }

        guard let card = dayCard.layer, let inner = day.layer, let soft = veil.layer else { done(); return }
        let spot = week.place(of: model.selected), scale = max(0.02, spot.width / c.width), a = card.anchorPoint.x
        // Heights are the same, so it only widens.
        let small = CATransform3DScale(CATransform3DMakeTranslation(spot.x + a * spot.width - a * c.width, 0, 0), scale, 1, 1)
        card.shadowPath = CGPath(roundedRect: dayCard.bounds, cornerWidth: Theme.radius, cornerHeight: Theme.radius, transform: nil)
        CATransaction.begin(); CATransaction.setDisableActions(true); card.shadowOpacity = 0.45; CATransaction.commit()
        func play(_ l: CALayer, _ key: String, _ values: [Any], _ times: [NSNumber]? = nil, _ length: CFTimeInterval, _ curve: CAMediaTimingFunction) {
            let k = CAKeyframeAnimation(keyPath: key)
            k.values = values; k.keyTimes = times; k.duration = length
            k.timingFunctions = Array(repeating: curve, count: values.count - 1)
            k.fillMode = .forwards; k.isRemovedOnCompletion = open
            l.add(k, forKey: key)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        if open {
            play(card, "transform", [NSValue(caTransform3D: small), NSValue(caTransform3D: CATransform3DIdentity)], nil, 0.34, CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1))
            play(inner, "opacity", [0, 0, 1], [0, 0.45, 1], 0.34, CAMediaTimingFunction(name: .easeOut))
            play(soft, "opacity", [0, 1], nil, 0.22, CAMediaTimingFunction(name: .easeOut))
        } else {
            play(card, "transform", [NSValue(caTransform3D: CATransform3DIdentity), NSValue(caTransform3D: small)], nil, 0.24, CAMediaTimingFunction(controlPoints: 0.3, 0.8, 0.2, 1))
            play(card, "opacity", [1, 1, 0], [0, 0.5, 1], 0.24, CAMediaTimingFunction(name: .linear))
            play(inner, "opacity", [1, 0, 0], [0, 0.4, 1], 0.24, CAMediaTimingFunction(name: .easeOut))
            play(soft, "opacity", [1, 0], nil, 0.2, CAMediaTimingFunction(name: .easeOut))
        }
        CATransaction.commit()
        // The line, the cross or the toolbar drop in just after.
        for v in open ? [line, close] : [bar] {
            guard let l = v.layer else { continue }
            let g = CAAnimationGroup(), o = CABasicAnimation(keyPath: "opacity"), y = CABasicAnimation(keyPath: "transform.translation.y")
            o.fromValue = 0; o.toValue = 1; y.fromValue = -6; y.toValue = 0
            g.animations = [o, y]; g.duration = 0.26; g.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) + (open ? 0.12 : 0); g.fillMode = .backwards
            g.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.85, 0.25, 1)
            l.add(g, forKey: "enter")
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        if began == 0 { began = link.timestamp }
        let t = min(1, max(0, (link.targetTimestamp - began) / 0.3)), e = CGFloat(1 - pow(1 - t, 3.4))
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { t == 1 ? b : a + (b - a) * e }
        now = Room(left: mix(from.left, goal.left), right: mix(from.right, goal.right), panel: mix(from.panel, goal.panel), chat: mix(from.chat, goal.chat))
        arrange()
        if t == 1 { stop() }
    }
    private func stop() {
        guard link != nil else { return }
        link?.invalidate(); link = nil
        now = goal
        arrange()
        month.didSlide()
        week.didSlide(); day.didSlide()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 100, bounds.height > 60 else { return }
        if link == nil { goal = wanted; now = goal; tighten() }
        arrange()
        if ready == false { ready = true }
        week.update(revision: model.revision, selected: model.selected, toolbarWidth: bar.fit.width)
        if opened { day.update(revision: model.revision, selected: model.selected, toolbarWidth: 0) }
    }

    private var behind: Task<Void, Never>?
    private func catchUp() {
        behind?.cancel()
        behind = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, link == nil else { return }
            let c = card(now)
            if week.frame != c { week.frame = c; week.layoutSubtreeIfNeeded() }
        }
    }

    /// In a small window the toolbar leaves out its dates; the days carry them already.
    private func tighten() {
        if !model.tightBar { fullBar = bar.fit.width }
        let tight = card(goal).width < fullBar + 28
        if tight != model.tightBar { DispatchQueue.main.async { [model] in model.tightBar = tight } }
        let over = floats
        if over != model.chatFloats { DispatchQueue.main.async { [model] in model.chatFloats = over } }
    }

    private func arrange() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let c = card(now), w = bounds.width, h = bounds.height
        func put(_ v: NSView, _ r: NSRect) { if v.frame != r { v.frame = r } }
        func show(_ v: NSView, _ on: Bool) { if v.isHidden == on { v.isHidden = !on } }

        let out = 1 - min(1, (now.left - Theme.gap) / max(1, Theme.sidebar - Theme.gap))
        show(side, out < 1)
        put(side, NSRect(x: -(Theme.sidebar * out).rounded(), y: 0, width: Theme.sidebar, height: h))
        side.alphaValue = 1 - out
        WindowSetup.Lights.shared.follow(max(0, min(1, 1 - out)))

        // The chat comes out from beside the icons, and lies on a card of its own when it's over the calendar.
        let part = now.chat / Theme.chat, float = floats
        show(chatBox, part > 0)
        put(chatBox, NSRect(x: Theme.sidebar - ((1 - part) * 40).rounded(), y: float ? Theme.gap : 0, width: Theme.chat, height: float ? h - 2 * Theme.gap : h))
        put(chat, chatBox.bounds)
        chatBox.alphaValue = part
        if let l = chatBox.layer {
            l.backgroundColor = float ? Theme.raised.cgColor : nil
            l.cornerRadius = float ? Theme.radius : 0
            l.shadowOpacity = float ? 0.45 : 0; l.shadowRadius = 24; l.shadowColor = .black
        }

        put(back, c); put(rim, c)
        // Only what's on screen has to follow along. A week that's out of sight catches up a moment later, when nothing moves.
        if (month.isHidden && !week.isHidden) || !ready { put(week, c) }
        else if link == nil, week.frame != c { catchUp() }
        put(veil, c); put(dayCard, c)
        if !dayCard.isHidden { put(day, dayCard.bounds) }
        if !month.isHidden { put(month, c) }
        put(bar, NSRect(x: c.maxX - 8 - bar.fit.width, y: c.minY + 8, width: bar.fit.width, height: bar.fit.height))
        put(close, NSRect(x: c.maxX - 14 - close.fit.width, y: c.minY + 8, width: close.fit.width, height: close.fit.height))
        // Beside the date, or at the bottom when there's no room for it there.
        let pill = opened ? day.place(of: model.selected).width : 0, room = c.width - GridMetrics.axis - pill - 88, low = room < line.fit.width + 8
        put(line, NSRect(x: (low ? c.midX - line.fit.width / 2 : c.maxX - 62 - line.fit.width).rounded(), y: low ? c.maxY - 12 - line.fit.height : c.minY + 8, width: line.fit.width, height: line.fit.height))
        put(note, NSRect(x: (c.midX - note.fit.width / 2).rounded(), y: (c.midY - note.fit.height / 2).rounded(), width: note.fit.width, height: note.fit.height))

        let pw = max(now.panel, panelWidth), over = narrow && now.panel > 0
        show(panelBox, now.panel > 0)
        put(panelBox, NSRect(x: w - now.panel, y: over ? 4 : 0, width: over ? pw - 4 : pw, height: over ? h - 8 : h))
        put(panel, panelBox.bounds)
        if let l = panelBox.layer {
            l.backgroundColor = over ? Theme.raised.cgColor : nil
            l.cornerRadius = over ? Theme.radius : 0
            l.shadowOpacity = over ? 0.45 : 0; l.shadowRadius = 24; l.shadowColor = .black
        }
        put(grip, now.panel > 0 ? NSRect(x: w - now.panel - 8, y: 0, width: 16, height: h) : NSRect(x: w - 10, y: 0, width: 10, height: h))
    }
}

/// One SwiftUI part of the stage, with the size it would like to be.
final class Part: NSHostingView<AnyView> {
    var resized: (() -> Void)?
    private var measured: NSSize?
    var fit: NSSize {
        if let measured { return measured }
        let s = intrinsicContentSize
        return NSSize(width: max(0, s.width), height: max(0, s.height))
    }
    /// For a part that is as big as what's in it.
    static func fitted<V: View>(_ v: V) -> Part {
        weak var part: Part?
        let p = Part(v.fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { s in
            guard let part, part.measured != s else { return }
            part.measured = s; part.resized?()
        })
        part = p
        return p
    }
    convenience init<V: View>(_ v: V) {
        self.init(rootView: AnyView(v.orchidStyle().environment(\.colorScheme, .dark)))
        safeAreaRegions = []
        // Its place is set by hand, so nothing needs its smallest and largest size.
        sizingOptions = [.intrinsicContentSize]
    }
}

private struct LinePart: View { let model: AppModel; var body: some View { if model.dayOpen, model.view == .week { DayLine(model: model).fixedSize() } } }

private struct CloseDay: View {
    let model: AppModel
    @State private var over = false
    var body: some View {
        Button { model.closeDay() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(over ? .white : Color.mute).frame(width: 40, height: 40).contentShape(.circle) }
            .buttonStyle(.plain).focusable(false).onHover { over = $0 }.blueGlass(.circle)
            .help("Back to the week (Space)").accessibilityLabel("Back to the week")
    }
}

/// Softens and darkens the week while a day opens over it.
private final class Veil: NSVisualEffectView {
    init() {
        super.init(frame: .zero)
        material = .hudWindow; blendingMode = .withinWindow; state = .active; appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = Theme.radius; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
}
private struct NotePart: View { let model: AppModel; var body: some View { if model.access == .denied { AccessNote().fixedSize() } } }

/// The card's back and shadow, or its thin edge.
private final class CardLayer: NSView {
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
        if shape.shadowOpacity > 0, bounds.width > 40, bounds.height > 40 { shape.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Theme.radius, cornerHeight: Theme.radius, transform: nil) }
        CATransaction.commit()
    }
}
