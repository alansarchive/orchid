import AppKit
import SwiftUI

/// Measures the app's own motion: `-demo YES -bench YES` plays each one a few times, prints how evenly the frames came, and quits.
@MainActor
final class Bench: NSObject {
    /// Without `-demo` it's your own calendars that are measured. Nothing in them is touched.
    nonisolated static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-bench") }
    private var gaps: [Double] = [], last: CFTimeInterval = 0
    /// How long each turn of the main thread took: Orchid's own work, apart from what the rest of the Mac is doing.
    private var turns: [Double] = [], woke: CFTimeInterval = 0

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append((now - last) * 1000) }
        last = now
    }

    func run(_ model: AppModel) async {
        guard let view = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })?.contentView else { return }
        try? await Task.sleep(for: .seconds(DemoCalendarSource.isOn ? 3 : 12))
        let width = model.panelWidth
        print("BENCH reduce motion is \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? "on" : "off") here")
        // `-many 75`: as many tasks as a full Craft has, over half of them in Miscellaneous. Open it with `-openedAreas misc`.
        let some = UserDefaults.standard.integer(forKey: "many"), keys = model.data.areas.filter(\.task).map(\.key)
        if some > 0 {
            model.data.tasks += (0..<some).map { i in
                var t = OrchidTask(title: String(repeating: "word \(i) ", count: 1 + i * 7 % 9), area: i % 5 < 3 ? "misc" : keys[i % keys.count], minutes: i % 3 * 15)
                if i % 5 == 0 { t.day = model.today + i % 4 - 1 }
                if i % 4 == 0 { t.due = model.today + i % 9 - 2 }
                return t
            }
            try? await Task.sleep(for: .seconds(1))
        }
        print("BENCH window \(Int(view.bounds.width)) wide, \(model.weekGrid?.shownBlocks ?? 0) blocks")
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self] _, a in
            MainActor.assumeIsolated {
                guard let self else { return }
                if a == .afterWaiting { self.woke = CACurrentMediaTime() } else if self.woke > 0 { self.turns.append((CACurrentMediaTime() - self.woke) * 1000) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        func measure(_ name: String, _ seconds: Double, _ act: (Int) -> Void) async {
            var all: [Double] = [], work: [Double] = []
            for i in 0..<6 {
                gaps = []; last = 0; turns = []
                act(i)
                try? await Task.sleep(for: .seconds(seconds))
                all += gaps; work += turns
                try? await Task.sleep(for: .milliseconds(seconds < 0.1 ? 60 : 250))
            }
            // Counted against the screen's own pace, so a motion that's slow all the way through shows up.
            guard !all.isEmpty else { return }
            let s = all.sorted(), pace = 1000 / Double((view.window?.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60)
            print(String(format: "BENCH %@: usual %.1f ms, 95%% %.1f ms, worst %.1f ms, missed %d of %d; own work worst %.1f ms, over 8 ms %d times", name, s[s.count / 2], s[Int(Double(s.count) * 0.95)], s.last!, s.reduce(0) { $0 + max(0, Int(($1 / pace).rounded()) - 1) }, Int(all.reduce(0, +) / pace), work.max() ?? 0, work.filter { $0 > 8 }.count))
            fflush(stdout)
        }
        if ProcessInfo.processInfo.arguments.contains("-check") {
            // How long each turn of the main thread takes, so work that would miss a 120 Hz frame shows on a 60 Hz screen too.
            var work: [Double] = [], woke = CACurrentMediaTime()
            let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 10_000_000) { _, a in
                if a == .afterWaiting { woke = CACurrentMediaTime() } else { work.append((CACurrentMediaTime() - woke) * 1000) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
            func check(_ name: String, _ seconds: Double, _ act: (Int) -> Void) async {
                work = []
                await measure(name, seconds, act)
                let s = work.sorted()
                print(String(format: "BENCH   work: worst %.1f ms, over 8.3 ms %d, over 16.7 ms %d", s.last ?? 0, s.filter { $0 > 8.3 }.count, s.filter { $0 > 16.7 }.count))
            }
            func swipe(_ speed: CGFloat) async {
                await check("swipe at \(Int(speed)) points a second", 1.0) { i in
                    Task {
                        model.weekGrid?.swipeStart()
                        var last = CACurrentMediaTime(); let end = last + 0.9
                        while last < end { try? await Task.sleep(for: .milliseconds(7)); let n = CACurrentMediaTime(); model.weekGrid?.swipe(by: (i % 2 == 0 ? 1 : -1) * speed * (n - last)); last = n }
                        model.weekGrid?.swipeEnd()
                    }
                }
            }
            for tasks in [false] {
                if model.tasksShown != tasks { model.toggleTasks(); try? await Task.sleep(for: .seconds(1)) }
                print("BENCH tasks \(tasks ? "open" : "closed")")
                await swipe(900); await swipe(3500)
            }
            func roll(_ name: String, _ by: @escaping (CGFloat) -> Bool) async {
                for speed in [600.0, 3000.0] {
                    await check("\(name) up and down at \(Int(speed))", 1.0) { i in
                        Task {
                            var last = CACurrentMediaTime(), way: CGFloat = i % 2 == 0 ? 1 : -1; let end = last + 0.9
                            while last < end { try? await Task.sleep(for: .milliseconds(7)); let n = CACurrentMediaTime(); if !by(way * speed * (n - last)) { way = -way }; last = n }
                        }
                    }
                }
            }
            await roll("week") { model.weekGrid?.roll(by: $0) ?? false }
            model.openDay(model.today); try? await Task.sleep(for: .seconds(1))
            await roll("open day") { model.dayGrid?.roll(by: $0) ?? false }
            model.closeDay(); try? await Task.sleep(for: .seconds(1))
            model.show(.month); try? await Task.sleep(for: .seconds(1))
            await roll("month") { model.monthGrid?.roll(by: $0) ?? false }
            model.show(.week); try? await Task.sleep(for: .seconds(1))
            await check("tasks panel", 0.36) { _ in model.toggleTasks() }
            await check("sidebar", 0.36) { _ in model.toggleSidebar() }
            fflush(stdout); exit(0)
        }
        // Many tasks coming and going at once, the way a first read of Craft brings them. It has to get to the end.
        if UserDefaults.standard.string(forKey: "only") == "tasks" {
            let few = Array(model.data.tasks.prefix(2)), areas = model.data.areas.filter(\.task).map(\.key)
            func many(_ n: Int) -> [OrchidTask] {
                (0..<75).map { i in
                    var t = OrchidTask(title: String(repeating: "word \(i) ", count: 1 + (i * 7 + n) % 12), area: areas[(i * i + n) % areas.count], minutes: i % 3 * 15)
                    if i % 5 < 2 { t.day = model.today + (i + n) % 4 - 1 }
                    if i % 3 == 0 { t.due = model.today + i % 9 - 2 }
                    if i % 2 == 0 { t.doneAt = Date().addingTimeInterval(-Double(i % 6) * 40_000) }
                    return t
                }
            }
            for i in 0..<60 {
                await measure("tasks \(i)", 0.05) { k in
                    let change = { model.data.tasks = k % 2 == 0 ? few + many(i) : few; model.filter = TaskFilter.allCases[(i / 4) % 4] }
                    if i % 2 == 0 { withAnimation(.snappy(duration: 0.18), change) } else { change() }
                    if i % 5 == 4 { model.toggleTasks() }
                }
            }
            print("BENCH tasks came through"); fflush(stdout); exit(0)
        }
        // One motion again and again, to look at with `sample`: `-only week`, `day` or `edge`.
        if let only = UserDefaults.standard.string(forKey: "only") {
            if only == "day" { model.openDay(model.today); try? await Task.sleep(for: .milliseconds(500)) }
            if only == "edge" { model.weekGrid?.willResize(); model.dayGrid?.willResize() }
            for _ in 0..<6 {
                if only == "edge" {
                    await measure(only, 0.4) { i in Task { for n in 0..<24 { model.resizePanel(i % 2 == 0 ? 300 + CGFloat(n) * 6 : 438 - CGFloat(n) * 6); try? await Task.sleep(for: .milliseconds(8)) } } }
                } else { await measure(only, 0.32) { _ in model.toggleTasks() } }
            }
            model.resizePanel(width)
            fflush(stdout); exit(0)
        }
        await measure("tasks panel", 0.32) { _ in model.toggleTasks() }
        await measure("sidebar", 0.32) { _ in model.toggleSidebar() }
        model.show(.month)
        try? await Task.sleep(for: .milliseconds(500))
        await measure("tasks panel in the month", 0.32) { _ in model.toggleTasks() }
        await measure("sidebar in the month", 0.32) { _ in model.toggleSidebar() }
        await measure("next and last month", 0.32) { i in model.page(i % 2 == 0 ? 1 : -1) }
        await measure("scrolling the month", 1) { i in
            Task { for _ in 0..<110 { model.monthGrid?.nudge(i % 2 == 0 ? 24 : -24); try? await Task.sleep(for: .milliseconds(8)) } }
        }
        model.show(.week)
        try? await Task.sleep(for: .milliseconds(300))
        await measure("open and close a day", 0.34) { i in if i % 2 == 0 { model.openDay(model.today) } else { model.closeDay() } }
        model.openDay(model.today)
        try? await Task.sleep(for: .milliseconds(500))
        await measure("tasks panel in an open day", 0.32) { _ in model.toggleTasks() }
        model.closeDay()
        try? await Task.sleep(for: .milliseconds(400))
        await measure("next and last week", 0.32) { i in model.page(i % 2 == 0 ? 1 : -1) }
        await measure("scrolling up and down", 1) { i in
            Task { for _ in 0..<110 { model.weekGrid?.nudge(0, i % 2 == 0 ? 11 : -11); try? await Task.sleep(for: .milliseconds(8)) } }
        }
        // Again and again before it's done.
        await measure("tasks panel, back and forth", 0.9) { _ in
            Task { for _ in 0..<8 { model.toggleTasks(); try? await Task.sleep(for: .milliseconds(90)) } }
        }
        await measure("swiping", 1) { i in
            Task { for _ in 0..<110 { model.weekGrid?.nudge(i % 2 == 0 ? 32 : -32); try? await Task.sleep(for: .milliseconds(8)) } }
        }
        await measure("swiping slowly", 1) { i in
            Task { for _ in 0..<110 { model.weekGrid?.nudge(i % 2 == 0 ? 7 : -7); try? await Task.sleep(for: .milliseconds(8)) } }
        }
        // A real swipe: fingers for a tenth of a second, then coming to rest. Also one that's caught halfway by the next.
        // The moves of the last measurement have to be over, or they would mix in.
        var before = CGFloat.infinity
        while let x = model.weekGrid?.across, x != before { before = x; try? await Task.sleep(for: .milliseconds(400)) }
        if let grid = model.weekGrid {
            for (name, by, again) in [("soft", CGFloat(5), false), ("usual", 14, false), ("hard", -30, false), ("caught", 16, true)] {
                var way: [CGFloat] = [], ended = false
                Task {
                    for _ in 0..<(again ? 3 : 1) {
                        for _ in 0..<14 { grid.drag(by, at: CACurrentMediaTime()); try? await Task.sleep(for: .milliseconds(8)) }
                        grid.release(by * 110)
                        try? await Task.sleep(for: .milliseconds(again ? 180 : 3200))
                    }
                    if again { try? await Task.sleep(for: .milliseconds(2600)) }
                    ended = true
                }
                while !ended { way.append(grid.across); try? await Task.sleep(for: .milliseconds(16)) }
                let steps = zip(way, way.dropFirst()).map { $1 - $0 }
                print("BENCH swipe \(name): \(Int(way.last! - way[0])) points, on a day: \(grid.restsOnDay), turned back: \(steps.contains { $0 * by < -0.5 }), steps " + steps.prefix(110).map { "\(Int($0.rounded()))" }.joined(separator: " "))
            }
        }
        // The same through the trackpad's own events, with their phases: 1 began, 2 changed, 4 ended, and what macOS adds afterwards.
        if let grid = model.weekGrid, let window = view.window {
            func send(_ x: Int, _ y: Int, _ phase: Int64, _ after: Int64 = 0) async {
                guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0) else { return }
                e.timestamp = CGEventTimestamp(CACurrentMediaTime() * 1_000_000_000)
                e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: after)
                let on = window.convertPoint(toScreen: grid.convert(NSPoint(x: grid.bounds.midX, y: grid.bounds.midY), to: nil))
                e.location = CGPoint(x: on.x, y: (NSScreen.screens.first?.frame.height ?? 0) - on.y)
                e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber)); e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
                if let n = NSEvent(cgEvent: e) { NSApp.postEvent(n, atStart: false); if phase == 1 { print("BENCH event in \(n.window == nil ? "no" : "the") window at \(n.locationInWindow)") } }
                try? await Task.sleep(for: .milliseconds(8))
            }
            for (name, x, y) in [("sideways", -12, 0), ("back", 12, 0), ("up and down", 1, -9), ("up and down, the scroll view alone", 1, -9), ("sideways, a little askew", -12, 4)] {
                let was = (grid.across, grid.hours), seen = grid.gestures
                grid.plain = name.hasSuffix("alone"); defer { grid.plain = false }
                for i in 0..<14 { await send(x, y, i == 0 ? 1 : 2) }
                await send(0, 0, 4)
                for i in 0..<12 { await send(x * 3 / 4, y * 3 / 4, 0, i == 0 ? 1 : 2) }
                await send(0, 0, 0, 3)
                try? await Task.sleep(for: .milliseconds(3200))
                print("BENCH trackpad \(name): \(Int(grid.across - was.0)) across, \(Int(grid.hours - was.1)) down, on a day: \(grid.restsOnDay), events seen \(grid.gestures - seen)")
            }
        }
        for l in [0, 2, 3, 1] {
            await measure("hours to level \(l)", 0.3) { i in model.weekGrid?.changeHours(to: i % 2 == 0 ? l : (l + 1) % 4) }
        }
        await measure("swipe and rest", 1.2) { i in
            Task { for _ in 0..<14 { model.weekGrid?.drag(i % 2 == 0 ? 16 : -16, at: CACurrentMediaTime()); try? await Task.sleep(for: .milliseconds(8)) }; model.weekGrid?.release(i % 2 == 0 ? 1800 : -1800) }
        }
        model.weekGrid?.willResize(); model.dayGrid?.willResize()
        await measure("resize", 0.4) { i in
            Task { for n in 0..<24 { model.resizePanel(i % 2 == 0 ? 300 + CGFloat(n) * 6 : 438 - CGFloat(n) * 6); try? await Task.sleep(for: .milliseconds(8)) } }
        }
        model.weekGrid?.didResize(); model.dayGrid?.didResize()
        model.resizePanel(width)
        await measure("Back, Ahead and the calendar", 0.32) { i in if i % 3 == 0 { model.openBack() } else if i % 3 == 1 { model.openAhead() } else { model.place = .now } }
        model.openBack()
        try? await Task.sleep(for: .milliseconds(300))
        await measure("sidebar in Back", 0.32) { _ in model.toggleSidebar() }
        model.openAhead("all")
        await measure("from area to area in Ahead", 0.32) { i in model.ahead.step(i < 3 ? 1 : -1, model) }
        fflush(stdout)
        exit(0)
    }
}

/// For the check: opens in a given state and size, and plays one slow slide, so pictures can be taken along the way.
@MainActor enum Film {
    static func run(_ model: AppModel) async {
        let d = UserDefaults.standard
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
        if d.double(forKey: "wide") > 0 { w.setFrame(NSRect(x: 0, y: w.frame.minY, width: d.double(forKey: "wide"), height: d.double(forKey: "high") > 0 ? d.double(forKey: "high") : 620), display: true) }
        try? await Task.sleep(for: .seconds(1))
        if !ProcessInfo.processInfo.arguments.contains("-asis") { model.weekGrid?.scroll(to: 780) }
        if d.string(forKey: "state") == "details" { if let b = model.real(Day.today).first(where: { $0.event != nil }) { model.open(b) } }
        if d.string(forKey: "state") == "day" { model.openDay(Day.today) }
        if d.string(forKey: "state") == "month" { model.show(.month) }
        if d.string(forKey: "state") == "present" { model.present() }
        guard let f = d.string(forKey: "film") else { return }
        try? await Task.sleep(for: .seconds(6))
        if f == "swipe" {
            model.weekGrid?.swipeStart()
            var last = CACurrentMediaTime(); let start = last
            while last - start < 9 { try? await Task.sleep(for: .milliseconds(7)); let n = CACurrentMediaTime(); model.weekGrid?.swipe(by: (n - start < 4.5 ? 1 : -1) * 3000 * (n - last)); last = n }
            model.weekGrid?.swipeEnd(); return
        }
        if f == "flurry" {
            // Everything opened and closed again before it's finished, then left to rest.
            for _ in 0..<4 {
                for act in [model.toggleTasks, model.toggleSidebar] { for _ in 0..<6 { act(); try? await Task.sleep(for: .milliseconds(110)) } }
                for i in 0..<6 { if i % 2 == 0 { model.openDay(model.today) } else { model.closeDay() }; try? await Task.sleep(for: .milliseconds(110)) }
            }
            return
        }
        if f == "days" {
            for k in 0..<8 { model.openDay(model.today + k % 3); try? await Task.sleep(for: .milliseconds(k < 4 ? 900 : 150)); model.closeDay(); try? await Task.sleep(for: .milliseconds(k < 4 ? 700 : 150)) }
            return
        }
        if f == "present" {
            for _ in 0..<12 { model.present(); try? await Task.sleep(for: .milliseconds(250)); model.presenting = false; try? await Task.sleep(for: .milliseconds(250)) }
            return
        }
        if f == "peek" { model.sidebarPeek = true; return }
        if f == "back" { model.toggleTasks(); try? await Task.sleep(for: .seconds(1.2)); model.toggleTasks(); try? await Task.sleep(for: .seconds(1.2)); model.toggleTasks(); return }
        if f == "tasks" { model.toggleTasks() } else { model.toggleSidebar() }
    }
}

