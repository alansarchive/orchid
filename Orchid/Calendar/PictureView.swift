import AppKit
import IOSurface

/// Small pictures, painted on whichever thread asks.
enum Painting {
    static func image(_ size: CGSize, _ scale: CGFloat, _ paint: (CGSize) -> Void) -> CGImage? {
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        run(cg, w, h, size, paint)
        return cg.makeImage()
    }
    /// The same, in memory the screen reads as it is. An ordinary picture is copied and has its colours converted on the main thread when it's shown.
    static func surface(_ size: CGSize, _ scale: CGFloat, _ paint: (CGSize) -> Void) -> IOSurface? {
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let s = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .pixelFormat: 0x42475241 as UInt32]) else { return nil }
        IOSurfaceSetValue(s, kIOSurfaceColorSpace, space.name ?? CGColorSpace.sRGB)
        s.lock(options: [], seed: nil)
        defer { s.unlock(options: [], seed: nil) }
        guard let cg = CGContext(data: s.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow, space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        cg.clear(CGRect(x: 0, y: 0, width: w, height: h))
        run(cg, w, h, size, paint)
        cg.flush()
        return s
    }
    /// Top-left is the origin, as in the app's flipped views.
    static func run(_ cg: CGContext, _ w: Int, _ h: Int, _ size: CGSize, _ paint: (CGSize) -> Void) {
        cg.translateBy(x: 0, y: CGFloat(h)); cg.scaleBy(x: CGFloat(w) / size.width, y: -CGFloat(h) / size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        autoreleasepool { paint(size) }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// A view whose picture is painted away from the main thread, so painting never holds up a motion.
/// Until a new picture is ready the last one stays, stretched to fit.
class PictureView: FlippedView {
    /// The width of the picture that's showing, and of the last one asked for.
    private(set) var drawnWidth: CGFloat = 0, wantedWidth: CGFloat = 0
    private var asked = 0, epoch = 0, busy = false
    /// A picture for the end of a widening slide, kept back until there's room for it.
    private var held: (surface: IOSurface, width: CGFloat)?
    private var holds = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Everything the picture needs, taken now and painted later, on another thread.
    func painter() -> (CGSize) -> Void { fatalError() }
    /// How far from the right edge the sliver is that stretches, so words and corners keep their shape.
    var sliver: CGFloat { 41 }

    private static let painters: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInteractive; return q
    }()

    /// Paints again, at the width it has or the one it's heading for.
    func repaint(at width: CGFloat? = nil, hold: Bool = false) {
        let w = width ?? bounds.width
        guard w >= 1, bounds.height >= 1 else { return }
        wantedWidth = w; holds = hold; asked += 1; held = nil
        if !busy { start() }
    }
    private func start() {
        busy = true
        let order = asked, round = epoch, size = CGSize(width: wantedWidth, height: bounds.height), hold = holds
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2, paint = painter()
        Self.painters.addOperation { [weak self] in
            let s = Painting.surface(size, scale, paint)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if let s, round == self.epoch {
                    if hold, order == self.asked, self.bounds.width < size.width - 0.5 { self.held = (s, size.width) } else { self.show(s, size.width) }
                }
                if order != self.asked { self.start() }
            }
        }
    }
    /// For when it has to be there in the very next frame.
    func paintNow() {
        guard bounds.width >= 1, bounds.height >= 1 else { return }
        wantedWidth = bounds.width; held = nil
        let scale = window?.backingScaleFactor ?? 2
        // Anything still being painted is older than this.
        epoch += 1
        if let s = Painting.surface(bounds.size, scale, painter()) { show(s, bounds.width) }
    }
    /// Empty again, to be used for something else.
    func wipe() {
        epoch += 1; asked += busy ? 1 : 0; held = nil; drawnWidth = 0; wantedWidth = 0
        layer?.contents = nil
    }

    private func show(_ s: IOSurface, _ w: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.contents = s
        layer?.contentsCenter = w > sliver + 19 ? CGRect(x: (w - sliver) / w, y: 0, width: 2 / w, height: 1) : CGRect(x: 0, y: 0, width: 1, height: 1)
        CATransaction.commit()
        drawnWidth = w
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        if let h = held, s.width >= h.width - 0.5 { held = nil; show(h.surface, h.width) }
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); if wantedWidth > 0 { repaint(at: wantedWidth) } }
}
