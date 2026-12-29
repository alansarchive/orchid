import SwiftUI
import AppKit

/// The window's main parts, side by side: sidebar, calendar card, panel. They are placed by hand, so while a panel slides
/// each part only moves, and SwiftUI has nothing to work out until it's over.
struct Stage: NSViewRepresentable {
    let model: AppModel
    // Read here so a change to any of them comes through `updateNSView`.
    let revision: Int, selected: Int, sidebar: Bool, panel: Bool, width: CGFloat, view: MainView, month: Int

    func makeNSView(context: Context) -> StageView { StageView(model: model) }
    func updateNSView(_ v: StageView, context: Context) { v.update(revision: revision, selected: selected) }
}

final class StageView: FlippedView {
    private let model: AppModel
    private let grid: CalendarGrid
    private let back = CardLayer(edge: false), rim = CardLayer(edge: true)
    private let month: MonthGrid
    private let side: Part, bar: Part, line: Part, note: Part, panel: Part
    private let panelBox = FlippedView()
    private let grip: PanelEdge

    /// The room left and right of the card, and how much of the panel shows.
    private struct Room: Equatable { var left: CGFloat = 0, right: CGFloat = 0, panel: CGFloat = 0 }
    private var now = Room(), goal = Room(), from = Room()
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var ready = false
    private var fullBar: CGFloat = 0

    init(model: AppModel) {
        self.model = model
        grid = CalendarGrid(model: model)
        model.grid = grid
        side = Part(Sidebar(model: model)); month = MonthGrid(model: model); bar = Part.fitted(Toolbar(model: model))
        line = Part.fitted(LinePart(model: model)); note = Part.fitted(NotePart(model: model)); panel = Part(RightPanel(model: model))
        grip = PanelEdge(model: model)
        super.init(frame: .zero)
        wantsLayer = true
        panelBox.wantsLayer = true
        panelBox.layer?.cornerCurve = .continuous
        panelBox.addSubview(panel)
        for v in [back, grid, month, rim, bar, line, note, panelBox, grip, side] as [NSView] { addSubview(v) }
        for p in [bar, line, note] { p.resized = { [weak self] in self?.needsLayout = true } }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Below this the panel slides over the calendar instead of taking its room.
    private var narrow: Bool { bounds.width < 720 }
    private var panelWidth: CGFloat { min(model.panelWidth, max(240, bounds.width - 60)) }
    private var wanted: Room {
        Room(left: model.sidebarShown ? Theme.sidebar : Theme.gap,
             right: model.panelShown && !narrow ? panelWidth : Theme.gap,
             panel: model.panelShown ? panelWidth : 0)
    }
    private func card(_ r: Room) -> NSRect { NSRect(x: r.left, y: Theme.gap, width: max(60, bounds.width - r.left - r.right), height: max(60, bounds.height - 2 * Theme.gap)) }

    func update(revision: Int, selected: Int) {
        grid.alphaValue = model.view == .week ? 1 : 0
        let monthly = model.view == .month
        if month.isHidden == monthly {
            month.isHidden = !monthly
            if monthly { month.frame = card(now) } else { month.close(); grid.frame = card(now) }
        }
        if monthly { month.update(revision: revision) }
        let next = wanted
        if ready, next != goal {
            if grid.resizing || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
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
        grid.update(revision: revision, selected: selected, toolbarWidth: bar.fit.width)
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

    @objc private func step(_ link: CADisplayLink) {
        if began == 0 { began = link.timestamp }
        let t = min(1, max(0, (link.targetTimestamp - began) / 0.3)), e = CGFloat(1 - pow(1 - t, 3.4))
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { t == 1 ? b : a + (b - a) * e }
        now = Room(left: mix(from.left, goal.left), right: mix(from.right, goal.right), panel: mix(from.panel, goal.panel))
        arrange()
        if t == 1 { stop() }
    }
    private func stop() {
        guard link != nil else { return }
        link?.invalidate(); link = nil
        now = goal
        arrange()
        month.didSlide()
        grid.didSlide()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 100, bounds.height > 60 else { return }
        if link == nil { goal = wanted; now = goal; tighten() }
        arrange()
        if ready == false { ready = true }
        grid.update(revision: model.revision, selected: model.selected, toolbarWidth: bar.fit.width)
    }

    /// In a small window the toolbar leaves out its dates; the days carry them already.
    private func tighten() {
        if !model.tightBar { fullBar = bar.fit.width }
        let tight = card(goal).width < fullBar + 28
        if tight != model.tightBar { DispatchQueue.main.async { [model] in model.tightBar = tight } }
    }

    private func arrange() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let c = card(now), w = bounds.width, h = bounds.height
        func put(_ v: NSView, _ r: NSRect) { if v.frame != r { v.frame = r } }
        func show(_ v: NSView, _ on: Bool) { if v.isHidden == on { v.isHidden = !on } }

        let out = 1 - (now.left - Theme.gap) / max(1, Theme.sidebar - Theme.gap)
        show(side, out < 1)
        put(side, NSRect(x: -(Theme.sidebar * out).rounded(), y: 0, width: Theme.sidebar, height: h))
        side.alphaValue = 1 - out

        put(back, c); put(rim, c)
        // Only what's on screen has to follow along.
        if month.isHidden || link == nil { put(grid, c) }
        if !month.isHidden { put(month, c) }
        put(bar, NSRect(x: c.maxX - 8 - bar.fit.width, y: c.minY + 8, width: bar.fit.width, height: bar.fit.height))
        put(line, NSRect(x: (c.midX - line.fit.width / 2).rounded(), y: c.maxY - 14 - line.fit.height, width: line.fit.width, height: line.fit.height))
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
    }
}

private struct LinePart: View { let model: AppModel; var body: some View { if model.dayOpen, model.view == .week { DayLine(model: model).fixedSize() } } }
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
