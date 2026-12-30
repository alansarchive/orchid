import AppKit

/// The rooster at wake-up and the owl at lights-out. The owl breathes in its sleep; the mouse wakes the rooster, and makes the owl yawn.
final class SleepMark: NSView {
    let wake: Bool
    private let bird = CALayer(), zz = CATextLayer(), yawn = CAShapeLayer(), glow = CAShapeLayer()
    var awake = false { didSet { if awake != oldValue { act() } } }

    nonisolated static func color(_ wake: Bool) -> NSColor { NSColor(hex: wake ? "#ff5a36" : "#5ef2a6") }
    /// Six soft waves across the day.
    nonisolated static func wave(width w: CGFloat, y: CGFloat, up: CGFloat) -> CGPath {
        let p = CGMutablePath(), step = w / 12
        p.move(to: CGPoint(x: 0, y: y))
        for i in 0..<12 { p.addQuadCurve(to: CGPoint(x: step * CGFloat(i + 1), y: y), control: CGPoint(x: step * (CGFloat(i) + 0.5), y: y + (i % 2 == 0 ? 6 : -6) * up)) }
        return p
    }
    private static func picture(_ name: String) -> Any? {
        guard let i = Bundle.main.url(forResource: name, withExtension: "svg").flatMap(NSImage.init(contentsOf:)) else { return nil }
        i.size = NSSize(width: 68, height: 68)
        return i.layerContents(forContentsScale: 2)
    }
    private static let rooster = picture("rooster"), roosterAwake = picture("rooster-awake"), owl = picture("owl")
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(wake: Bool) {
        self.wake = wake
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = false
        let color = Self.color(wake)
        glow.fillColor = nil; glow.strokeColor = color.cgColor; glow.lineWidth = 3; glow.lineCap = .round; glow.opacity = 0
        glow.shadowColor = color.cgColor; glow.shadowOpacity = 0.7; glow.shadowRadius = 4; glow.shadowOffset = .zero
        bird.contents = wake ? Self.rooster : Self.owl
        bird.bounds = CGRect(x: 0, y: 0, width: 34, height: 34)
        bird.anchorPoint = CGPoint(x: 0.5, y: wake ? 0 : 0.1)
        zz.string = zs(11); zz.contentsScale = 2; zz.bounds = CGRect(x: 0, y: 0, width: 24, height: 22); zz.opacity = 0.7
        yawn.path = CGPath(ellipseIn: CGRect(x: -1.4, y: -1.6, width: 2.8, height: 3.2), transform: nil)
        yawn.fillColor = NSColor(hex: "#3a1a1a").cgColor
        yawn.position = CGPoint(x: 17, y: 34 - 24.6 * 0.85); yawn.opacity = 0
        bird.addSublayer(yawn)
        for l in [glow, bird, zz] { layer?.addSublayer(l) }
        act()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bird.position = CGPoint(x: s.width - 21, y: 16 + 34 * bird.anchorPoint.y)
        zz.position = CGPoint(x: s.width - 36, y: 46)
        if glow.opacity > 0 { glow.path = Self.wave(width: s.width, y: 16, up: 1) }
        CATransaction.commit()
    }
    /// In the day's own coordinates: on the bird, or close to its line.
    func isUnder(_ p: NSPoint) -> Bool {
        let line = frame.minY + 44
        return abs(p.y - line) < 7 || NSRect(x: frame.width - 40, y: line - 36, width: 40, height: 38).contains(p)
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { act() } }

    private func zs(_ size: CGFloat) -> NSAttributedString {
        let c = Self.color(wake), s = NSMutableAttributedString(string: "z", attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: c])
        s.append(NSAttributedString(string: "z", attributes: [.font: NSFont.systemFont(ofSize: size * 0.73, weight: .bold), .foregroundColor: c, .baselineOffset: 5]))
        return s
    }
    private func pose(turn: CGFloat = 0, up: CGFloat = 0, _ sx: CGFloat = 1, _ sy: CGFloat = 1) -> NSValue {
        // Like CSS: a positive turn is clockwise.
        NSValue(caTransform3D: CATransform3DScale(CATransform3DTranslate(CATransform3DMakeRotation(-turn * .pi / 180, 0, 0, 1), 0, up, 0), sx, sy, 1))
    }
    private func loop(_ l: CALayer, _ key: String, _ values: [Any], times: [NSNumber]? = nil, every length: CFTimeInterval, back: Bool = false, _ curve: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)) {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values; a.keyTimes = times; a.duration = length; a.autoreverses = back; a.repeatCount = .infinity
        a.timingFunctions = Array(repeating: curve, count: values.count - 1)
        // Small and slow, so it doesn't need every frame the screen has.
        a.preferredFrameRateRange = awake ? CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60) : CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
        l.add(a, forKey: key)
    }

    private func act() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for l in [bird, zz, glow, yawn] { l.removeAllAnimations() }
        glow.opacity = awake ? 1 : 0
        if awake { glow.path = Self.wave(width: bounds.width, y: 16, up: 1) }
        if wake { bird.contents = awake ? Self.roosterAwake : Self.rooster; zz.isHidden = awake }
        yawn.opacity = awake && !wake ? 1 : 0
        zz.string = zs(awake ? 14 : 11)
        guard !still else { return }
        if awake {
            loop(glow, "lineWidth", [3, 5], every: 0.6, back: true)
            if wake {
                loop(bird, "transform", [pose(), pose(1.12, 0.88), pose(up: 14, 0.95, 1.06)], times: [0, 0.2, 1], every: 0.55, back: true, CAMediaTimingFunction(controlPoints: 0.3, 1.6, 0.5, 1))
            } else {
                loop(bird, "transform", [pose(turn: -6), pose(turn: 14, up: -4, 1.05, 0.9)], every: 1.6, back: true)
                loop(yawn, "transform.scale", [0.4, 1.4], every: 1.6, back: true)
                loop(zz, "opacity", [0.2, 1], every: 1.1)
                loop(zz, "transform", [pose(), NSValue(caTransform3D: CATransform3DMakeTranslation(-4, 10, 0))], every: 1.1)
            }
        } else {
            loop(zz, "opacity", [0.35, 1, 0.35], every: 2.4)
            loop(zz, "transform", [pose(), pose(up: 4), pose()], every: 2.4)
            if !wake { loop(bird, "transform", [pose(), pose(turn: -4, 1.03, 0.96), pose()], every: 3.2) }
        }
    }
}
