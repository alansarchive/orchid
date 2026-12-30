import AppKit

/// One day, drawn into a single layer.
final class DayColumn: FlippedView {
    let day: Int
    var blocks: [Block] = [] { didSet { spoken = [] } }
    var today = false
    var past = false
    var picked = false
    var big = false
    var sleep: SleepTimes? { didSet { if sleep != oldValue { placeMarks() } } }
    var hover: String? { didSet { if hover != oldValue { needsDisplay = true } } }

    /// The block being dragged, drawn faintly where it was.
    var lifted: String? { didSet { if lifted != oldValue { needsDisplay = true } } }

    init(day: Int) {
        self.day = day
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The width this was last drawn at. In between, the picture is stretched.
    private(set) var drawnWidth: CGFloat = 0
    struct Look: Equatable { var blocks: [Block], today, past, picked, big: Bool, sleep: SleepTimes? }
    var look: Look { Look(blocks: blocks, today: today, past: past, picked: picked, big: big, sleep: sleep) }

    /// Draws as if this wide, and keeps the size it has.
    func draw(at w: CGFloat) {
        let was = frame.size
        setFrameSize(NSSize(width: w, height: was.height))
        needsDisplay = true; displayIfNeeded()
        setFrameSize(was)
    }

    func rect(_ b: Block) -> NSRect {
        let top = GridMetrics.y(b.start), h = max(19, GridMetrics.y(min(b.end, GridMetrics.end)) - top - 2)
        let w = bounds.width
        if b.isRoutine { return NSRect(x: 3, y: top, width: b.shared ? w * 0.5 - 5 : w - 7, height: h) }
        let left = b.shared ? w * 0.5 + 1 : 3, room = b.shared ? w * 0.5 - 5 : w - 7
        let each = room / CGFloat(b.columns)
        return NSRect(x: left + each * CGFloat(b.column), y: top, width: max(8, each - (b.columns > 1 ? 2 : 0)), height: h)
    }
    func block(at p: NSPoint) -> Block? { blocks.last { rect($0).contains(p) } }
    func tick(at p: NSPoint, in b: Block) -> Bool {
        let r = rect(b)
        return NSRect(x: r.minX, y: r.minY, width: big ? 34 : 22, height: min(r.height, big ? 34 : 24)).contains(p)
    }

    /// Which edge of a block the mouse is on, for stretching it.
    func edge(at p: NSPoint, in b: Block) -> Edge? {
        guard b.canMove, b.end <= GridMetrics.end else { return nil }
        let r = rect(b), reach = min(6, r.height / 4)
        return p.y < r.minY + reach ? .top : p.y > r.maxY - reach ? .bottom : nil
    }
    enum Edge { case top, bottom }

    // Each block is its own element for VoiceOver, and for the UI tests.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { Day.date(day).formatted(date: .complete, time: .omitted) }
    /// Kept while the blocks stay the same, because macOS doesn't hold on to the elements it is given.
    private var spoken: [NSAccessibilityElement] = []
    override func accessibilityChildren() -> [Any]? {
        if spoken.count != blocks.count {
            spoken = blocks.map { b in
                let e = NSAccessibilityElement()
                e.setAccessibilityRole(.button)
                e.setAccessibilityLabel("\(b.title), \(Clock.range(b.start, b.end))")
                e.setAccessibilityParent(self)
                return e
            }
        }
        for (e, b) in zip(spoken, blocks) { e.setAccessibilityFrame(window?.convertToScreen(convert(rect(b), to: nil)) ?? .zero) }
        return spoken
    }

    override func draw(_ dirty: NSRect) {
        let t0 = CACurrentMediaTime(); defer { Clocked.add("draw a day", t0) }
        let w = bounds.width
        drawnWidth = w
        // Only a sliver near the right edge stretches, so words and corners keep their shape.
        if w > 60 { layer?.contentsCenter = CGRect(x: (w - 41) / w, y: 0, width: 2 / w, height: 1) }
        if today { Theme.sky.withAlphaComponent(0.06).setFill(); bounds.fill() }
        else if past { NSColor.black.withAlphaComponent(0.12).setFill(); bounds.fill() }
        if picked {
            Theme.sky.withAlphaComponent(0.07).setFill(); bounds.fill()
        }

        Theme.line.setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
        for m in stride(from: GridMetrics.start, through: GridMetrics.end, by: 60) {
            NSRect(x: 0, y: GridMetrics.y(m), width: w, height: 1).fill()
        }
        for b in blocks {
            NSGraphicsContext.saveGraphicsState()
            if b.id == lifted { NSGraphicsContext.current?.cgContext.setAlpha(0.35) }
            draw(b)
            NSGraphicsContext.restoreGraphicsState()
        }
        if picked {
            Theme.sky.withAlphaComponent(0.45).setFill()
            for x in [0, w - 1] { NSRect(x: x, y: 0, width: 1, height: bounds.height).fill() }
        }
        if let sleep { drawSleep(sleep.wake, wake: true); drawSleep(sleep.bed, wake: false) }
    }

    private func draw(_ b: Block) {
        let r = rect(b), color = NSColor(hex: b.color)
        guard r.width > 2 else { return }
        let shape = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        var ink = Theme.darkInk, inset: CGFloat = big ? 10 : 6, alpha: CGFloat = 1

        switch b.kind {
        case .routine:
            color.mixed(0.22, over: Theme.window).setFill(); shape.fill()
            let edge = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5)
            edge.setLineDash([3, 3], count: 2, phase: 0)
            color.withAlphaComponent(0.85).setStroke(); edge.stroke()
            ink = NSColor(hex: "#d7e6f3")
        case .event(let e):
            alpha = e.cancelled ? 0.55 : 1
            NSColor(hex: e.repeats ? "#c8d4e2" : "#f4f8fc").withAlphaComponent(alpha).setFill(); shape.fill()
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            color.withAlphaComponent(alpha).setFill()
            NSRect(x: r.minX, y: r.minY, width: 4, height: r.height).fill()
            NSGraphicsContext.restoreGraphicsState()
            ink = Theme.window; inset += 4
        case .draft:
            color.setFill(); shape.fill()
        case .task(let t):
            alpha = t.isDone ? 0.55 : 1
            color.mixed(0.82, over: Theme.window).withAlphaComponent(alpha).setFill(); shape.fill()
            ink = NSColor(hex: "#06182b"); inset = big ? 34 : 22
            drawTick(in: r, done: t.isDone, ink: ink)
        }

        let size: CGFloat = big ? 14 : 12, short = r.height < 34
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = short ? .byTruncatingTail : .byWordWrapping
        style.maximumLineHeight = size * 1.25; style.minimumLineHeight = size * 1.25
        var text: [NSAttributedString.Key: Any] = [.font: Theme.font(size, b.isRoutine || b.task != nil ? .semibold : .medium), .foregroundColor: ink.withAlphaComponent(alpha), .paragraphStyle: style]
        if b.task?.isDone == true { text[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if case .event(let e) = b.kind, e.cancelled { text[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }

        let room = NSRect(x: r.minX + inset, y: r.minY, width: r.width - inset - 4, height: r.height)
        guard room.width > 6 else { return }
        let line = size * 1.25, pad: CGFloat = big ? 6 : 3
        let title = b.title as NSString
        if short {
            title.draw(with: NSRect(x: room.minX, y: r.minY + (r.height - line) / 2, width: room.width, height: line),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: text)
        } else {
            let hasTime = !b.isRoutine || big
            let most = max(line, floor((r.height - pad * 2 - (hasTime ? line : 0)) / line) * line)
            let need = title.boundingRect(with: NSSize(width: room.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: text).height
            let h = min(most, ceil(need))
            title.draw(with: NSRect(x: room.minX, y: r.minY + pad, width: room.width, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: text)
            if hasTime, r.minY + pad + h + line <= r.maxY {
                var small = text
                small[.font] = Theme.font(big ? 13 : 11); small[.foregroundColor] = ink.withAlphaComponent(0.78 * alpha); small[.strikethroughStyle] = nil
                let one = style.mutableCopy() as! NSMutableParagraphStyle
                one.lineBreakMode = .byTruncatingTail; small[.paragraphStyle] = one
                (Clock.range(b.start, b.end) as NSString).draw(with: NSRect(x: room.minX, y: r.minY + pad + h, width: room.width, height: line), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: small)
            }
        }
        if hover == b.id {
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: -0.5, dy: -0.5), xRadius: 6.5, yRadius: 6.5)
            ring.lineWidth = 2; NSColor.white.setStroke(); ring.stroke()
        }
    }

    private func drawTick(in r: NSRect, done: Bool, ink: NSColor) {
        let d: CGFloat = big ? 17 : 13, side: CGFloat = big ? 34 : 22
        let cy = r.height < 34 ? r.midY : r.minY + (big ? 16 : 11)
        let c = NSRect(x: r.minX + (side - d) / 2, y: cy - d / 2, width: d, height: d)
        let ring = NSBezierPath(ovalIn: c)
        ring.lineWidth = 1.6; ink.setStroke(); ring.stroke()
        guard done else { return }
        ink.setFill(); ring.fill()
        let check = NSBezierPath()
        check.move(to: NSPoint(x: c.minX + d * 0.26, y: c.minY + d * 0.53))
        check.line(to: NSPoint(x: c.minX + d * 0.44, y: c.minY + d * 0.70))
        check.line(to: NSPoint(x: c.minX + d * 0.75, y: c.minY + d * 0.32))
        check.lineWidth = 1.7; check.lineCapStyle = .round; check.lineJoinStyle = .round
        NSColor.white.setStroke(); check.stroke()
    }

    // The rooster and owl live in small views of their own, over the drawing, so they can move.
    private var marks: [SleepMark] = []
    private func placeMarks() {
        marks.forEach { $0.removeFromSuperview() }
        marks = []
        guard let sleep else { return }
        for (minute, wake) in [(sleep.wake, true), (sleep.bed, false)] {
            let m = SleepMark(wake: wake)
            m.frame = NSRect(x: 0, y: GridMetrics.y(minute) - 44, width: bounds.width, height: 60)
            addSubview(m); marks.append(m)
        }
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        for m in marks { m.setFrameSize(NSSize(width: s.width, height: 60)) }
    }
    /// Wakes the rooster or the owl if the mouse is on it or its line.
    func stir(_ p: NSPoint?) {
        for m in marks { m.awake = p.map { m.isUnder($0) } ?? false }
    }

    private func drawSleep(_ minute: Int, wake: Bool) {
        let y = GridMetrics.y(minute), color = SleepMark.color(wake), w = bounds.width
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow(); glow.shadowColor = color.withAlphaComponent(0.7); glow.shadowBlurRadius = 5; glow.shadowOffset = .zero; glow.set()
        let wave = NSBezierPath(cgPath: SleepMark.wave(width: w, y: y, up: -1))
        wave.lineWidth = 3; wave.lineCapStyle = .round
        color.setStroke(); wave.stroke()
        NSGraphicsContext.restoreGraphicsState()

        let text = NSAttributedString(string: (wake ? "Wake " : "Lights out ") + Clock.short(minute), attributes: [.font: Theme.font(11, .bold), .foregroundColor: color])
        let size = text.size()
        guard size.width + 46 < w else { return }
        let tag = NSRect(x: w - 42 - size.width - 14, y: y - 23, width: size.width + 14, height: 17)
        let pill = NSBezierPath(roundedRect: tag, xRadius: 8.5, yRadius: 8.5)
        Theme.window.setFill(); pill.fill()
        color.withAlphaComponent(0.5).setStroke(); pill.stroke()
        text.draw(at: NSPoint(x: tag.minX + 7, y: tag.midY - size.height / 2))
    }
}

/// The hours down the left edge.
final class HourAxis: NSView {
    /// Hours next to the current-time pill make room for it.
    var near = 0 { didSet { if near != oldValue { for b in bubbles { b.layer.opacity = b.opacity(near, mini) } } } }
    /// Small and out of the way while the days are swiped.
    var mini = false { didSet { if mini != oldValue { bubbles.forEach { $0.shrink(mini, near) } } } }
    private var bubbles: [Bubble] = []
    private var style: Bool?

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layerContentsRedrawPolicy = .never }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    /// Makes the bubbles, again if the clock changes between 24 hours and AM/PM.
    func build() {
        guard style != Clock.uses24, let layer else { return }
        style = Clock.uses24
        bubbles.forEach { $0.layer.removeFromSuperlayer() }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bubbles = stride(from: GridMetrics.start + 60, to: GridMetrics.end, by: 60).map { m in
            let h = (m / 60) % 24
            let b = Clock.uses24 ? Bubble(m, String(format: "%02d", h), ":00") : Bubble(m, "\(h % 12 == 0 ? 12 : h % 12)", h < 12 ? " AM" : " PM")
            b.layer.position = CGPoint(x: 5, y: GridMetrics.height - GridMetrics.y(m))
            b.layer.opacity = b.opacity(near, mini)
            layer.addSublayer(b.layer)
            return b
        }
        CATransaction.commit()
    }

    private final class Bubble {
        let layer = CALayer(), minute: Int
        private let tail = CATextLayer(), head = CATextLayer()
        private let full: CGFloat, small: CGFloat

        init(_ minute: Int, _ hour: String, _ rest: String) {
            self.minute = minute
            let ink = NSColor(hex: "#1a1400")
            let a = NSAttributedString(string: hour, attributes: [.font: Theme.font(11, .heavy), .foregroundColor: ink])
            let b = NSAttributedString(string: rest, attributes: [.font: Theme.font(9.5, .heavy), .foregroundColor: ink])
            let wa = ceil(a.size().width), wb = ceil(b.size().width)
            full = wa + wb + 12; small = wa + 10
            layer.anchorPoint = CGPoint(x: 0, y: 0.5)
            layer.bounds = CGRect(x: 0, y: 0, width: full, height: 17)
            layer.backgroundColor = Theme.hour.cgColor; layer.cornerRadius = 8.5
            layer.shadowColor = .black; layer.shadowOpacity = 0.35; layer.shadowRadius = 4; layer.shadowOffset = CGSize(width: 0, height: -2)
            for (l, t, x, w, dy) in [(head, a, CGFloat(6), wa, CGFloat(0)), (tail, b, 6 + wa, wb, -0.5)] {
                l.string = t; l.contentsScale = 2
                l.frame = CGRect(x: x, y: (17 - t.size().height) / 2 + dy, width: w + 1, height: t.size().height)
                layer.addSublayer(l)
            }
        }
        func opacity(_ near: Int, _ mini: Bool) -> Float { abs(minute - near) < 22 ? 0 : mini ? 0.85 : 1 }

        func shrink(_ mini: Bool, _ near: Int) {
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            func go(_ l: CALayer, _ key: String, _ to: Any, _ length: CFTimeInterval, bounce: Bool = true) {
                let a = CABasicAnimation(keyPath: key)
                a.fromValue = l.presentation()?.value(forKeyPath: key) ?? l.value(forKeyPath: key)
                a.toValue = to; a.duration = still ? 0.01 : length
                // Past its size and back, when it returns.
                a.timingFunction = bounce ? CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1) : CAMediaTimingFunction(name: .easeOut)
                CATransaction.begin(); CATransaction.setDisableActions(true); l.setValue(to, forKeyPath: key); CATransaction.commit()
                l.add(a, forKey: key)
            }
            go(layer, "transform.scale", mini ? 0.86 : 1, mini ? 0.18 : 0.38)
            go(layer, "bounds.size.width", mini ? small : full, mini ? 0.18 : 0.32)
            go(layer, "opacity", opacity(near, mini), 0.2, bounce: false)
            go(tail, "opacity", mini ? 0 : 1, mini ? 0.12 : 0.2, bounce: false)
        }
    }
}

/// Holds the hour bubbles over the left edge of the days, which slide by underneath.
final class AxisBox: FlippedView {
    weak var grid: CalendarGrid?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { grid?.checkAxis() }
    override func mouseExited(with e: NSEvent) { grid?.checkAxis() }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let q = convert(p, from: superview)
        if let pill = subviews.compactMap({ $0 as? NowPill }).first(where: { $0.frame.contains(q) }) { return pill }
        return bounds.contains(q) ? self : nil
    }
    override func scrollWheel(with e: NSEvent) { grid?.wheel(e) }
}

/// The time now, at the left end of the red line. A click opens Present, like the line.
final class NowPill: FlippedView {
    private var text = NSAttributedString()
    var press: (() -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor(hex: "#ff3b5c").cgColor; layer?.shadowOpacity = 0.5; layer?.shadowRadius = 5; layer?.shadowOffset = .zero
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ s: String) {
        guard s != text.string else { return }
        text = NSAttributedString(string: s, attributes: [.font: Theme.font(11, .heavy), .foregroundColor: NSColor.white])
        setFrameSize(NSSize(width: ceil(text.size().width) + 16, height: 21)); needsDisplay = true
    }
    override func draw(_ dirty: NSRect) {
        let red = NSColor(hex: "#ff3b5c")
        red.withAlphaComponent(0.25).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 10.5, yRadius: 10.5).fill()
        red.setFill(); NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 8.5, yRadius: 8.5).fill()
        let s = text.size()
        text.draw(at: NSPoint(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with e: NSEvent) { press?() }
    override func scrollWheel(with e: NSEvent) { superview?.scrollWheel(with: e) }
}

/// The current time. It wakes up under the mouse, and clicking it opens Present.
final class NowLine: FlippedView {
    private let line = CALayer(), dot = CALayer(), glow = CALayer(), bubble = CALayer(), words = CATextLayer()
    var lit = false { didSet { if lit != oldValue { wake() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for l in [glow, line, dot, bubble] { l.backgroundColor = Theme.pink.cgColor; layer?.addSublayer(l) }
        dot.cornerRadius = 4
        glow.opacity = 0
        glow.shadowColor = Theme.pink.cgColor; glow.shadowOpacity = 0.75; glow.shadowRadius = 8; glow.shadowOffset = .zero
        bubble.cornerRadius = 10; bubble.opacity = 0
        bubble.transform = CATransform3DMakeScale(0.8, 0.8, 1)
        words.string = NSAttributedString(string: "Present · Space", attributes: [.font: Theme.font(12, .bold), .foregroundColor: NSColor(hex: "#2a0412")])
        words.alignmentMode = .center
        bubble.addSublayer(words)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); words.contentsScale = window?.backingScaleFactor ?? 2 }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let w = bounds.width, size = (words.string as! NSAttributedString).size()
        for l in [line, glow] { l.bounds = CGRect(x: 0, y: 0, width: w, height: 2); l.position = CGPoint(x: w / 2, y: 8) }
        dot.frame = CGRect(x: 0, y: 4, width: 8, height: 8)
        let b = CGSize(width: min(w - 12, ceil(size.width) + 18), height: 20)
        bubble.bounds = CGRect(origin: .zero, size: b)
        bubble.position = CGPoint(x: w - 6 - b.width / 2, y: 8)
        words.frame = CGRect(x: 0, y: (20 - size.height) / 2, width: b.width, height: size.height)
        CATransaction.commit()
    }
    override func setFrameSize(_ s: NSSize) { let changed = s != frame.size; super.setFrameSize(s); if changed { needsLayout = true } }

    private func wake() {
        func go(_ l: CALayer, _ key: String, _ to: Any, _ length: CFTimeInterval) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = l.presentation()?.value(forKeyPath: key) ?? l.value(forKeyPath: key)
            a.toValue = to; a.duration = length
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1)
            CATransaction.begin(); CATransaction.setDisableActions(true); l.setValue(to, forKeyPath: key); CATransaction.commit()
            l.add(a, forKey: key)
        }
        go(line, "transform.scale.y", lit ? 2.5 : 1, 0.22)
        go(glow, "opacity", lit ? 1 : 0, 0.16)
        go(bubble, "opacity", lit ? 1 : 0, 0.16)
        go(bubble, "transform.scale", lit ? 1 : 0.8, 0.22)
    }
}

/// A day's name and all-day events, on real Liquid Glass.
final class DayHeader: NSView {
    let day: Int
    private let glass = NSGlassEffectView()
    private let content: DayHeaderText
    private let rim = CALayer()
    private var target = NSRect.zero
    let allDay: [CalendarEvent]
    /// How far down it is, on its way to `goal`.
    private(set) var lift: CGFloat = 0
    private var goal: CGFloat?
    private var speed: CGFloat = 0

    override var isFlipped: Bool { true }

    init(day: Int, allDay: [CalendarEvent]) {
        self.day = day
        self.allDay = allDay
        content = DayHeaderText(day: day, allDay: allDay)
        super.init(frame: .zero)
        glass.cornerRadius = 16
        glass.style = .clear
        glass.tintColor = Theme.glass
        rim.cornerRadius = 16; rim.cornerCurve = .continuous; rim.borderWidth = 1
        glass.contentView = content
        addSubview(glass)
        wantsLayer = true
        layer?.addSublayer(rim); rim.zPosition = 1
        toolTip = allDay.map(\.title).joined(separator: "\n")
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(today: Bool, picked: Bool, big: Bool) {
        content.set(today: today, picked: picked, big: big)
        rim.borderColor = Theme.sky.withAlphaComponent(picked ? 0.6 : 0.22).cgColor
    }
    func fit(maxWidth: CGFloat) -> NSSize { content.fit(maxWidth: maxWidth) }
    /// Says where to go. True while it isn't there yet.
    func fall(to y: CGFloat) -> Bool {
        if goal == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { lift = y; speed = 0 }
        goal = y
        return lift != y
    }
    func step(_ dt: CGFloat) -> Bool {
        guard let goal, lift != goal else { return false }
        speed += (400 * (goal - lift) - 36 * speed) * dt
        lift += speed * dt
        if abs(goal - lift) < 0.2, abs(speed) < 4 { lift = goal; speed = 0 }
        frame.origin.y = 8 + lift; target.origin.y = frame.origin.y
        return lift != goal
    }
    func place(_ r: NSRect) {
        guard r != target else { return }
        let resized = r.size != target.size
        target = r; frame = r
        if resized { glass.frame = bounds; rim.frame = bounds; content.needsDisplay = true }
    }
}

final class DayHeaderText: FlippedView {
    private let day: Int
    private let allDay: [CalendarEvent]
    private var today = false, picked = false, big = false
    init(day: Int, allDay: [CalendarEvent]) { self.day = day; self.allDay = allDay; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    func set(today: Bool, picked: Bool, big: Bool) {
        guard today != self.today || picked != self.picked || big != self.big else { return }
        self.today = today; self.picked = picked; self.big = big; measured = nil; needsDisplay = true
    }
    private var measured: (max: CGFloat, size: NSSize)?

    private static let names: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE"); return f }()
    private static let long: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEE"); return f }()
    private static let months: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("MMM"); return f }()

    private var number: Int { Day.calendar.component(.day, from: Day.date(day)) }
    private var name: NSAttributedString { .init(string: (big ? Self.long : Self.names).string(from: Day.date(day)), attributes: [.font: Theme.font(13), .foregroundColor: Theme.mute]) }
    private var numberText: NSAttributedString {
        .init(string: "\(number)", attributes: [.font: Theme.font(big ? 20 : 16, .semibold), .foregroundColor: today ? Theme.darkInk : picked ? Theme.sky : .white])
    }
    private var monthText: NSAttributedString? {
        number == 1 || big ? .init(string: Self.months.string(from: Day.date(day)), attributes: [.font: Theme.font(13), .foregroundColor: Theme.mute]) : nil
    }
    private var chips: [NSAttributedString] {
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
        var lines = allDay.prefix(allDay.count > 4 ? 3 : 4).map(\.title)
        if allDay.count > 4 { lines.append("+\(allDay.count - 3) more") }
        return lines.map { .init(string: $0, attributes: [.font: Theme.font(11), .foregroundColor: NSColor(hex: "#c9d6e6"), .paragraphStyle: style]) }
    }

    func fit(maxWidth: CGFloat) -> NSSize {
        if let m = measured, m.max == maxWidth || (m.size.width < maxWidth && m.size.width < m.max) { return m.size }
        let size = measure(maxWidth)
        measured = (maxWidth, size)
        return size
    }
    private func measure(_ maxWidth: CGFloat) -> NSSize {
        let row = name.size().width + 6 + numberText.size().width + 12 + (monthText.map { $0.size().width + 6 } ?? 0)
        let widest = max(row, chips.map { $0.size().width }.max() ?? 0)
        return NSSize(width: min(maxWidth, ceil(widest) + 24).rounded(), height: (big ? 36 : 32) + CGFloat(chips.count) * 15 + (chips.isEmpty ? 0 : 4))
    }

    override func draw(_ dirty: NSRect) {
        let mid: CGFloat = big ? 18 : 16
        var x: CGFloat = 12
        func put(_ t: NSAttributedString) { let s = t.size(); t.draw(at: NSPoint(x: x, y: mid - s.height / 2)); x += s.width }
        put(name); x += 6
        let s = numberText.size()
        if today {
            Theme.pink.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: mid - 11, width: s.width + 12, height: 22), xRadius: 6, yRadius: 6).fill()
            x += 6; put(numberText); x += 6
        } else { put(numberText) }
        if let m = monthText { x += 6; put(m) }
        for (i, c) in chips.enumerated() {
            c.draw(with: NSRect(x: 12, y: (big ? 34 : 30) + CGFloat(i) * 15, width: bounds.width - 24, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}

/// The block that follows the mouse while something is dragged.
final class DragGhost: FlippedView {
    var title = "", time = "", color = NSColor.white
    init() { super.init(frame: .zero); wantsLayer = true; layerContentsRedrawPolicy = .duringViewResize }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirty: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1), shape = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        color.withAlphaComponent(0.88).setFill(); shape.fill()
        shape.lineWidth = 1.5; NSColor.white.setStroke(); shape.stroke()
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
        let one = r.height < 34
        let text = NSMutableAttributedString(string: one ? time + "  " + title : title, attributes: [.font: Theme.font(12, .semibold), .foregroundColor: Theme.darkInk, .paragraphStyle: style])
        if !one { text.append(NSAttributedString(string: "\n" + time, attributes: [.font: Theme.font(11), .foregroundColor: Theme.darkInk, .paragraphStyle: style])) }
        text.draw(with: r.insetBy(dx: 7, dy: one ? max(0, (r.height - 16) / 2) : 3), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// For the check: where the time goes.
enum Clocked {
    nonisolated(unsafe) static var all: [String: (n: Int, ms: Double, worst: Double)] = [:]
    static func add(_ k: String, _ t0: CFTimeInterval) { let m = (CACurrentMediaTime() - t0) * 1000; var v = all[k] ?? (0, 0, 0); v.n += 1; v.ms += m; v.worst = max(v.worst, m); all[k] = v }
    static func tell() { for (k, v) in all.sorted(by: { $0.value.ms > $1.value.ms }) { print(String(format: "BENCH     %@: %d times, %.0f ms in all, worst %.1f", k, v.n, v.ms, v.worst)) }; all = [:] }
}
