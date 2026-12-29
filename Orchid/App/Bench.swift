import AppKit

/// Measures the app's own motion: `-demo YES -bench YES` plays each one a few times, prints how evenly the frames came, and quits.
@MainActor
final class Bench: NSObject {
    nonisolated static var isOn: Bool { DemoCalendarSource.isOn && ProcessInfo.processInfo.arguments.contains("-bench") }
    private var gaps: [Double] = [], last: CFTimeInterval = 0

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append((now - last) * 1000) }
        last = now
    }

    func run(_ model: AppModel) async {
        guard let view = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })?.contentView else { return }
        try? await Task.sleep(for: .seconds(3))
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        func measure(_ name: String, _ seconds: Double, _ act: (Int) -> Void) async {
            var all: [Double] = []
            for i in 0..<6 {
                gaps = []; last = 0
                act(i)
                try? await Task.sleep(for: .seconds(seconds))
                all += gaps
                try? await Task.sleep(for: .milliseconds(250))
            }
            // Counted against the screen's own pace, so a motion that's slow all the way through shows up.
            let s = all.sorted(), pace = 1000 / Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
            print(String(format: "BENCH %@: usual %.1f ms, 95%% %.1f ms, worst %.1f ms, missed %d of %d", name, s[s.count / 2], s[Int(Double(s.count) * 0.95)], s.last!, s.reduce(0) { $0 + max(0, Int(($1 / pace).rounded()) - 1) }, Int(all.reduce(0, +) / pace)))
        }
        if ProcessInfo.processInfo.arguments.contains("-panels") {
            for _ in 0..<5 { await measure("tasks panel", 0.32) { _ in model.toggleTasks() } }
            fflush(stdout); exit(0)
        }
        if ProcessInfo.processInfo.arguments.contains("-views") {
            for place in ["week", "open day", "month"] {
                if place == "open day" { model.openDay(model.today) }
                if place == "month" { model.closeDay(); try? await Task.sleep(for: .seconds(1)); model.show(.month) }
                try? await Task.sleep(for: .seconds(1))
                await measure("\(place): tasks panel", 0.32) { _ in model.toggleTasks() }
                await measure("\(place): sidebar", 0.32) { _ in model.toggleSidebar() }
                model.grid?.willResize()
                await measure("\(place): dragging the edge", 0.4) { i in
                    Task { for n in 0..<24 { model.resizePanel(i % 2 == 0 ? 300 + CGFloat(n) * 6 : 438 - CGFloat(n) * 6); try? await Task.sleep(for: .milliseconds(8)) } }
                }
                model.grid?.didResize()
            }
            fflush(stdout); exit(0)
        }
        await measure("tasks panel", 0.32) { _ in model.toggleTasks() }
        await measure("sidebar", 0.32) { _ in model.toggleSidebar() }
        model.show(.month)
        try? await Task.sleep(for: .milliseconds(500))
        await measure("tasks panel in the month", 0.32) { _ in model.toggleTasks() }
        await measure("sidebar in the month", 0.32) { _ in model.toggleSidebar() }
        await measure("next and last month", 0.32) { i in model.page(i % 2 == 0 ? 1 : -1) }
        model.show(.week)
        try? await Task.sleep(for: .milliseconds(300))
        await measure("open and close a day", 0.34) { i in if i % 2 == 0 { model.openDay(model.today) } else { model.closeDay() } }
        model.openDay(model.today)
        try? await Task.sleep(for: .milliseconds(500))
        await measure("tasks panel in an open day", 0.32) { _ in model.toggleTasks() }
        model.closeDay()
        try? await Task.sleep(for: .milliseconds(400))
        await measure("next and last week", 0.32) { i in model.page(i % 2 == 0 ? 1 : -1) }
        model.weekGrid?.willResize(); model.dayGrid?.willResize()
        await measure("resize", 0.4) { i in
            Task { for n in 0..<24 { model.resizePanel(i % 2 == 0 ? 300 + CGFloat(n) * 6 : 438 - CGFloat(n) * 6); try? await Task.sleep(for: .milliseconds(8)) } }
        }
        model.weekGrid?.didResize(); model.dayGrid?.didResize()
        fflush(stdout)
        exit(0)
    }
}
