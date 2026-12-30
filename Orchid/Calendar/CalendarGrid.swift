import SwiftUI
import AppKit

/// The week and open-day calendar. It's AppKit rather than SwiftUI so scrolling stays at the display's full frame rate:
/// each day is one layer that's drawn once and then only moved.
final class CalendarGrid: NSView {
    private unowned let model: AppModel
    private let scroll = NSScrollView()
    private let doc = GridDocument()
    private let axisClip = AxisBox()
    private let axis = HourAxis()
    private let nowPill = NowPill()
    private let nowLine = NowLine()
    private let headerBox = HeaderBox()
    private var columns: [Int: DayColumn] = [:]
    private var headers: [Int: DayHeader] = [:]
    private var colW: CGFloat = 0
    private var shownDays = 7
    private var revision = -1
    private var selected = 0
    private var toolbarWidth: CGFloat = 0
    private var ready = false
    private var hovered: (day: Int, id: String)?

    // Animation of column width and position, used to open and close a day.
    private var link: CADisplayLink?
    private var animStart: CFTimeInterval = 0
    private var animFrom = (w: CGFloat(0), x: CGFloat(0), y: CGFloat(0))
    private var animTo = (w: CGFloat(0), x: CGFloat(0), y: CGFloat(0))
    private var animLength: CFTimeInterval = 0.26

    /// A side panel sliding: the columns go from one width to another as the space changes, stretched rather than redrawn.
    private struct Slide { var area: (from: CGFloat, to: CGFloat); var w: (from: CGFloat, to: CGFloat); var x: (from: CGFloat, to: CGFloat); var day: CGFloat; var days: Int; var home: CGFloat }
    private var slide: Slide?
    private(set) var resizing = false
    /// While anything changes width nothing is redrawn; the columns are drawn again, sharp, when it's done.
    private var moving: Bool { slide != nil || resizing || zoom != nil || (link != nil && animFrom.w != animTo.w) }
    private var pillLink: CADisplayLink?
    private var pillTime: CFTimeInterval = 0

    override var isFlipped: Bool { true }

    /// The open day is a second grid, a single day wide, on its own card over the week.
    let isDay: Bool
    private var inFront: Bool { model.dayOpen == isDay }

    init(model: AppModel, isDay: Bool = false) {
        self.isDay = isDay
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = Theme.radius
        layer?.cornerCurve = .continuous

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.usesPredominantAxisScrolling = true
        scroll.documentView = doc
        scroll.contentView.postsBoundsChangedNotifications = true
        doc.grid = self
        doc.wantsLayer = true
        axisClip.wantsLayer = true
        axisClip.grid = self
        // The days slide by under the hour bubbles, so nothing cuts them off there; the card's own edge does.
        scroll.clipsToBounds = false; scroll.contentView.clipsToBounds = false
        axis.build()
        nowPill.press = { [weak self] in
            guard let self else { return }
            if let call = model.dueCall { model.join(call); return }
            model.present(from: unit(doc.convert(NSPoint(x: nowPill.frame.maxX, y: nowPill.frame.midY), from: axisClip)))
        }
        axisClip.addSubview(axis)
        axisClip.addSubview(nowPill)
        addSubview(scroll)
        addSubview(axisClip)
        addSubview(headerBox)
        headerBox.grid = self
        doc.addSubview(nowLine)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        center.addObserver(self, selector: #selector(swipeBegan), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        center.addObserver(self, selector: #selector(settled), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        watcher = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in guard let self else { return e }
            if takes(e) { return nil }
            if Bench.isOn, e.window == nil, inFront { scroll.scrollWheel(with: e); return nil }
            return e
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self); if let watcher { NSEvent.removeMonitor(watcher) } }
    nonisolated(unsafe) private var watcher: Any?

    // MARK: Layout

    private var area: CGFloat { max(1, bounds.width - GridMetrics.axis) }
    private var offset: NSPoint { scroll.contentView.bounds.origin }

    /// As many days as stay readable, down to two.
    private func daysThatFit(_ given: CGFloat? = nil) -> Int { let area = given ?? area; return area >= 840 ? 7 : area >= 450 ? 3 : area >= 240 ? 2 : 1 }

    override func layout() {
        super.layout()
        guard bounds.width > GridMetrics.axis + 40, bounds.height > 40 else { return }
        scroll.frame = NSRect(x: GridMetrics.axis, y: 0, width: area, height: bounds.height)
        axisClip.frame = NSRect(x: 0, y: 0, width: GridMetrics.axis, height: bounds.height)
        axis.build()
        fitHours()
        axis.frame.size = NSSize(width: GridMetrics.axis, height: GridMetrics.height)
        headerBox.frame = NSRect(x: GridMetrics.axis, y: 0, width: area, height: bounds.height)
        if let s = slide {
            let p = s.area.to == s.area.from ? 1 : min(1, max(0, (area - s.area.from) / (s.area.to - s.area.from)))
            let w = s.w.from + (s.w.to - s.w.from) * p
            let from = s.day * s.w.from - s.x.from, to = s.day * s.w.to - s.x.to
            setWidth(w, x: s.day * w - (from + (to - from) * p), y: offset.y)
            return
        }
        if resizing {
            let first = offset.x / max(1, colW), w = area / CGFloat(isDay ? 1 : shownDays)
            setWidth(w, x: first * w, y: offset.y)
            return
        }
        if link != nil { finishAnimation() }
        // Laid out again at the same size, which is no reason to stop the days.
        if swipe != nil, colW == (isDay ? area : (area / CGFloat(daysThatFit())).rounded(.down)) { return }
        halt(atDay: true)

        let was = shownDays
        let first = colW > 0 ? offset.x / colW : 0
        if isDay {
            setWidth(area, x: CGFloat(selected) * area, y: offset.y)
        } else {
            shownDays = daysThatFit()
            let w = (area / CGFloat(shownDays)).rounded(.down)
            let anchor = was == shownDays ? first : CGFloat(anchorDay(first: Int(first.rounded()), was: was))
            setWidth(w, x: anchor * w, y: offset.y)
        }
        if !ready {
            ready = true
            goNow(animated: false)
        }
    }

    /// Called as a side panel starts to slide, with how much wider or narrower the calendar ends up.
    func willSlide(by change: CGFloat) {
        guard ready, colW > 0, !Still.on else { return }
        if link != nil { finishAnimation() }
        halt(atDay: true)
        let end = max(1, area + change), home = slide?.home ?? offset.x / colW
        if isDay {
            slide = Slide(area: (area, end), w: (colW, end), x: (offset.x, CGFloat(selected) * end), day: CGFloat(selected), days: shownDays, home: home)
        } else {
            let days = daysThatFit(end), w = (end / CGFloat(days)).rounded(.down), was = shownDays
            var day = home
            if days != was { shownDays = days; day = CGFloat(anchorDay(first: Int(home.rounded()), was: was)); shownDays = was }
            slide = Slide(area: (area, end), w: (colW, w), x: (offset.x, day * w), day: day, days: days, home: home)
        }
        if let s = slide, s.w.to < colW {
            // Days about to come into view are made now, not halfway through.
            let first = max(0, Int(s.day.rounded(.down)))
            for i in first...min(Day.count - 1, first + s.days) where columns[i] == nil { make(i) }
            for i in columns.keys where i >= first && i <= first + s.days { columns[i]?.write(at: s.w.to) }
        } else if let s = slide {
            // Painted at the width they'll end up with, and shown the moment they get there.
            let first = max(0, Int(s.day.rounded(.down)))
            for i in first...min(Day.count - 1, first + s.days) { columns[i]?.write(at: s.w.to, hold: true) }
        }
    }
    func didSlide() {
        guard let s = slide else { return }
        slide = nil
        shownDays = s.days
        needsLayout = true; layoutSubtreeIfNeeded()
        sharpen()
    }

    /// The tasks panel's edge being dragged.
    func willResize() { if link != nil { finishAnimation() }; halt(atDay: true); slide = nil; resizing = true }
    func didResize() {
        resizing = false
        let days = daysThatFit()
        if !isDay, days != shownDays {
            let was = shownDays, first = Int((offset.x / colW).rounded())
            shownDays = days
            let w = (area / CGFloat(days)).rounded(.down)
            animate(width: w, x: CGFloat(anchorDay(first: first, was: was)) * w, y: offset.y, length: 0.22)
        } else { needsLayout = true; layoutSubtreeIfNeeded(); sharpen() }
    }

    private func sharpen() { for c in columns.values { c.stretching = false }; for c in columns.values where c.wantedWidth != c.bounds.width && c.visibleRect.width > 0 { c.write() } }
    /// The first day to show so `day` is in view: a full week starts the day before.
    private func lead(_ day: Int) -> Int { max(0, shownDays == 7 ? day - 1 : day) }

    /// When the number of days changes, stay on today, or on the day that was selected.
    private func anchorDay(first: Int, was: Int) -> Int {
        let shown = first..<(first + was)
        let day = shown.contains(model.today) ? model.today : (was == 7 && shown.contains(selected)) ? selected : first
        return lead(day)
    }

    private func setWidth(_ w: CGFloat, x: CGFloat, y: CGFloat) {
        let changed = w != colW
        colW = w
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if changed { doc.setFrameSize(NSSize(width: w * CGFloat(Day.count), height: GridMetrics.height)) }
        move(to: NSPoint(x: x, y: y))
        if changed { for (i, c) in columns { place(c, i) } }
        refresh()
        CATransaction.commit()
    }

    private func move(to p: NSPoint) {
        let maxX = max(0, doc.frame.width - scroll.contentView.bounds.width)
        let maxY = max(0, GridMetrics.height - scroll.contentView.bounds.height)
        scroll.contentView.setBoundsOrigin(NSPoint(x: min(max(0, p.x), maxX), y: min(max(0, p.y), maxY)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private static let weekday: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE"); return f }()

    /// Days and pills that went out of view, to be used again.
    private var spares: [DayColumn] = [], sparePills: [DayHeader] = []
    private func make(_ i: Int) {
        let c = spares.popLast() ?? DayColumn(day: i)
        c.become(i)
        c.isHidden = false
        if c.superview == nil { doc.addSubview(c, positioned: .below, relativeTo: nowLine) }
        columns[i] = c
        c.frame = NSRect(x: CGFloat(i) * colW, y: 0, width: colW, height: GridMetrics.height)
        fill(c)
    }

    private func place(_ column: DayColumn, _ index: Int) {
        column.stretching = moving
        let frame = NSRect(x: CGFloat(index) * colW, y: 0, width: colW, height: GridMetrics.height)
        if column.frame != frame {
            column.frame = frame
            if !moving, column.wantedWidth != colW { column.write() }
            // Dragged much narrower than it was drawn, so it's drawn again before it looks squeezed.
            else if resizing, column.wantedWidth > colW * 1.08, column.visibleRect.width > 0 { column.write() }
        }
    }

    // MARK: Hour bubbles

    private var scrolling = false
    @objc private func swipeBegan() { scrolling = true }

    private var lastX: CGFloat = -1
    private var nearAxis = false
    private var grow: Task<Void, Never>?

    /// The hour bubbles get small while the days go by, and spring back half a second after, or when the mouse comes close.
    private func swiped() {
        guard offset.x != lastX else { return }
        let first = lastX < 0
        lastX = offset.x
        if first || nearAxis || moving { return }
        axis.mini = true
        let still = !scrolling
        grow?.cancel()
        grow = Task { [weak self] in try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { self?.axis.mini = false; if still { self?.settled() } } }
    }
    func checkAxis() {
        guard let window else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        nearAxis = bounds.contains(p) && p.x < GridMetrics.axis + 60
        if nearAxis { grow?.cancel(); axis.mini = false }
    }
    func wheel(_ e: NSEvent) { scroll.scrollWheel(with: e) }

    @objc private func scrolled() {
        guard ready, colW > 0 else { return }
        swiped()
        if nowLine.lit, NSApp.currentEvent?.type == .scrollWheel { nowLine.lit = false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if offset.x == seenX, link == nil, slide == nil, !resizing {
            // Up and down, only the hours and the titles under the date pills have to follow.
            axis.setFrameOrigin(NSPoint(x: 0, y: -offset.y))
            moveNow()
            for (i, h) in headers { columns[i]?.keepTitles(below: offset.y + h.frame.maxY + 3) }
        } else { refresh() }
        CATransaction.commit()
    }
    private var seenX: CGFloat = -1

    /// Makes sure the days in view exist, and moves the hour column and day pills along with them.
    private func refresh() {
        seenX = offset.x
        let x = offset.x, first = Int((x / colW).rounded(.down)), last = Int(((x + area) / colW).rounded(.up))
        let near = isDay ? 1 : 4, live = max(0, first - near)...min(Day.count - 1, last + near)
        if slide == nil { for i in Array(columns.keys) where !live.contains(i) { if let c = columns.removeValue(forKey: i) { c.isHidden = true; c.clear(); spares.append(c) } } }
        for i in live where columns[i] == nil { make(i) }
        // Days just off screen are left as they were after a change of width, and drawn again as they come near.
        if !moving, link == nil { for i in (first - 1)...(last + 1) { if let c = columns[i], c.wantedWidth != colW { c.write() } } }
        for (i, c) in columns { c.lean(CGFloat(i) * colW - x) }
        axis.setFrameOrigin(NSPoint(x: 0, y: -offset.y))
        moveNow()
        layoutHeaders(first: first, last: last)

        let lead = Int((x / colW).rounded())
        let days = lead...min(Day.count - 1, lead + (isDay ? 1 : shownDays) - 1)
        // Only the calendar in front says which days are showing.
        if inFront, days != model.visible, link == nil, slide == nil {
            // The toolbar's dates keep up with a swipe a few times a second; setting them again for every day would hold it up.
            upcoming = days
            if telling == nil {
                telling = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(self?.scrolling == true || self?.axis.mini == true ? 120 : 1))
                    guard let self else { return }
                    telling = nil
                    guard inFront, let days = upcoming else { return }
                    if model.visible != days { model.visible = days }
                    model.need(days)
                }
            }
        }
    }

    private var upcoming: ClosedRange<Int>?, telling: Task<Void, Never>?

    private func joinable(_ c: DayColumn) -> Set<String> { c.day == model.today ? Set(c.blocks.filter(model.canJoin).map(\.id)) : [] }
    private func fill(_ c: DayColumn) {
        let before = c.look
        defer { if c.look != before || c.wantedWidth == 0 { c.refresh() } }
        c.today = c.day == model.today
        c.past = c.day < model.today
        c.picked = !isDay && c.day == selected
        c.big = isDay
        c.blocks = model.blocks(c.day)
        c.live = joinable(c)
        c.sleep = model.data.sleep.count == 7 ? model.data.sleep[Day.weekday(c.day)] : nil
    }

    func update(revision: Int, selected: Int, toolbarWidth: CGFloat) {
        let dataChanged = revision != self.revision, picked = selected != self.selected, bar = toolbarWidth != self.toolbarWidth
        guard dataChanged || picked || bar else { return }
        let old = self.selected
        self.revision = revision; self.selected = selected; self.toolbarWidth = toolbarWidth
        if dataChanged {
            columns.values.forEach(fill)
            for (i, h) in headers where h.allDay != model.allDay(i) { h.isHidden = true; sparePills.append(h); headers[i] = nil }
        } else if picked {
            for i in [old, selected] { columns[i]?.pick(!isDay && i == selected) }
        }
        if ready, colW > 0 { refresh() }
    }

    // MARK: Day pills

    private func layoutHeaders(first: Int, last: Int) {
        // Two more on each side, so none has to be made in the middle of a swipe.
        let live = max(0, first - 2)...min(Day.count - 1, last + 2)
        var restless = false
        for i in Array(headers.keys) where !live.contains(i) { if let h = headers.removeValue(forKey: i) { h.isHidden = true; sparePills.append(h) } }
        for i in live {
            let pill: DayHeader
            if let h = headers[i] { pill = h } else {
                if let h = sparePills.popLast() { h.become(i, allDay: model.allDay(i)); h.isHidden = false; pill = h }
                else { pill = DayHeader(day: i, allDay: model.allDay(i)); headerBox.addSubview(pill) }
                headers[i] = pill
            }
            pill.set(today: i == model.today, picked: !isDay && i == selected, big: isDay, planHidden: model.noPlan.contains(i))
            let size = pill.fit(maxWidth: colW - 12)
            let x = CGFloat(i) * colW - offset.x + 6
            // Days under the floating toolbar step down below it.
            let under = x + size.width > area - toolbarWidth - 20
            if pill.fall(to: under ? 50 : 0) { restless = true }
            pill.place(NSRect(x: x, y: 8 + pill.lift, width: size.width, height: size.height))
            // A day that has gone past the left edge takes its pill with it, not leaving a piece beside the first day's.
            let clear = min(1, max(0, (x + size.width) / 30))
            if pill.alphaValue != clear { pill.alphaValue = clear }
            columns[i]?.keepTitles(below: offset.y + pill.frame.maxY + 3)
        }
        if restless, pillLink == nil {
            pillTime = CACurrentMediaTime()
            pillLink = displayLink(target: self, selector: #selector(settlePills))
            pillLink?.add(to: .main, forMode: .common)
        }
    }

    /// Pills glide down under the toolbar and back up beside it, however fast the days go by.
    @objc private func settlePills(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = CGFloat(min(1.0 / 30, now - pillTime))
        pillTime = now
        CATransaction.begin(); CATransaction.setDisableActions(true)
        var restless = false
        for pill in headers.values { if pill.step(dt) { restless = true }; columns[pill.day]?.keepTitles(below: offset.y + pill.frame.maxY + 3) }
        CATransaction.commit()
        if !restless { pillLink?.invalidate(); pillLink = nil }
    }

    func headerClicked(_ day: Int) { if isDay { model.closeDay() } else { model.openDay(day) } }

    // MARK: Now

    func moveNow() {
        let y = GridMetrics.y(model.minute)
        nowLine.isHidden = colW == 0
        nowLine.frame = NSRect(x: CGFloat(model.today) * colW, y: y - 8, width: colW, height: 16)
        // After midnight it's still the day before's column, so the pill says which day it really is.
        // For a call that's about to start, the time becomes a way in.
        if let call = model.dueCall { nowPill.set(call.start > model.minute ? "Join \u{00b7} \(call.start - model.minute) min" : "Join \u{00b7} now", join: true) }
        else { nowPill.set((model.minute >= 1440 ? Self.weekday.string(from: Date()) + " " : "") + Clock.short(model.minute)) }
        if let c = columns[model.today] { let live = joinable(c); if live != c.live { c.live = live; c.refresh() } }
        nowPill.frame.origin = NSPoint(x: 3, y: y - nowPill.frame.height / 2 - offset.y)
        axis.near = model.minute
    }

    func goNow(animated: Bool) {
        guard colW > 0 else { return }
        let day = lead(model.today)
        // With enough room the day starts at 8, so all of it shows up to midnight.
        let eight = GridMetrics.y(480) - GridMetrics.head, fits = model.minute >= 480 && GridMetrics.y(model.minute) < eight + bounds.height * 0.95 && GridMetrics.y(1200) < eight + bounds.height
        let target = NSPoint(x: CGFloat(day) * colW, y: fits ? eight : GridMetrics.y(model.minute) - bounds.height * 0.35)
        if animated { glide(to: target) } else { move(to: target); refresh() }
    }

    private func overNowLine(_ p: NSPoint) -> Bool {
        abs(p.y - GridMetrics.y(model.minute)) <= 8 && Int(p.x / colW) == model.today
    }

    private func unit(_ p: NSPoint) -> UnitPoint {
        guard let content = window?.contentView else { return .center }
        let w = doc.convert(p, to: nil)
        return UnitPoint(x: w.x / content.bounds.width, y: 1 - w.y / content.bounds.height)
    }

    /// Where the mouse is, if it's on the current-time line.
    func pointOnNowLine() -> UnitPoint? {
        guard let window, colW > 0 else { return nil }
        let p = doc.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard scroll.contentView.bounds.contains(p), overNowLine(p) else { return nil }
        return unit(p)
    }

    // MARK: Mouse

    func moved(_ p: NSPoint) {
        guard colW > 0, !moving else { return }
        // The last few points belong to the edge of the tasks panel.
        if model.panelShown, p.x - offset.x > area - 8 { left(); return }
        let day = Int(p.x / colW)
        nowLine.lit = overNowLine(p)
        checkAxis()
        let block = nowLine.lit ? nil : columns[day]?.block(at: NSPoint(x: p.x - CGFloat(day) * colW, y: p.y))
        if hovered?.id != block?.id || hovered?.day != day {
            if let h = hovered { columns[h.day]?.hover = nil }
            hovered = block.map { (day, $0.id) }
            columns[day]?.hover = block?.id
        }
        if stirred != day { stirred.flatMap { columns[$0] }?.stir(nil) }
        stirred = day
        columns[day]?.stir(nowLine.lit || block != nil ? nil : NSPoint(x: p.x - CGFloat(day) * colW, y: p.y))
        let onEdge = block.flatMap { columns[day]?.edge(at: NSPoint(x: p.x - CGFloat(day) * colW, y: p.y), in: $0) } != nil
        (onEdge ? NSCursor.resizeUpDown : nowLine.lit || block != nil ? NSCursor.pointingHand : NSCursor.arrow).set()
        if !isDay, day != selected, link == nil { model.selected = day }
    }
    private var stirred: Int?
    func left() {
        if let h = hovered { columns[h.day]?.hover = nil }
        hovered = nil; nowLine.lit = false
        stirred.flatMap { columns[$0] }?.stir(nil); stirred = nil
        checkAxis()
    }
    private struct Drag {
        enum Kind { case new, move, top, bottom }
        var kind: Kind
        var block: Block?
        var from: NSPoint
        var day: Int
        var start: Int
        var end: Int
        var live = false
    }
    private var drag: Drag?
    private let ghost = DragGhost()

    private func minute(_ y: CGFloat) -> Int { Int((y / GridMetrics.perMinute / 15).rounded(.down)) * 15 + GridMetrics.start }

    func pressed(_ p: NSPoint) {
        guard colW > 0, link == nil else { return }
        // A press while the days still go by only stops them.
        if let s = swipe { if let c = s.coast, abs(c.end - offset.x) < 6 { halt(atDay: true) } else { release(0); return } }
        let day = Int(p.x / colW), local = NSPoint(x: p.x - CGFloat(day) * colW, y: p.y)
        let column = columns[day]
        if let b = column?.block(at: local), !b.isRoutine {
            let edge = column?.edge(at: local, in: b)
            drag = Drag(kind: edge == .top ? .top : edge == .bottom ? .bottom : .move, block: b, from: p, day: b.day, start: b.start, end: b.end)
        } else {
            // Your routine is only a background, so an event can be drawn over it.
            let at = minute(p.y)
            drag = Drag(kind: .new, block: nil, from: p, day: day, start: at, end: at + 15)
        }
    }

    func dragged(_ p: NSPoint) {
        guard var d = drag else { return }
        if !d.live {
            guard hypot(p.x - d.from.x, p.y - d.from.y) > 4 else { return }
            if d.kind == .new, overNowLine(d.from) || abs(p.y - d.from.y) < 4 { return }
            if let b = d.block, !b.canMove { return }
            d.live = true
            doc.addSubview(ghost)
        }
        let top = GridMetrics.start, bottom = GridMetrics.end
        switch d.kind {
        case .new:
            let a = minute(d.from.y), b = minute(p.y)
            d.start = max(top, min(a, b)); d.end = min(bottom, max(a, b) + 15)
        case .move:
            guard let b = d.block else { return }
            let shift = Int(((p.y - d.from.y) / GridMetrics.perMinute / 15).rounded()) * 15, length = b.end - b.start
            d.start = min(max(top, b.start + shift), bottom - min(length, bottom - top)); d.end = d.start + length
            d.day = min(max(0, Int(p.x / colW)), Day.count - 1)
        case .top: d.start = max(top, min(minute(p.y), d.end - 15))
        case .bottom: d.end = min(bottom, max(minute(p.y) + 15, d.start + 15))
        }
        drag = d
        ghost.title = d.block?.title ?? "New event"
        ghost.color = NSColor(hex: d.block?.color ?? model.calendarColor(model.defaultCalendar ?? ""))
        ghost.time = Clock.range(d.start, d.end)
        ghost.frame = NSRect(x: CGFloat(d.day) * colW + 3, y: GridMetrics.y(d.start), width: colW - 6, height: CGFloat(d.end - d.start) * GridMetrics.perMinute - 2)
        ghost.needsDisplay = true
        if let id = d.block?.id { columns[d.block!.day]?.lifted = id }
        doc.autoscrollIfNeeded()
    }

    func released(_ p: NSPoint) {
        guard let d = drag else { return }
        drag = nil
        ghost.removeFromSuperview()
        if let b = d.block { columns[b.day]?.lifted = nil }
        guard d.live else { clicked(d.from); return }
        if let b = d.block { model.moved(b, day: d.day, start: d.start, end: d.end) }
        else { model.startEvent(day: d.day, from: d.start, to: d.end) }
    }

    /// A single click never makes an event. It opens what's there, or closes the panel.
    private func clicked(_ p: NSPoint) {
        let day = Int(p.x / colW), local = NSPoint(x: p.x - CGFloat(day) * colW, y: p.y)
        // A tick next to the line is still a tick.
        if let block = columns[day]?.block(at: local), let task = block.task, columns[day]?.tick(at: local, in: block) == true { model.toggle(task.id); return }
        if let block = columns[day]?.block(at: local), columns[day]?.join(at: local, in: block) == true { model.join(block); return }
        if overNowLine(p) { model.present(from: unit(p)); return }
        guard let block = columns[day]?.block(at: local) else { model.finishEditing(); return }
        if block.id == Block.draftID { return }
        model.open(block)
    }
    func showHovered() {
        guard let h = hovered, let block = columns[h.day]?.blocks.first(where: { $0.id == h.id }) else { return }
        model.open(block)
    }

    // MARK: Moving
    func swipe(by dx: CGFloat) { drag(dx, at: CACurrentMediaTime()) }
    func swipeStart() {}
    /// Up or down, for the check. False once it can't go further.
    func roll(by dy: CGFloat) -> Bool {
        let most = max(0, doc.frame.height - scroll.contentView.bounds.height), y = min(max(0, offset.y + dy), most)
        scroll.contentView.scroll(to: NSPoint(x: offset.x, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
        return y > 0 && y < most
    }
    func swipeEnd() { release(0) }

    func select(_ day: Int) {
        let day = min(max(0, day), Day.count - 1)
        model.selected = day
        if isDay { selected = day; glide(to: NSPoint(x: CGFloat(day) * colW, y: offset.y)); return }
        let x = CGFloat(day) * colW
        if x < offset.x { glide(to: NSPoint(x: x, y: offset.y)) }
        else if x + colW > offset.x + area { glide(to: NSPoint(x: x + colW - area, y: offset.y)) }
    }

    func show(_ day: Int) { guard colW > 0 else { return }; halt(); move(to: NSPoint(x: CGFloat(lead(day)) * colW, y: offset.y)); refresh() }

    func page(_ by: Int) {
        guard colW > 0 else { return }
        if isDay {
            // A week on, as in the planner. It comes in from the side as the next day would, without passing the six between.
            let day = min(max(0, model.selected + by * 7), Day.count - 1), from = min(max(0, day - by), Day.count - 1)
            move(to: NSPoint(x: CGFloat(from) * colW, y: offset.y)); refresh(); select(day); return
        }
        model.selected += by * shownDays
        let first = Int((offset.x / colW).rounded())
        glide(to: NSPoint(x: CGFloat(first + by * shownDays) * colW, y: offset.y))
    }

    func scrollHours(_ by: CGFloat) { glide(to: NSPoint(x: offset.x, y: offset.y + by * 60 * GridMetrics.perMinute), length: 0.16) }

    // MARK: Taller and shorter hours

    /// From one level to the next, with the hour under the mouse staying where it is.
    private struct Zoom { let from: CGFloat, to: CGFloat, minute: CGFloat, y: CGFloat, link: CADisplayLink, began: CFTimeInterval }
    private var zoom: Zoom?
    private var scaled: CGFloat = 1.6
    private var pinched: CGFloat = 0

    /// The window got higher or lower, or the other calendar changed the level.
    private func fitHours() {
        guard zoom == nil else { return }
        let want = GridMetrics.fitting(bounds.height, level: model.hourLevel)
        guard abs(want - scaled) > 0.0001 || abs(want - GridMetrics.perMinute) > 0.0001 else { return }
        let y = bounds.height * 0.35, at = (offset.y + y) / scaled
        scale(to: want, minute: at, y: y)
        repaint()
    }
    private func scale(to s: CGFloat, minute: CGFloat, y: CGFloat) {
        GridMetrics.perMinute = s; scaled = s
        CATransaction.begin(); CATransaction.setDisableActions(true)
        axis.frame.size = NSSize(width: GridMetrics.axis, height: GridMetrics.height)
        axis.place()
        if colW > 0 {
            doc.setFrameSize(NSSize(width: colW * CGFloat(Day.count), height: GridMetrics.height))
            for (i, c) in columns { place(c, i) }
            move(to: NSPoint(x: offset.x, y: minute * s - y))
            refresh()
        }
        CATransaction.commit()
    }
    /// Lines and words at their new height: now for what's in view, and for the rest as it comes near.
    private func repaint() { for c in columns.values { c.stretching = false; c.rescale(now: c.visibleRect.width > 0) } }

    func changeHours(to level: Int) {
        let level = min(max(0, level), GridMetrics.levels.count - 1), to = GridMetrics.fitting(bounds.height, level: level)
        guard level != model.hourLevel, ready, colW > 0 else { return }
        if link != nil { finishAnimation() }
        halt(atDay: true); endZoom()
        var y = bounds.height / 2
        if let window { let p = convert(window.mouseLocationOutsideOfEventStream, from: nil); if bounds.contains(p) { y = p.y } }
        let minute = (offset.y + y) / scaled
        model.hourLevel = level
        if Still.on { scale(to: to, minute: minute, y: y); repaint(); return }
        let l = displayLink(target: self, selector: #selector(zooming))
        zoom = Zoom(from: scaled, to: to, minute: minute, y: y, link: l, began: CACurrentMediaTime())
        l.add(to: .main, forMode: .common)
    }
    @objc private func zooming(_ link: CADisplayLink) {
        guard let z = zoom else { link.invalidate(); return }
        let t = min(1, (CACurrentMediaTime() - z.began) / 0.24)
        if t >= 1 { endZoom(); return }
        scale(to: z.from + (z.to - z.from) * CGFloat(1 - pow(1 - t, 3)), minute: z.minute, y: z.y)
    }
    private func endZoom() {
        guard let z = zoom else { return }
        z.link.invalidate(); zoom = nil
        scale(to: z.to, minute: z.minute, y: z.y)
        repaint()
    }
    /// A pinch clicks from one level to the next, like the steps of a volume knob.
    func pinch(_ e: NSEvent) {
        if e.phase.contains(.began) { pinched = 0 }
        pinched += e.magnification
        guard abs(pinched) > 0.16 else { return }
        let to = model.hourLevel + (pinched > 0 ? -1 : 1)
        pinched = 0
        guard GridMetrics.levels.indices.contains(to) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        changeHours(to: to)
    }
    override func magnify(with e: NSEvent) { pinch(e) }

    // MARK: Swiping sideways

    /// Two fingers moving the days, and the days coming to rest afterwards.
    private struct Swipe { var ahead: CGFloat = 0, recent: [(at: TimeInterval, by: CGFloat)] = [], coast: Coast?, since: CFTimeInterval = 0, shown: CGFloat = 0 }
    private var swipe: Swipe?
    private var swipeLink: CADisplayLink?
    /// The gesture that's going on: not known yet which way it goes, sideways, or up and down, which is the scroll view's.
    /// For measuring: what the scroll view does with the same events by itself.
    var plain = false
    private enum Way { case open([NSEvent]), sideways, upright }
    private var way = Way.upright

    /// Sideways gestures on the trackpad are followed here, because the scroll view stops them wherever they run out.
    private func takes(_ e: NSEvent) -> Bool {
        // Measuring sends events that don't belong to a window.
        let made = Bench.isOn && e.window == nil
        guard made || e.window === window, inFront, ready, colW > 0, !Still.on, slide == nil, !resizing else { return false }
        if e.phase == [], e.momentumPhase == [] { return false }
        gestures += 1
        if made, plain { return false }
        if e.phase.contains(.mayBegin) || e.phase.contains(.began) {
            if !made { guard let root = window?.contentView, let v = root.hitTest(root.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow), v.isDescendant(of: self), !isHiddenOrHasHiddenAncestor else { way = .upright; return false } }
            // Fingers on the trackpad hold the days where they are.
            if swipe != nil { hold() }
            if e.phase.contains(.mayBegin) { way = .upright; return false }
            way = .open([])
        }
        switch way {
        case .upright:
            // The fingers rested on the days and left again without going anywhere.
            if let s = swipe, s.coast == nil, e.phase.contains(.cancelled) || e.phase.contains(.ended) { release(0) }
            return false
        case .open(let held):
            let all = held + [e], x = all.reduce(0) { $0 + abs($1.scrollingDeltaX) }, y = all.reduce(0) { $0 + abs($1.scrollingDeltaY) }
            if x + y < 2 || (x == y && x + y < 6), all.count < 4, !e.phase.contains(.ended), !e.phase.contains(.cancelled) { way = .open(all); return true }
            if x > y {
                way = .sideways
                all.forEach(follow)
            } else {
                way = .upright
                if swipe != nil { release(0) }
                // Up and down is the scroll view's own, with this event going its usual way. Only what was held back is handed over.
                held.forEach { scroll.scrollWheel(with: $0) }
                return false
            }
            return true
        case .sideways: follow(e); return true
        }
    }
    private func follow(_ e: NSEvent) {
        // What macOS adds after the fingers are gone is left out; the days have their own way to come to rest.
        guard e.momentumPhase == [] else { return }
        if e.scrollingDeltaX != 0 { drag(-e.scrollingDeltaX * Coast.gain, at: e.timestamp) }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) { release(speed(at: e.timestamp)) }
    }
    /// The last twentieth of a second or so says how fast the fingers went. Resting before letting go leaves nothing.
    private func speed(at now: TimeInterval) -> CGFloat {
        guard let last = swipe?.recent.last, now - last.at < 0.05 else { return 0 }
        let near = swipe!.recent.filter { last.at - $0.at < 0.06 }
        guard near.count > 1 else { return 0 }
        let v = near.dropFirst().reduce(0) { $0 + $1.by } / CGFloat(max(0.008, last.at - near[0].at))
        return min(6000, max(-6000, v))
    }
    private func hold() {
        guard swipe != nil else { return }
        swipe = Swipe()
    }
    func drag(_ by: CGFloat, at now: TimeInterval) {
        // A glide that was still going on ends where it is, or both would move the days.
        if link != nil { if animFrom.w == animTo.w { link?.invalidate(); link = nil } else { finishAnimation() } }
        endZoom(); grow?.cancel()
        if swipe == nil || swipe?.coast != nil { swipe = Swipe() }
        scrolling = true
        swipe?.ahead += by
        swipe?.recent.append((now, by))
        if (swipe?.recent.count ?? 0) > 24 { swipe?.recent.removeFirst(12) }
        run()
    }
    /// Let go: from here the days slow down by themselves and end on one.
    func release(_ speed: CGFloat) {
        if swipe == nil { swipe = Swipe() }
        guard var s = swipe else { return }
        if s.ahead != 0 { move(to: NSPoint(x: offset.x + s.ahead, y: offset.y)) }
        s.ahead = 0; s.since = 0
        s.coast = Coast(x: offset.x, speed: speed, width: colW, last: max(0, Day.count - (isDay ? 1 : shownDays)))
        swipe = s
        run()
    }
    private func run() {
        guard swipeLink == nil else { return }
        swipeLink = displayLink(target: self, selector: #selector(swiping))
        swipeLink?.add(to: .main, forMode: .common)
    }
    @objc private func swiping(_ link: CADisplayLink) {
        guard var s = swipe else { link.invalidate(); swipeLink = nil; return }
        if let c = s.coast {
            // The first picture is already one frame on, or there would be one that stands still.
            if s.since == 0 { s.since = link.timestamp }
            // Never back, when a frame's time turns out earlier than the one before.
            let t = max(s.shown, CGFloat(link.targetTimestamp - s.since))
            s.shown = t; swipe = s
            if c.isDone(t) { halt(atDay: true); settled(); return }
            move(to: NSPoint(x: c.place(t), y: offset.y))
        } else if s.ahead != 0 {
            let by = s.ahead
            s.ahead = 0; swipe = s
            move(to: NSPoint(x: offset.x + by, y: offset.y))
        }
    }
    /// Something else moves the days now.
    private func halt(atDay: Bool = false) {
        guard let s = swipe else { return }
        swipe = nil; scrolling = false
        swipeLink?.invalidate(); swipeLink = nil
        guard atDay, let c = s.coast else { return }
        move(to: NSPoint(x: c.end, y: offset.y))
        if isDay, selected != c.day { selected = c.day; DispatchQueue.main.async { [model] in if model.dayOpen { model.selected = c.day } } }
    }

    /// Swipes come to rest on a whole day.
    @objc private func settled() {
        scrolling = false
        guard inFront, colW > 0 else { return }
        guard colW > 0, link == nil, swipe == nil else { return }
        let day = Int((offset.x / colW).rounded())
        if isDay { model.selected = day; selected = day }
        let x = CGFloat(day) * colW
        if abs(x - offset.x) > 0.5 { glide(to: NSPoint(x: x, y: offset.y), length: 0.2) }
    }

    /// The day card, ready to be shown: on this day, at the hours the week was showing.
    func open(_ day: Int, hours y: CGFloat) {
        selected = day
        layoutSubtreeIfNeeded()
        guard colW > 0 else { return }
        fitHours()
        if link != nil { finishAnimation() }
        halt()
        move(to: NSPoint(x: CGFloat(day) * colW, y: y)); refresh()
        columns.values.forEach(fill)
        columns[day]?.writeNow()
        layoutSubtreeIfNeeded()
    }
    /// The week behind it, with the day in view for the card to go back to.
    func reveal(_ day: Int, hours y: CGFloat) {
        guard colW > 0 else { return }
        halt(atDay: true); endZoom(); fitHours()
        selected = day
        let first = Int((offset.x / colW).rounded())
        let at = (first..<(first + shownDays)).contains(day) ? first : lead(day)
        move(to: NSPoint(x: CGFloat(at) * colW, y: y)); refresh()
        columns.values.forEach(fill)
    }
    var hours: CGFloat { offset.y }
    /// Where a day's pill and column stand on the card: what an opening day grows out of.
    func place(of day: Int) -> (x: CGFloat, width: CGFloat) {
        if let pill = headers[day] { return (GridMetrics.axis + pill.frame.minX, pill.frame.width) }
        return (GridMetrics.axis + CGFloat(day) * colW - offset.x, colW)
    }
    /// As if two fingers had moved this far, for measuring.
    var restsOnDay: Bool { swipe == nil && link == nil && abs(offset.x - (offset.x / colW).rounded() * colW) < 0.6 }
    private(set) var gestures = 0
    var across: CGFloat { offset.x }
    func nudge(_ dx: CGFloat, _ dy: CGFloat = 0) { move(to: NSPoint(x: offset.x + dx, y: offset.y + dy)) }
    var shownBlocks: Int { columns.values.reduce(0) { $0 + $1.blocks.count } }
    func scroll(to minute: Int) { glide(to: NSPoint(x: offset.x, y: GridMetrics.y(minute) - 150), length: 0.3) }

    private func glide(to p: NSPoint, length: CFTimeInterval = 0.26) { animate(width: colW, x: p.x, y: p.y, length: length) }

    private func animate(width: CGFloat, x: CGFloat, y: CGFloat, length: CFTimeInterval) {
        halt(); endZoom()
        let maxY = max(0, GridMetrics.height - bounds.height)
        animFrom = (colW, offset.x, offset.y)
        animTo = (width, x, min(max(0, y), maxY))
        if Still.on { finishAnimation(); return }
        animLength = length
        animStart = CACurrentMediaTime()
        if link == nil {
            link = displayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        let t = min(1, (CACurrentMediaTime() - animStart) / animLength)
        if t >= 1 { finishAnimation(); return }
        let e = CGFloat(animFrom.w == animTo.w ? 1 - pow(1 - t, 3) : t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2)
        let w = animFrom.w + (animTo.w - animFrom.w) * e
        // While a day opens, follow its left edge on screen, so it grows out of its own column.
        let x: CGFloat
        if animFrom.w != animTo.w {
            let day = CGFloat(selected)
            let from = day * animFrom.w - animFrom.x, to = day * animTo.w - animTo.x
            x = day * w - (from + (to - from) * e)
        } else { x = animFrom.x + (animTo.x - animFrom.x) * e }
        setWidth(w, x: x, y: animFrom.y + (animTo.y - animFrom.y) * e)
    }

    private func finishAnimation() {
        link?.invalidate(); link = nil
        setWidth(animTo.w, x: animTo.x, y: animTo.y)
        sharpen()
    }
}

class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Lets everything but the day pills through to the calendar below.
final class HeaderBox: FlippedView {
    weak var grid: CalendarGrid?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return subviews.contains { !$0.isHidden && $0.frame.contains(p) } ? self : nil
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let pill = subviews.compactMap({ $0 as? DayHeader }).first(where: { !$0.isHidden && $0.frame.contains(p) }) { grid?.headerClicked(pill.day) }
    }
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}

final class GridDocument: FlippedView {
    weak var grid: CalendarGrid?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { grid?.moved(convert(e.locationInWindow, from: nil)) }
    override func mouseExited(with e: NSEvent) { grid?.left() }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(nil)
        grid?.pressed(convert(e.locationInWindow, from: nil))
    }
    override func magnify(with e: NSEvent) { grid?.pinch(e) }
    override func mouseDragged(with e: NSEvent) { grid?.dragged(convert(e.locationInWindow, from: nil)) }
    override func mouseUp(with e: NSEvent) { grid?.released(convert(e.locationInWindow, from: nil)) }
    /// Dragging past the top or bottom brings more hours into view.
    func autoscrollIfNeeded() { if let e = NSApp.currentEvent, e.type == .leftMouseDragged { autoscroll(with: e) } }
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
}
