import AppKit
import IOSurface

/// One day. Every block is a layer of its own, so when the day gets wider or narrower all of them do, frame by frame,
/// and nothing has to be painted for it. Only their words are painted, on another thread.
final class DayColumn: FlippedView {
    private(set) var day: Int
    var blocks: [Block] = [] { didSet { spoken = [] } }
    /// Calls you can join now.
    var live: Set<String> = [] { didSet { spoken = [] } }
    var today = false
    var past = false
    var picked = false
    var big = false
    var sleep: SleepTimes? { didSet { if sleep != oldValue { placeMarks() } } }
    var hover: String? { didSet { if hover != oldValue { arrange() } } }
    /// The block being dragged, shown faintly where it was.
    var lifted: String? { didSet { if lifted != oldValue { for b in cards { b.opacity = b.block.id == lifted ? 0.35 : 1 } } } }

    /// The day's tint and hour lines. For the first day in view they reach on under the hour bubbles, to the card's edge.
    private let base = CALayer()
    private let board = CALayer(), ring = CALayer(), edge = CALayer(), sides = [CALayer(), CALayer()]
    private var cards: [BlockCard] = []

    init(day: Int) {
        self.day = day
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        CATransaction.begin(); CATransaction.setDisableActions(true)
        base.zPosition = -3
        layer?.addSublayer(base)
        board.zPosition = -1
        layer?.addSublayer(board)
        edge.backgroundColor = Theme.line.cgColor
        layer?.addSublayer(edge); edge.zPosition = -2
        for s in sides { s.backgroundColor = Theme.sky.withAlphaComponent(0.45).cgColor; s.isHidden = true; layer?.addSublayer(s) }
        ring.borderColor = .white; ring.borderWidth = 2; ring.cornerRadius = 7; ring.isHidden = true
        board.addSublayer(ring)
        CATransaction.commit()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The same column for another day, which is quicker than a new one.
    func become(_ day: Int) {
        self.day = day; hover = nil; lifted = nil; blocks = []; live = []; stir(nil)
        clear()
    }
    func clear() {
        epoch += 1; asked += busy ? 1 : 0; held = nil; wantedWidth = 0
        CATransaction.begin(); CATransaction.setDisableActions(true)
        cards.forEach { $0.removeFromSuperlayer() }; cards = []
        CATransaction.commit()
    }

    struct Look: Equatable { var blocks: [Block], live: Set<String>, today, past, picked, big: Bool, sleep: SleepTimes? }
    var look: Look { Look(blocks: blocks, live: live, today: today, past: past, picked: picked, big: big, sleep: sleep) }

    // MARK: Looks

    /// Puts what changed on screen now; the words follow a moment later.
    func refresh(at width: CGFloat? = nil) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tint()
        var old = Dictionary(cards.map { ($0.block.id, $0) }, uniquingKeysWith: { a, _ in a })
        cards = blocks.map { b in
            let c = old.removeValue(forKey: b.id) ?? BlockCard(b)
            c.dress(b, live: live.contains(b.id), scale: scale)
            c.opacity = b.id == lifted ? 0.35 : 1
            if c.superlayer == nil { board.addSublayer(c) }
            return c
        }
        old.values.forEach { $0.removeFromSuperlayer() }
        for (i, c) in cards.enumerated() { c.zPosition = CGFloat(i) }
        arrange()
        CATransaction.commit()
        write(at: width)
    }
    func pick(_ on: Bool) {
        guard on != picked else { return }
        picked = on
        CATransaction.begin(); CATransaction.setDisableActions(true); tint(); CATransaction.commit()
    }
    private func tint() {
        var c: NSColor = .clear
        if today { c = Theme.sky.withAlphaComponent(picked ? 0.126 : 0.06) }
        else if picked { c = Theme.sky.withAlphaComponent(0.07) }
        else if past { c = NSColor.black.withAlphaComponent(0.12) }
        base.backgroundColor = c.cgColor
        base.contents = Self.lines(scale)
        sides.forEach { $0.isHidden = !picked }
    }
    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    /// The hour lines, the same for every day.
    private static var lineCache: [CGSize: CGImage] = [:]
    private static func lines(_ scale: CGFloat) -> CGImage? {
        let key = CGSize(width: scale, height: GridMetrics.perMinute)
        if let l = lineCache[key] { return l }
        if lineCache.count > 8 { lineCache = [:] }
        let l = Painting.image(CGSize(width: 4, height: GridMetrics.height), scale) { size in
            Theme.line.setFill()
            for m in stride(from: GridMetrics.start, through: GridMetrics.end, by: 60) { NSRect(x: 0, y: GridMetrics.y(m), width: size.width, height: 1).fill() }
        }
        lineCache[key] = l
        return l
    }

    /// The hours got another height. What's out of view is painted when it comes near.
    func rescale(now: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true); base.contents = Self.lines(scale); CATransaction.commit()
        if now { write() } else { wantedWidth = 0 }
    }

    private func arrange() {
        let w = bounds.width, h = bounds.height
        guard w > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        arrangeEdges()
        sides[1].frame = CGRect(x: w - 1, y: 0, width: 1, height: h)
        var ringed = false
        for c in cards {
            let r = rect(c.block)
            c.place(r, under: ceiling)
            // Just over its own block, and under one that lies on top of it.
            if c.block.id == hover { ring.frame = r.insetBy(dx: -1, dy: -1); ring.zPosition = c.zPosition + 0.5; ringed = true }
        }
        ring.isHidden = !ringed
        CATransaction.commit()
    }

    /// How far the day reaches to the left of its own blocks.
    private var reach: CGFloat = 0
    /// Days fade as they go under the hour bubbles, and the next one takes their place there, so nothing marks that space off.
    func lean(_ x: CGFloat) {
        func shown(_ v: CGFloat) -> CGFloat { min(1, max(0, v / 40)) }
        let there = shown(x + bounds.width), new = GridMetrics.axis * (1 - shown(x))
        if alphaValue != there { alphaValue = there }
        if new != reach { reach = new; arrangeEdges(); for m in marks { m.reach = new } }
    }
    private func arrangeEdges() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let h = bounds.height
        base.frame = CGRect(x: -reach, y: 0, width: bounds.width + reach, height: h)
        edge.frame = CGRect(x: -reach, y: 0, width: 1, height: h); sides[0].frame = edge.frame
        CATransaction.commit()
    }

    /// Titles stay readable below the date pill while their block goes up behind it.
    private var ceiling: CGFloat = 0
    func keepTitles(below y: CGFloat) {
        guard y != ceiling else { return }
        ceiling = y
        for c in cards { c.keepTitle(below: y) }
    }

    // MARK: Words

    /// The width the words are painted for, or are about to be.
    private(set) var wantedWidth: CGFloat = 0
    private var asked = 0, epoch = 0, busy = false, holds = false
    /// Words for the end of a widening slide, kept back until there's room for them.
    private var held: (words: [String: BlockCard.Words], width: CGFloat)?

    private static let writers: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInteractive; return q
    }()

    func write(at width: CGFloat? = nil, hold: Bool = false) {
        let w = width ?? bounds.width
        guard w >= 1 else { return }
        wantedWidth = w; holds = hold; held = nil; asked += 1
        if !busy { start() }
    }
    private func jobs(_ w: CGFloat) -> [BlockCard.Job] {
        cards.compactMap { c in
            let j = BlockCard.Job(block: c.block, size: Self.rect(c.block, w).size, big: big, scale: scale, uses24: Clock.uses24, live: live.contains(c.block.id))
            return c.written == j ? nil : j
        }
    }
    private func start() {
        let order = asked, round = epoch, w = wantedWidth, hold = holds, list = jobs(w)
        guard !list.isEmpty else { return }
        busy = true
        Self.writers.addOperation { [weak self] in
            var done: [String: BlockCard.Words] = [:]
            for j in list { done[j.block.id] = j.paint() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if round == self.epoch {
                    if hold, order == self.asked, self.bounds.width < w - 0.5 { self.held = (done, w) } else { self.show(done) }
                }
                if order != self.asked { self.start() }
            }
        }
    }
    /// For when they have to be there in the very next frame.
    func writeNow() {
        guard bounds.width >= 1 else { return }
        wantedWidth = bounds.width; held = nil; epoch += 1
        show(Dictionary(jobs(wantedWidth).map { ($0.block.id, $0.paint()) }, uniquingKeysWith: { a, _ in a }))
    }
    private func show(_ words: [String: BlockCard.Words]) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for c in cards { if let w = words[c.block.id], w.job.block == c.block { c.show(w) ; c.keepTitle(below: ceiling) } }
        CATransaction.commit()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); if wantedWidth > 0 { refresh(at: wantedWidth) } }

    /// Where a block sits in a day this wide.
    static func rect(_ b: Block, _ w: CGFloat) -> NSRect {
        // Where the hours are low, the shortest blocks are one small line.
        let top = GridMetrics.y(b.start), h = max(GridMetrics.perMinute < 1.35 ? 12.5 : 19, GridMetrics.y(min(b.end, GridMetrics.end)) - top - 2)
        if b.isRoutine { return NSRect(x: 3, y: top, width: b.shared ? w * 0.5 - 5 : w - 7, height: h) }
        let left = b.shared ? w * 0.5 + 1 : 3, room = b.shared ? w * 0.5 - 5 : w - 7
        let each = room / CGFloat(b.columns)
        return NSRect(x: left + each * CGFloat(b.column), y: top, width: max(8, each - (b.columns > 1 ? 2 : 0)), height: h)
    }
    func rect(_ b: Block) -> NSRect { Self.rect(b, bounds.width) }
    func block(at p: NSPoint) -> Block? { blocks.last { rect($0).contains(p) } }
    func tick(at p: NSPoint, in b: Block) -> Bool {
        var r = rect(b)
        if let c = cards.first(where: { $0.block.id == b.id }) { r.origin.y += c.titleTop; r.size.height -= c.titleTop }
        return NSRect(x: r.minX, y: r.minY, width: big ? 34 : 22, height: min(r.height, big ? 34 : 24)).contains(p)
    }

    /// On the block's Join button, with a little room around it.
    func join(at p: NSPoint, in b: Block) -> Bool { live.contains(b.id) && BlockCard.joinRect(rect(b).size).offsetBy(dx: rect(b).minX, dy: rect(b).minY).insetBy(dx: -3, dy: -3).contains(p) }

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
        let ways = blocks.filter { live.contains($0.id) }
        if spoken.count != blocks.count + ways.count {
            // Join comes before its event, since it lies on top of it.
            spoken = (ways.map { "Join \($0.title)" } + blocks.map { "\($0.title), \(Clock.range($0.start, $0.end))" }).map { name in
                let e = NSAccessibilityElement()
                e.setAccessibilityRole(.button); e.setAccessibilityLabel(name); e.setAccessibilityParent(self)
                return e
            }
        }
        for (e, b) in zip(spoken.dropFirst(ways.count), blocks) { e.setAccessibilityFrame(window?.convertToScreen(convert(rect(b), to: nil)) ?? .zero) }
        for (e, b) in zip(spoken, ways) { let r = rect(b); e.setAccessibilityFrame(window?.convertToScreen(convert(BlockCard.joinRect(r.size).offsetBy(dx: r.minX, dy: r.minY), to: nil)) ?? .zero) }
        return spoken
    }

    // The rooster and owl live in small views of their own, over the drawing, so they can move.
    private var marks: [SleepMark] = []
    private func placeMarks() {
        marks.forEach { $0.removeFromSuperview() }
        marks = []
        guard let sleep else { return }
        for (minute, wake) in [(sleep.wake, true), (sleep.bed, false)] {
            let m = SleepMark(wake: wake, minute: minute)
            m.frame = NSRect(x: 0, y: GridMetrics.y(minute) - 44, width: bounds.width, height: 60)
            m.reach = reach
            addSubview(m); marks.append(m)
        }
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        for m in marks { m.frame = NSRect(x: 0, y: GridMetrics.y(m.minute) - 44, width: s.width, height: 60) }
        arrange()
        if let h = held, s.width >= h.width - 0.5 { held = nil; show(h.words) }
    }
    /// While the day changes width, the sleep lines are stretched too.
    var stretching = false { didSet { if stretching != oldValue { for m in marks { m.inLiveMotion = stretching } } } }
    /// Wakes the rooster or the owl if the mouse is on it or its line.
    func stir(_ p: NSPoint?) {
        for m in marks { m.awake = p.map { m.isUnder($0) } ?? false }
    }
}

/// One block: its colour is the layer's own, its words are a picture that's never stretched.
final class BlockCard: CALayer {
    private(set) var block: Block
    /// What the words on it were painted for.
    private(set) var written: Job?
    private let words = CALayer(), strip = CALayer(), dashes = CALayer(), way = CALayer()

    init(_ b: Block) {
        block = b
        super.init()
        cornerRadius = 6; masksToBounds = true
        for l in [strip, dashes, words, way] { addSublayer(l) }
        way.isHidden = true
    }
    override init(layer: Any) { block = (layer as! BlockCard).block; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// The Join button sits in the bottom right corner, or takes the end of a short block's line.
    static func joinRect(_ s: CGSize) -> CGRect {
        let h = min(20, s.height - (s.height < 20 ? 1 : 4)), w: CGFloat = min(42, s.width - 8)
        return CGRect(x: s.width - w - 4, y: s.height - h - (s.height < 34 ? (s.height - h) / 2 : 4), width: w, height: h)
    }
    private static var buttons: [CGFloat: CGImage] = [:]
    private static func button(_ scale: CGFloat) -> CGImage? {
        if let b = buttons[scale] { return b }
        let b = Painting.image(CGSize(width: 42, height: 20), scale) { s in
            Theme.window.setFill(); NSBezierPath(roundedRect: NSRect(origin: .zero, size: s), xRadius: 10, yRadius: 10).fill()
            let t = NSAttributedString(string: "Join", attributes: [.font: Theme.font(11.5, .bold), .foregroundColor: NSColor.white]), z = t.size()
            t.draw(at: NSPoint(x: (s.width - z.width) / 2, y: (s.height - z.height) / 2))
        }
        buttons[scale] = b
        return b
    }
    func dress(_ b: Block, live: Bool, scale: CGFloat) {
        block = b
        way.isHidden = !live
        if live { way.contents = Self.button(scale); way.contentsGravity = .resizeAspect; way.contentsScale = scale }
        let color = NSColor(hex: b.color)
        strip.isHidden = true; dashes.isHidden = !b.isRoutine
        switch b.kind {
        case .routine: backgroundColor = color.mixed(0.22, over: Theme.window).cgColor
        case .event(let e):
            let a = e.cancelled ? 0.55 : 1
            backgroundColor = NSColor(hex: e.repeats ? "#c8d4e2" : "#f4f8fc").withAlphaComponent(a).cgColor
            strip.isHidden = false; strip.backgroundColor = color.withAlphaComponent(a).cgColor
        case .draft: backgroundColor = color.cgColor
        case .task(let t): backgroundColor = color.mixed(0.82, over: Theme.window).withAlphaComponent(t.isDone ? 0.55 : 1).cgColor
        }
    }
    func place(_ r: CGRect, under y: CGFloat) {
        if frame != r {
            frame = r
            strip.frame = CGRect(x: 0, y: 0, width: 4, height: r.height)
            dashes.frame = bounds
            way.frame = Self.joinRect(r.size)
        }
        keepTitle(below: y)
    }
    private(set) var titleTop: CGFloat = 0
    func keepTitle(below y: CGFloat) {
        let r = frame, behind = r.minY < y && r.maxY > y, lines = words.bounds.height
        let top = behind ? max(0, min(y - r.minY, r.height - lines)) : 0
        // With no room for it below the pill the title goes, so no half of one is left sticking out.
        let first = r.height < 34 ? max(0, (r.height - 15) / 2) : 3
        let hide = behind && r.minY + top + first < y - 4
        if words.frame.minY != top || words.isHidden != hide { CATransaction.begin(); CATransaction.setDisableActions(true); words.frame.origin.y = top; words.isHidden = hide; CATransaction.commit() }
        titleTop = top
    }
    func show(_ w: Words) {
        written = w.job
        words.contents = w.image
        words.frame = CGRect(origin: CGPoint(x: 0, y: words.frame.minY), size: w.size)
        if let d = w.dashes, w.job.size.width > 20 {
            dashes.contents = d
            // Only a sliver in the middle stretches, so the corners keep their shape.
            dashes.contentsCenter = CGRect(x: 0.5, y: 0, width: 1 / w.job.size.width, height: 1)
        }
    }

    struct Words { let job: Job, image: IOSurface?, size: CGSize, dashes: IOSurface? }

    /// Everything the words need, taken on the main thread and painted on another.
    struct Job: Equatable {
        let block: Block, size: CGSize, big: Bool, scale: CGFloat, uses24: Bool, live: Bool

        func paint() -> Words {
            let b = block, color = NSColor(hex: b.color)
            var ink = Theme.darkInk, inset: CGFloat = big ? 10 : 6, alpha: CGFloat = 1, edge: IOSurface?
            switch b.kind {
            case .routine:
                ink = NSColor(hex: "#d7e6f3")
                edge = Painting.surface(size, scale) { s in
                    let p = NSBezierPath(roundedRect: NSRect(origin: .zero, size: s).insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5)
                    p.setLineDash([3, 3], count: 2, phase: 0)
                    color.withAlphaComponent(0.85).setStroke(); p.stroke()
                }
            case .event(let e): alpha = e.cancelled ? 0.55 : 1; ink = Theme.window; inset += 4
            case .draft: break
            case .task(let t): alpha = t.isDone ? 0.55 : 1; ink = NSColor(hex: "#06182b"); inset = big ? 34 : 22
            }

            let font: CGFloat = min(big ? 14 : 12, max(9.5, size.height * 0.72)), short = size.height < 34, line = font * 1.25, pad: CGFloat = big ? 6 : 3
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = short ? .byTruncatingTail : .byWordWrapping
            style.maximumLineHeight = line; style.minimumLineHeight = line
            var text: [NSAttributedString.Key: Any] = [.font: Theme.font(font, b.isRoutine || b.task != nil ? .semibold : .medium), .foregroundColor: ink.withAlphaComponent(alpha), .paragraphStyle: style]
            if b.task?.isDone == true || b.event?.cancelled == true { text[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }

            // A small camera at the end of the first line says there's a call; when it's time, Join is there instead.
            let camera = b.event?.call != nil && !live && size.width > 64 && size.height > 16
            let room = size.width - inset - 4 - (camera ? 17 : 0) - (live && short ? 46 : 0), title = b.title as NSString
            guard room > 6 else { return Words(job: self, image: nil, size: .zero, dashes: edge) }
            let hasTime = !short && (!b.isRoutine || big)
            let most = max(line, floor((size.height - pad * 2 - (hasTime ? line : 0)) / line) * line)
            let need = short ? line : title.boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: text).height
            let h = min(most, ceil(need)), timed = hasTime && pad + h + line <= size.height
            let tall = short ? size.height : min(size.height, max(pad + h + (timed ? line : 0) + 2, b.task == nil ? 0 : big ? 28 : 20))
            let whole = CGSize(width: size.width, height: ceil(tall))
            let image = Painting.surface(whole, scale) { _ in
                if let t = b.task { tick(done: t.isDone, ink: ink) }
                if camera { film(at: NSPoint(x: size.width - 19, y: short ? size.height / 2 : pad + line / 2), ink.withAlphaComponent(0.6 * alpha)) }
                if short {
                    title.draw(with: NSRect(x: inset, y: (size.height - line) / 2, width: room, height: line), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: text)
                    return
                }
                title.draw(with: NSRect(x: inset, y: pad, width: room, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: text)
                guard timed else { return }
                var small = text
                small[.font] = Theme.font(big ? 13 : 11); small[.foregroundColor] = ink.withAlphaComponent(0.78 * alpha); small[.strikethroughStyle] = nil
                let one = style.mutableCopy() as! NSMutableParagraphStyle
                one.lineBreakMode = .byTruncatingTail; small[.paragraphStyle] = one
                (Clock.range(b.start, b.end) as NSString).draw(with: NSRect(x: inset, y: pad + h, width: live && pad + h + line > size.height - 26 ? room - 44 : room, height: line), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: small)
            }
            return Words(job: self, image: image, size: whole, dashes: edge)
        }

        private func film(at p: NSPoint, _ ink: NSColor) {
            ink.setFill()
            NSBezierPath(roundedRect: NSRect(x: p.x, y: p.y - 4, width: 9, height: 8), xRadius: 2, yRadius: 2).fill()
            let lens = NSBezierPath()
            lens.move(to: NSPoint(x: p.x + 10, y: p.y)); lens.line(to: NSPoint(x: p.x + 14, y: p.y - 3.5)); lens.line(to: NSPoint(x: p.x + 14, y: p.y + 3.5)); lens.close(); lens.fill()
        }

        private func tick(done: Bool, ink: NSColor) {
            let d: CGFloat = min(big ? 17 : 13, size.height - 3), side: CGFloat = big ? 34 : 22
            let cy = size.height < 34 ? size.height / 2 : big ? 16 : 11
            let c = NSRect(x: (side - d) / 2, y: cy - d / 2, width: d, height: d)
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
            b.layer.opacity = b.opacity(near, mini)
            layer.addSublayer(b.layer)
            return b
        }
        CATransaction.commit()
        place()
    }
    func place() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for b in bubbles { b.layer.position = CGPoint(x: 5, y: GridMetrics.height - GridMetrics.y(b.minute)); let o = b.opacity(near, mini); if b.layer.opacity != o { b.layer.opacity = o } }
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
        func opacity(_ near: Int, _ mini: Bool) -> Float { CGFloat(abs(minute - near)) < max(22, 20 / GridMetrics.perMinute) ? 0 : mini ? 0.85 : 1 }

        func shrink(_ mini: Bool, _ near: Int) {
            let still = Still.on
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
    func set(_ s: String, join: Bool = false) {
        guard s != text.string else { return }
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(join ? "Join the call" : "Now, " + s)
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
    private(set) var day: Int
    private let glass = NSGlassEffectView()
    private let content: DayHeaderText
    private let rim = CALayer()
    private var target = NSRect.zero
    private(set) var allDay: [CalendarEvent]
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

    /// The same pill for another day, because new glass is slow to make.
    func become(_ day: Int, allDay: [CalendarEvent]) {
        self.day = day; self.allDay = allDay; goal = nil; lift = 0; speed = 0
        content.become(day, allDay: allDay)
        toolTip = allDay.map(\.title).joined(separator: "\n")
    }
    func set(today: Bool, picked: Bool, big: Bool, planHidden: Bool) {
        content.set(today: today, picked: picked, big: big, planHidden: planHidden)
        rim.borderColor = Theme.sky.withAlphaComponent(picked ? 0.6 : 0.22).cgColor
    }
    func fit(maxWidth: CGFloat) -> NSSize { content.fit(maxWidth: maxWidth) }
    /// Says where to go. True while it isn't there yet.
    func fall(to y: CGFloat) -> Bool {
        if goal == nil || Still.on { lift = y; speed = 0 }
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
    private var day: Int
    private var allDay: [CalendarEvent]
    private var today = false, picked = false, big = false, planHidden = false
    init(day: Int, allDay: [CalendarEvent]) { self.day = day; self.allDay = allDay; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    func become(_ day: Int, allDay: [CalendarEvent]) { self.day = day; self.allDay = allDay; measured = nil; needsDisplay = true }
    func set(today: Bool, picked: Bool, big: Bool, planHidden: Bool) {
        guard today != self.today || picked != self.picked || big != self.big || planHidden != self.planHidden else { return }
        self.today = today; self.picked = picked; self.big = big; self.planHidden = planHidden; measured = nil; needsDisplay = true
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
        if planHidden { lines.insert("plan hidden", at: 0) }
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
