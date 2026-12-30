import AppKit

/// Month after month in one long scroll. Like the week, each day is a layer that's drawn once and then only moved or stretched.
final class MonthGrid: NSView {
    private let model: AppModel
    private let scroll = NSScrollView()
    private let doc = MonthDocument()
    private var cells: [Int: MonthCell] = [:]
    private var titles: [Int: MonthTitle] = [:]
    /// Days and names that went out of view, to be used again: making new ones in the middle of a scroll holds it up.
    private var spareCells: [MonthCell] = [], spareTitles: [MonthTitle] = []
    private var revision = -1
    private var moving = false
    private var top: Int?
    private var link: CADisplayLink?
    private var glide = (from: CGFloat(0), to: CGFloat(0), began: CFTimeInterval(0))

    private static let row: CGFloat = 104, gap: CGFloat = 6, head: CGFloat = 60, after: CGFloat = 26, side: CGFloat = 20
    private struct Month { let first: Int, days: Int, lead: Int, y: CGFloat; var weeks: Int { (lead + days + 6) / 7 }; var height: CGFloat { MonthGrid.head + CGFloat(weeks) * (MonthGrid.row + MonthGrid.gap) } }
    /// A year back and two ahead.
    private lazy var months: [Month] = {
        let cal = Day.calendar, now = cal.date(from: cal.dateComponents([.year, .month], from: Day.date(model.today)))!
        var y: CGFloat = 58
        return (-12...24).map { i in
            let date = cal.date(byAdding: .month, value: i, to: now)!, first = Day.index(calendarDay: date)
            let m = Month(first: first, days: cal.range(of: .day, in: .month, for: date)!.count, lead: Day.weekday(first), y: y)
            y += m.height + Self.after
            return m
        }
    }()

    override var isFlipped: Bool { true }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = Theme.radius; layer?.cornerCurve = .continuous
        layer?.backgroundColor = Theme.window.cgColor
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = doc
        scroll.contentView.postsBoundsChangedNotifications = true
        doc.wantsLayer = true
        doc.grid = self
        addSubview(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    private func index(_ day: Int) -> Int { months.lastIndex { $0.first <= day } ?? 0 }
    private func cellWidth(_ w: CGFloat) -> CGFloat { max(20, (w - 2 * Self.side - 6 * Self.gap) / 7) }

    func update(revision: Int) {
        let month = index(model.month)
        if revision != self.revision { self.revision = revision; asked = nil; for c in cells.values { fill(c) } }
        guard bounds.width > 0 else { return }
        if top == nil { jump(month) } else if month != top { go(month) }
    }
    /// Starts at the right month each time it's opened.
    func close() { stop(); naming?.cancel(); top = nil }

    private func jump(_ m: Int) {
        top = m
        layoutSubtreeIfNeeded()
        scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: limit(months[m].y - 58)))
        refresh()
    }
    private func limit(_ y: CGFloat) -> CGFloat { min(max(0, y), max(0, doc.frame.height - scroll.contentView.bounds.height)) }

    private func go(_ m: Int) {
        top = m
        if Still.on { jump(m); return }
        glide = (scroll.contentView.bounds.origin.y, limit(months[m].y - 58), 0)
        if link == nil { link = displayLink(target: self, selector: #selector(step)); link?.add(to: .main, forMode: .common) }
    }
    @objc private func step(_ l: CADisplayLink) {
        if glide.began == 0 { glide.began = l.timestamp }
        let t = min(1, max(0, (l.targetTimestamp - glide.began) / 0.3)), e = CGFloat(1 - pow(1 - t, 3))
        scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: glide.from + (glide.to - glide.from) * e))
        if t == 1 { stop() }
    }
    private func stop() { link?.invalidate(); link = nil }
    func wheel() { stop() }
    /// Up or down, for the check. False once it can't go further.
    func roll(by dy: CGFloat) -> Bool {
        stop()
        let most = max(0, doc.frame.height - scroll.contentView.bounds.height), y = min(max(0, scroll.contentView.bounds.origin.y + dy), most)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
        return y > 0 && y < most
    }
    /// For measuring: scrolls as a finger would.
    func nudge(_ dy: CGFloat) { scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: limit(scroll.contentView.bounds.origin.y + dy))) }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let last = months.last!
        doc.setFrameSize(NSSize(width: bounds.width, height: last.y + last.height + 16))
        refresh()
    }

    // MARK: Sliding panels

    func willSlide(to width: CGFloat) {
        moving = true
        guard width < bounds.width else { return }
        // Drawn once at the narrower width first, so the days only ever stretch.
        let w = cellWidth(width)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for c in cells.values where c.visibleRect.height > 0 { c.repaint(at: w) }
        CATransaction.commit()
    }
    func didSlide() { moving = false; sharpen() }
    func sharpen() { for c in cells.values where c.wantedWidth != c.bounds.width { c.repaint() } }

    private var naming: Task<Void, Never>?
    @objc private func scrolled() {
        guard bounds.width > 0 else { return }
        refresh()
        guard link == nil, top != nil else { return }
        let y = scroll.contentView.bounds.origin.y + bounds.height * 0.35
        let m = months.lastIndex { $0.y - 58 <= y } ?? 0
        if m != top {
            top = m
            // The toolbar's name follows once the scroll slows down; setting it for every month going by would hold that up.
            naming?.cancel()
            naming = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self, top == m, model.view == .month else { return }
                model.month = months[m].first
            }
        }
    }

    private func refresh() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let see = scroll.contentView.bounds.insetBy(dx: 0, dy: -260), w = cellWidth(bounds.width)
        let shown = months.enumerated().filter { $1.y < see.maxY && $1.y + $1.height > see.minY }
        func y(_ m: Month, _ d: Int) -> CGFloat { m.y + Self.head + CGFloat((m.lead + d) / 7) * (Self.row + Self.gap) }
        var keep = Set<Int>()
        for (_, m) in shown { for d in 0..<m.days where y(m, d) < see.maxY && y(m, d) + Self.row > see.minY { keep.insert(m.first + d) } }
        // What left the view first, so what comes in can use it.
        for d in Array(cells.keys) where !keep.contains(d) { if let c = cells.removeValue(forKey: d) { c.isHidden = true; spareCells.append(c) } }
        for i in Array(titles.keys) where !shown.contains(where: { $0.offset == i }) { if let t = titles.removeValue(forKey: i) { t.isHidden = true; spareTitles.append(t) } }
        for (i, m) in shown {
            let title = titles[i] ?? {
                let t = spareTitles.popLast() ?? MonthTitle()
                t.become(m.first); t.isHidden = false; titles[i] = t
                if t.superview == nil { doc.addSubview(t) }
                return t
            }()
            title.frame = NSRect(x: Self.side, y: m.y, width: bounds.width - 2 * Self.side, height: Self.head - 4)
            title.place(step: w + Self.gap)
            for d in 0..<m.days {
                let day = m.first + d, k = m.lead + d
                guard keep.contains(day) else { continue }
                let new = cells[day] == nil
                let c = cells[day] ?? spareCells.popLast() ?? MonthCell(day: day)
                c.frame = NSRect(x: Self.side + CGFloat(k % 7) * (w + Self.gap), y: y(m, d), width: w, height: Self.row)
                if new { c.become(day); cells[day] = c; fill(c); c.isHidden = false; if c.superview == nil { doc.addSubview(c) } }
                if !moving, c.wantedWidth != c.bounds.width { c.repaint() }
            }
        }
        if !moving, let a = keep.min(), let b = keep.max(), asked != a...b {
            asked = a...b
            DispatchQueue.main.async { [model] in if model.view == .month { model.need(a...b) } }
        }
    }

    private var asked: ClosedRange<Int>?
    private func fill(_ c: MonthCell) {
        // Repeating events would drown out what's different about each day.
        c.set(events: model.allDay(c.day) + model.timed(c.day).filter { !$0.repeats }.sorted { $0.start < $1.start }, today: c.day == model.today)
    }

    // MARK: Mouse

    private weak var over: MonthCell?
    func moved(_ p: NSPoint?) {
        let c = p.flatMap { p in cells.values.first { $0.frame.contains(p) } }
        guard c !== over else { return }
        over?.over = false; c?.over = true; over = c
        (c == nil ? NSCursor.arrow : .pointingHand).set()
    }
    func clicked(_ p: NSPoint) { if let c = cells.values.first(where: { $0.frame.contains(p) }) { model.showWeek(of: c.day) } }
}

final class MonthDocument: FlippedView {
    weak var grid: MonthGrid?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { grid?.moved(convert(e.locationInWindow, from: nil)) }
    override func mouseExited(with e: NSEvent) { grid?.moved(nil) }
    override func mouseUp(with e: NSEvent) { grid?.clicked(convert(e.locationInWindow, from: nil)) }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(nil) }
    override func scrollWheel(with e: NSEvent) { grid?.wheel(); super.scrollWheel(with: e) }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
}

/// A month's name, with the days of the week under it.
final class MonthTitle: FlippedView {
    private let days: [NSTextField], name = NSTextField(labelWithString: "")
    init() {
        days = (0..<7).map { i in
            let t = NSTextField(labelWithString: Day.date(i).formatted(.dateTime.weekday(.abbreviated)))
            t.font = Theme.font(12); t.textColor = Theme.mute; t.sizeToFit()
            return t
        }
        super.init(frame: .zero)
        wantsLayer = true
        name.font = Theme.font(20, .medium); name.textColor = .white
        addSubview(name)
        days.forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func become(_ first: Int) { name.stringValue = Day.date(first).formatted(.dateTime.month(.wide).year()); name.sizeToFit() }
    func place(step: CGFloat) { for (i, t) in days.enumerated() { t.setFrameOrigin(NSPoint(x: CGFloat(i) * step + 6, y: 36)) } }
}

final class MonthCell: PictureView {
    private(set) var day: Int
    private var events: [CalendarEvent] = []
    private var today = false
    var over = false { didSet { if over != oldValue { repaint() } } }

    init(day: Int) {
        self.day = day
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.button)
    }
    /// The same cell for another day.
    func become(_ d: Int) { if d != day || drawnWidth > 0 { wipe() }; day = d; over = false; events = [] }
    override func accessibilityLabel() -> String? { Day.date(day).formatted(date: .complete, time: .omitted) }
    required init?(coder: NSCoder) { fatalError() }

    func set(events: [CalendarEvent], today: Bool) {
        guard events != self.events || today != self.today || wantedWidth == 0 else { return }
        self.events = events; self.today = today; repaint()
    }
    override var sliver: CGFloat { 14 }
    override func painter() -> (CGSize) -> Void {
        let day = day, events = events, today = today, over = over
        return { Self.paint($0, day, events, today, over) }
    }
    nonisolated private static func paint(_ size: CGSize, _ day: Int, _ events: [CalendarEvent], _ today: Bool, _ over: Bool) {
        let w = size.width, bounds = NSRect(origin: .zero, size: size)
        let r = bounds.insetBy(dx: today ? 1 : 0.5, dy: today ? 1 : 0.5), shape = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
        Theme.raised.setFill(); shape.fill()
        if over { Theme.sky.withAlphaComponent(0.1).setFill(); shape.fill() }
        (today ? Theme.pink : over ? Theme.sky.withAlphaComponent(0.4) : Theme.line).setStroke()
        shape.lineWidth = today ? 2 : 1; shape.stroke()
        let number = NSAttributedString(string: "\(Day.calendar.component(.day, from: Day.date(day)))", attributes: [.font: Theme.font(14, .bold), .foregroundColor: NSColor.white])
        number.draw(at: NSPoint(x: 8, y: 6))
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
        let fits = events.count > 4 ? 3 : 4
        for (i, e) in events.prefix(fits).enumerated() {
            let y = 28 + CGFloat(i) * 17
            NSColor(hex: e.color).setFill()
            NSBezierPath(roundedRect: NSRect(x: 8, y: y + 2, width: 3, height: 11), xRadius: 1.5, yRadius: 1.5).fill()
            (e.title as NSString).draw(with: NSRect(x: 16, y: y, width: max(0, w - 22), height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: Theme.font(11.5), .foregroundColor: NSColor.white, .paragraphStyle: style])
        }
        if events.count > fits { ("+\(events.count - fits) more" as NSString).draw(at: NSPoint(x: 8, y: 28 + CGFloat(fits) * 17), withAttributes: [.font: Theme.font(11), .foregroundColor: Theme.mute]) }
    }
}
