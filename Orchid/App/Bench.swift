import AppKit

/// Measures the app's own motion: `-demo YES -bench YES` plays each one a few times, prints how evenly the frames came, and quits.
@MainActor
final class Bench: NSObject {
    static var isOn: Bool { DemoCalendarSource.isOn && ProcessInfo.processInfo.arguments.contains("-bench") }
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
            let s = all.sorted(), usual = s[s.count / 2]
            print(String(format: "BENCH %@: usual %.1f ms, 95%% %.1f ms, worst %.1f ms, late frames %d of %d", name, usual, s[Int(Double(s.count) * 0.95)], s.last!, s.filter { $0 > usual * 1.6 }.count, s.count))
        }
        await measure("tasks panel", 0.32) { _ in model.toggleTasks() }
        await measure("sidebar", 0.32) { _ in model.toggleSidebar() }
        await measure("open and close a day", 0.34) { i in if i % 2 == 0 { model.openDay(model.today) } else { model.closeDay() } }
        await measure("next and last week", 0.32) { i in model.page(i % 2 == 0 ? 1 : -1) }
        model.grid?.willResize()
        await measure("resize", 0.4) { i in
            Task { for n in 0..<24 { model.resizePanel(i % 2 == 0 ? 300 + CGFloat(n) * 6 : 438 - CGFloat(n) * 6); try? await Task.sleep(for: .milliseconds(8)) } }
        }
        model.grid?.didResize()
        fflush(stdout)
        exit(0)
    }
}
