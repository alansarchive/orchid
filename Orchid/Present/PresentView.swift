import SwiftUI
import AVFoundation
import CoreText

/// Lets the keyboard reach Present while it's open.
@MainActor enum PresentKeys { static var handle: ((NSEvent) -> Bool)? }

/// Only what's on now, over a slowly moving forest.
struct PresentView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var still: Bool { reduced && !DemoCalendarSource.isOn }
    @State private var shown = false
    @State private var light: CGFloat = 0.02
    @State private var glow = 0.0
    @State private var fill = 0.0
    @State private var resting = false
    @State private var tasksOpen = false
    @State private var rest: Task<Void, Never>?
    @State private var closing = false

    var body: some View {
        let _ = model.minute
        let night = Self.isNight(model.minute), pair = model.nowAndNext()
        GeometryReader { geo in
            ZStack {
                ZStack {
                    Color(hex: "#0b1710")
                    Forest(name: night ? "night" : "day", playing: !resting && !still).id(night)
                    RadialGradient(colors: [Color(hex: "#030c08").opacity(0.5), .clear], center: UnitPoint(x: 0.5, y: 0.47), startRadius: 0, endRadius: geo.size.width * 0.45)
                    LinearGradient(colors: [Color(hex: "#030c08").opacity(0.6), .clear], startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.68))
                    words(pair.now, size: geo.size).offset(y: tasksOpen ? -geo.size.height * 0.15 : -geo.size.height * 0.03)
                    lower(pair).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 26)
                    Button("Leave") { close() }.buttonStyle(.glass).tint(.white).controlSize(.large).focusable(false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(16).opacity(resting ? 0 : 1)
                }
                .opacity(shown ? 1 : 0)
                Color.white.opacity(fill)
                Circle().fill(RadialGradient(colors: [.white, Color(hex: "#fff3d6").opacity(0.9), .clear], center: .center, startRadius: 0, endRadius: 200))
                    .frame(width: 400, height: 400).scaleEffect(light).opacity(glow)
                    .position(x: geo.size.width * model.presentFrom.x, y: geo.size.height * model.presentFrom.y)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .contentShape(.rect)
        .onContinuousHover { _ in wake() }
        .onAppear(perform: open)
        .onDisappear { PresentKeys.handle = nil; rest?.cancel() }
        .onChange(of: resting) { NSCursor.setHiddenUntilMouseMoves(resting) }
    }

    // MARK: Words

    @ViewBuilder private func words(_ now: Block?, size: CGSize) -> some View {
        let title = now?.title ?? "Nothing planned"
        VStack(spacing: 0) {
            if let t = now?.task {
                Button { model.toggle(t.id) } label: { Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1.5).frame(width: 48, height: 48).contentShape(.circle) }
                    .buttonStyle(.plain).focusable(false).padding(.bottom, 18).opacity(resting ? 0 : 1).help("Done")
            }
            GlassTitle(text: title, size: min(102, max(38, size.width * (title.count > 30 ? 0.049 : 0.07))), width: min(1000, size.width - 48))
            if let now {
                let left = CGFloat(now.end - model.minute) / CGFloat(max(1, now.end - now.start))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: 340 * min(1, max(0, left))).shadow(color: Color(hex: "#fff8dc").opacity(0.8), radius: 6)
                }
                .frame(width: 340, height: 2).padding(.top, 22).opacity(resting ? 0 : 1)
                Text("until " + Clock.short(now.end)).font(Theme.text(17)).monospacedDigit().padding(.top, 16).shadow(radius: 8).opacity(resting ? 0 : 0.92)
                if let c = now.event?.call, model.openCall == nil || model.openCall?.id == now.id { joinButton("Join " + c.kind.rawValue, now) }
            }
        }
        .animation(.easeInOut(duration: resting ? 2.2 : 0.35), value: resting)
        .animation(.snappy(duration: 0.4), value: tasksOpen)
    }

    private func joinButton(_ name: String, _ b: Block) -> some View {
        Button { model.join(b) } label: { Label(name, systemImage: "video.fill").font(Theme.text(16, .semibold)).padding(.horizontal, 8).padding(.vertical, 3) }
            .buttonStyle(.glass).tint(.white).controlSize(.large).focusable(false).padding(.top, 20).opacity(resting ? 0 : 1).help("Join (\u{2318}J)")
    }

    @ViewBuilder private func lower(_ pair: (now: Block?, next: Block?)) -> some View {
        VStack(spacing: 14) {
            if tasksOpen {
                let list = model.data.tasks.filter { $0.day == model.today }
                VStack(spacing: 0) {
                    if list.isEmpty { Text("No tasks for today").padding(12) }
                    ForEach(list) { t in
                        Button { model.toggle(t.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: t.isDone ? "checkmark.circle.fill" : "circle").font(.system(size: 18))
                                Text(t.title).strikethrough(t.isDone).frame(maxWidth: .infinity, alignment: .leading)
                                Text(t.start.map(Clock.short) ?? "").foregroundStyle(.white.opacity(0.7)).monospacedDigit()
                            }
                            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain).focusable(false).opacity(t.isDone ? 0.62 : 1)
                    }
                }
                .font(Theme.text(15.5)).padding(6).frame(width: 440)
                .glassEffect(.clear.tint(Color(hex: "#0c1a13").opacity(0.4)), in: .rect(cornerRadius: 20))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            // Also when it starts in the middle of something else.
            if let b = model.openCall, b.id != pair.now?.id, let c = b.event?.call {
                joinButton("Join " + c.kind.rawValue, b)
                if b.id != pair.next?.id { Text("\(b.title) at \(Clock.short(b.start))").font(Theme.text(15)).opacity(0.85).shadow(radius: 8) }
            }
            if let next = pair.next { Text(pair.now == nil ? "\(next.title) at \(Clock.short(next.start))" : "Up next: \(next.title) at \(Clock.short(next.start))").font(Theme.text(15)).opacity(0.85).shadow(radius: 8) }
            Button(tasksOpen ? "Hide tasks" : "Tasks") { toggleTasks() }.buttonStyle(.glass).tint(.white).controlSize(.large).focusable(false)
        }
        .opacity(resting ? 0 : 1)
        .animation(.easeInOut(duration: resting ? 2.2 : 0.35), value: resting)
    }

    // MARK: Opening and closing

    private func open() {
        PresentKeys.handle = { event in
            if event.isARepeat { return true }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case " ", "\u{1b}": close()
            case "t": toggleTasks()
            default: break
            }
            wake()
            return true
        }
        if still { withAnimation(.easeOut(duration: 0.28)) { shown = true }; wake(); return }
        // Light grows from the spot that was clicked, fills the window, then clears into the forest.
        glow = 1
        withAnimation(.easeIn(duration: 0.46)) { light = 14 }
        withAnimation(.easeIn(duration: 0.24).delay(0.24)) { fill = 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !closing else { return }
            shown = true; glow = 0
            withAnimation(.easeOut(duration: 0.75)) { fill = 0 }
            wake()
        }
    }

    private func close() {
        guard !closing else { return }
        closing = true; rest?.cancel(); PresentKeys.handle = { _ in true }
        if still { withAnimation(.easeOut(duration: 0.28)) { shown = false }; finish(after: 300); return }
        light = 9; glow = 0.85
        withAnimation(.easeOut(duration: 0.2)) { shown = false; fill = 0 }
        withAnimation(.easeOut(duration: 0.5)) { light = 0.05 }
        withAnimation(.easeIn(duration: 0.2).delay(0.32)) { glow = 0 }
        finish(after: 520)
    }
    private func finish(after ms: Int) {
        Task { try? await Task.sleep(for: .milliseconds(ms)); model.presenting = false }
    }

    private func toggleTasks() { withAnimation(.snappy(duration: 0.3)) { tasksOpen.toggle() }; wake() }

    /// After a few quiet seconds everything but the name fades and the forest settles.
    private func wake() {
        guard !closing else { return }
        if resting { resting = false }
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .milliseconds(5500))
            if !Task.isCancelled, !tasksOpen { resting = true }
        }
    }

    /// Rough sunrise and sunset by month.
    static func isNight(_ minute: Int) -> Bool {
        let up = [7, 6.6, 7, 6.4, 5.9, 5.7, 5.8, 6.2, 6.6, 7, 6.3, 6.8], down = [17.1, 17.6, 19, 19.4, 19.8, 20.1, 20.1, 19.7, 19, 18.3, 16.8, 16.8]
        let m = Calendar.current.component(.month, from: Date()) - 1, now = Double(minute % 1440)
        return now >= down[m] * 60 + 20 || now < up[m] * 60 - 15
    }
}

// MARK: Glass letters

/// The name, cut out of Liquid Glass in Apple's New York.
struct GlassTitle: View {
    let text: String, size: CGFloat, width: CGFloat
    var body: some View {
        let shape = LetterShape(text: text, size: size, width: width), box = shape.measured
        ZStack {
            shape.fill(.white.opacity(0.22))
            Color.clear.glassEffect(.clear, in: shape)
            shape.stroke(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.25), .white.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .frame(width: box.width, height: box.height)
        .shadow(color: .black.opacity(0.35), radius: 16, y: 2)
        .accessibilityElement().accessibilityLabel(text)
    }
}

struct LetterShape: Shape {
    let text: String, size: CGFloat, width: CGFloat

    private var line: CTFrame {
        let base = NSFont.systemFont(ofSize: size, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let string = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: style])
        let setter = CTFramesetterCreateWithAttributedString(string)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: width, height: size * 4), nil)
        return CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: ceil(fit.width) + 4, height: ceil(fit.height) + 4), transform: nil), nil)
    }
    var measured: CGSize { CTFrameGetPath(line).boundingBox.size }

    func path(in rect: CGRect) -> Path {
        let frame = line, box = CTFrameGetPath(frame).boundingBox, lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        let out = CGMutablePath()
        for (l, o) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(l) as! [CTRun] {
                let n = CTRunGetGlyphCount(run)
                let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                var glyphs = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &at)
                for i in 0..<n {
                    if let g = CTFontCreatePathForGlyph(font, glyphs[i], nil) { out.addPath(g, transform: CGAffineTransform(translationX: o.x + at[i].x, y: o.y + at[i].y)) }
                }
            }
        }
        return Path(out).applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: rect.minX, ty: rect.minY + box.height))
    }
}

// MARK: Forest

struct Forest: NSViewRepresentable {
    let name: String
    let playing: Bool
    func makeNSView(context: Context) -> ForestView { ForestView(name: name) }
    func updateNSView(_ v: ForestView, context: Context) { v.set(playing: playing) }
    static func dismantleNSView(_ v: ForestView, coordinator: ()) { v.stop() }
}

final class ForestView: NSView {
    private let player = AVQueuePlayer()
    private var loop: AVPlayerLooper?
    private var ramp: Timer?
    private var playing: Bool?

    init(name: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.contentsGravity = .resizeAspectFill
        if let still = Bundle.main.url(forResource: name, withExtension: "jpg") { layer?.contents = NSImage(contentsOf: still) }
        let film = AVPlayerLayer(player: player)
        film.videoGravity = .resizeAspectFill
        film.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(film)
        layer?.masksToBounds = true
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        if let url = Bundle.main.url(forResource: name, withExtension: "mp4") { loop = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url)) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Glides to a stop rather than freezing.
    func set(playing on: Bool) {
        guard on != playing else { return }
        playing = on
        ramp?.invalidate()
        if on { player.rate = max(player.rate, 0.2) }
        ramp = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let r = player.rate + (on ? 0.05 : -0.03)
            if on, r >= 1 { player.rate = 1; t.invalidate() } else if !on, r <= 0.08 { player.pause(); t.invalidate() } else { player.rate = r }
        }
    }
    func stop() { ramp?.invalidate(); player.pause(); loop?.disableLooping() }
}
