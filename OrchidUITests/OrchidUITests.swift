import XCTest

/// The checker's tests. Not for merging.
final class OrchidUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = true }
    private func launch(tasks: Bool, side: Bool = true, _ more: [String]) {
        app = XCUIApplication()
        // <true/> and not YES: the app reads these as yes or no, and a word would count as yes.
        app.launchArguments = ["-demo", "YES"] + (more.contains("-quiet") ? [] : ["-busy", "YES"]) + [ "-sidebar", side ? "<true/>" : "<false/>", "-tasks", tasks ? "<true/>" : "<false/>", "-ApplePersistenceIgnoreState", "YES"] + more
        app.launch()
    }
    private func shot(_ name: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orchid-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }
    private func film(_ name: String, _ count: Int, tasks: Bool, _ more: [String]) {
        launch(tasks: tasks, more); usleep(4_500_000)
        for i in 0..<count { shot(String(format: "%@-%02d", name, i)); usleep(300_000) }
    }
    private func key(_ k: String, _ m: XCUIElement.KeyModifierFlags = []) { app.typeKey(k, modifierFlags: m) }
    private func dots(_ name: String) {
        for n in ["Close", "Minimize", "Zoom"] { let b = app.windows.firstMatch.buttons["_XCUI:\(n)Window"]; print("FIELD \(name) \(n): \(b.exists ? "\(b.frame) \(b.isHittable)" : "none")") }
    }
    /// Quick toggling with the pointer at the left edge, then hovering the edge again and again.
    func test1Dots() {
        launch(tasks: false, ["-wide", "1000"]); sleep(3)
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.004, dy: 0.5)), mid = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        for round in 0..<4 {
            edge.hover(); usleep(300_000)
            for _ in 0..<(round == 0 ? 9 : 10) { key("s", .command) }
            sleep(1); shot("dot-quick-\(round)-b"); dots("quick \(round), at the edge")
            mid.hover(); sleep(1); shot("dot-quick-\(round)-c")
        }
        for i in 0..<8 { edge.hover(); usleep(i % 2 == 0 ? 900_000 : 350_000); shot("dot-hover-\(i)"); mid.hover(); usleep(i % 3 == 0 ? 150_000 : 700_000) }
        sleep(1); shot("dot-z-rest")
    }
    func test5Line() {
        for w in [240, 270, 300, 344, 420] { launch(tasks: true, ["-wide", "1000", "-panelWidth", "<real>\(w)</real>"]); sleep(3); shot("line-\(w)") }
        launch(tasks: true, ["-wide", "725"]); sleep(3); shot("line-w725")
        launch(tasks: true, ["-wide", "560"]); sleep(3); shot("line-w560")
        // Details opened with the tasks put away, then closed slowly: no tasks on the way out.
        launch(tasks: false, ["-wide", "1000", "-state", "details", "-slow", "YES"]); sleep(13); app.typeKey(.escape, modifierFlags: []); usleep(700_000); shot("out-alone"); sleep(1); shot("out-alone-2")
        launch(tasks: true, ["-wide", "1000", "-state", "details", "-slow", "YES"]); sleep(13); key("s"); usleep(700_000); shot("out-both"); sleep(10); shot("out-both-rest")
    }
    func test2Pages() {
        for wide in [560, 725, 1000] {
            launch(tasks: false, side: wide != 725, ["-wide", "\(wide)"]); sleep(3)
            key("1"); sleep(1); shot("b-\(wide)-1-week"); key("m"); sleep(1); shot("b-\(wide)-2-month")
            key("3"); sleep(1); shot("b-\(wide)-3-ahead"); app.buttons["ahead-work"].click(); sleep(1); shot("b-\(wide)-4-work")
            app.typeKey(.rightArrow, modifierFlags: []); sleep(1); shot("b-\(wide)-5-school")
            app.buttons["Look ahead"].click(); sleep(1); app.typeKey(.rightArrow, modifierFlags: []); app.typeKey(.rightArrow, modifierFlags: []); sleep(1); shot("b-\(wide)-6-look")
            if wide == 725 { app.typeKey(.escape, modifierFlags: []); sleep(1); key("s", .command); usleep(120_000); shot("b-725-7-sliding"); sleep(1); shot("b-725-8-side") }
        }
        launch(tasks: false, ["-wide", "700", "-high", "420"]); sleep(3); key("3"); sleep(1); app.buttons["ahead-school"].click(); sleep(1)
        app.buttons["Look ahead"].click(); sleep(1); app.typeKey(.rightArrow, modifierFlags: []); app.typeKey(.rightArrow, modifierFlags: []); sleep(1); shot("b-low-look")
    }
    func test3Took() {
        for (text, says) in [("1h", "1h"), ("1:30", "1h 30m"), ("banana", "")] {
            launch(tasks: true, ["-wide", "725"]); sleep(3); if text == "1h" { shot("t-0-tasks") }
            app.buttons.matching(identifier: "Mark done").firstMatch.click(); sleep(1); if text == "1h" { shot("t-1-pill") }
            let f = app.textFields["Minutes it took"]; f.click(); app.typeText(text); app.typeKey(.return, modifierFlags: []); sleep(1)
            if says.isEmpty { shot("t-2-wrong"); XCTAssertTrue(f.exists); continue }
            XCTAssertFalse(f.exists); key("1"); sleep(1); shot("t-3-\(text.prefix(1))-back"); XCTAssertTrue(app.staticTexts[says].firstMatch.exists, text)
        }
    }
    func test4Rest() {
        launch(tasks: false, ["-state", "details"]); sleep(3); shot("r-words")
        launch(tasks: true, ["-fakeGoogle", "YES"]); sleep(5); shot("r-craft")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Miscellaneous'")).firstMatch.click(); sleep(1); shot("r-craft-many")
        launch(tasks: false, ["-state", "day"]); sleep(3); shot("r-day"); key("]"); usleep(130_000); shot("r-day-moving"); sleep(1); shot("r-day-next"); key("["); sleep(1); shot("r-day-again")
        launch(tasks: true, ["-wide", "1000"]); sleep(3); shot("r-tasks"); launch(tasks: true, ["-wide", "1000", "-state", "month"]); sleep(3); shot("r-month")
    }
    private var win: XCUIElement { app.windows.firstMatch }
    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { win.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    /// A long list at the panel's narrow widths: at rest, on a row, down the list, and with a row's menu.
    func test6Narrow() {
        for (wide, panel, side) in [(735, 240, false), (735, 240, true), (735, 290, false), (735, 344, false), (560, 240, false), (1000, 240, true), (1000, 344, true)] {
            launch(tasks: true, side: side, ["-full", "YES", "-clock", "1230", "-wide", "\(wide)", "-panelWidth", "<real>\(panel)</real>"]); sleep(3)
            let n = "n-\(wide)-\(panel)\(side ? "s" : "")"
            shot(n + "-rest"); at(1 - CGFloat(panel) / CGFloat(wide) * 0.5, 0.45).hover(); sleep(1); shot(n + "-over")
            guard wide == 735, !side else { continue }
            // Down the list slowly: does it jump under the mouse?
            for i in 0..<6 { at(1 - CGFloat(panel) / CGFloat(wide) * 0.5, 0.40 + CGFloat(i) * 0.03).hover(); usleep(250_000); shot("\(n)-down-\(i)") }
            if panel == 240 {
                at(0.85, 0.5).scroll(byDeltaX: 0, deltaY: -400); sleep(1); shot(n + "-scrolled")
                for f in ["Today", "Past", "No time"] { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", f)).allElementsBoundByIndex.last?.click(); sleep(1); shot(n + "-" + f.prefix(2)) }
                key("s"); usleep(150_000); shot(n + "-closing"); sleep(1); key("s"); usleep(150_000); shot(n + "-opening"); sleep(1); shot(n + "-again")
            }
        }
    }
    func test9Glow() {
        // The glow on the edge: opened by a click there, by the key, and quick toggling with the mouse on it.
        launch(tasks: false, ["-wide", "735"]); sleep(3)
        let edge = app.descendants(matching: .any)["Resize the panel"].firstMatch
        func lit(_ s: String) { print("FIELD glow \(s): '\(edge.value as? String ?? "none")'"); shot("glow-" + s) }
        at(0.992, 0.5).hover(); usleep(500_000); lit("1-hover"); at(0.992, 0.5).click(); sleep(1); lit("2-clicked")
        at(0.5, 0.5).hover(); usleep(400_000); lit("3-away"); key("s"); sleep(1); lit("4-closed")
        at(0.996, 0.5).hover(); usleep(400_000); key("s"); sleep(1); lit("5-key"); for _ in 0..<7 { key("s") }; sleep(1); lit("6-quick")
        at(0.5, 0.5).hover(); usleep(400_000); lit("7-end")
    }
    func test7Calls() {
        for (wide, state) in [(1000, "week"), (725, "week"), (560, "week"), (1000, "day"), (560, "day"), (1000, "month")] {
            launch(tasks: wide == 725, ["-soon", "YES", "-clock", "900", "-wide", "\(wide)"] + (state == "week" ? [] : ["-state", state])); sleep(3); shot("c-\(state)-\(wide)")
            guard state == "week" else { continue }
            let way = app.buttons["Join Weekly check-in"].firstMatch
            print("FIELD call \(wide) join: \(way.exists ? "\(way.frame)" : "none"), pill: \(app.buttons["Join the call"].firstMatch.exists)")
            if way.exists, wide == 1000 {
                way.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(); sleep(1); shot("c-joined")
                print("FIELD after join, pill: \(app.buttons["Join the call"].firstMatch.exists), details: \(app.buttons["Join Zoom"].exists)")
            }
            if wide == 725 { app.buttons["Join the call"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(); sleep(2); shot("c-pill-pressed") }
            if wide == 560 { key("j", .command); sleep(1); shot("c-cmdj"); print("FIELD after J, pill: \(app.buttons["Join the call"].firstMatch.exists)") }
        }
        for wide in [1000, 560] { launch(tasks: false, ["-soon", "YES", "-clock", "900", "-wide", "\(wide)", "-state", "present"]); sleep(4); shot("c-present-\(wide)") }
        // Nothing left to join today.
        launch(tasks: false, ["-wide", "1000"]); sleep(3); key("j", .command); sleep(1); shot("c-none")
    }
    func test8Event() {
        for (wide, panel) in [(1000, 344), (735, 240), (560, 290)] {
            launch(tasks: false, side: wide == 1000, ["-quiet", "YES", "-fakeGoogle", "YES", "-clock", "1500", "-defaultCalendar", "google|me@example.com|me@example.com", "-wide", "\(wide)", "-panelWidth", "<real>\(panel)</real>"]); sleep(4)
            let n = "e-\(wide)"
            shot(n + "-before"); let sync = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Team sync'")).firstMatch
            if sync.exists { sync.click(); sleep(1); shot(n + "-sync"); app.typeKey(.escape, modifierFlags: []); sleep(1) }
            key("t"); sleep(1); at(0.4, 0.55).press(forDuration: 0.1, thenDragTo: at(0.4, 0.66)); sleep(1); shot(n + "-dragged"); let t = app.textFields["Event title"].exists ? app.textFields["Event title"] : app.textViews.firstMatch; guard t.exists else { print("FIELD \(wide) no new event"); continue }; t.click(); app.typeText("Planning the spring programme"); shot(n + "-new")
            app.textFields["Add guests"].click(); app.typeText("sam@example.com"); app.typeKey(.return, modifierFlags: []); sleep(1); shot(n + "-guest")
            if app.buttons["Add Google Meet?"].exists { app.buttons["Add Google Meet?"].click(); sleep(1) }
            for (b, m) in [("Add a reminder", "10 minutes before"), ("Add a reminder", "1 day before"), ("Busy", "Free"), ("Default visibility", "Private")] {
                guard app.buttons[b].firstMatch.exists else { print("FIELD \(wide) no button \(b)"); continue }
                app.buttons[b].firstMatch.click(); sleep(1); if b == "Busy" { shot(n + "-menu") }; if app.menuItems[m].exists { app.menuItems[m].click() } else { print("FIELD \(wide) no choice \(m)"); app.typeKey(.escape, modifierFlags: []) }; sleep(1)
            }
            if app.buttons["Time zone"].exists { app.buttons["Time zone"].click(); sleep(1); shot(n + "-zones"); if app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Tokyo'")).firstMatch.exists { app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Tokyo'")).firstMatch.click() } else { app.typeKey(.escape, modifierFlags: []) }; sleep(1) }
            shot(n + "-full")
            app.buttons["Add event"].firstMatch.click(); sleep(1); let send = app.windows.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
            shot(n + "-ask"); print("FIELD \(wide) dont-send: \(send.exists)"); if send.exists { send.click() }; sleep(6); shot(n + "-saved")
            if wide == 735 {
                // Only a reminder changes on an event with guests.
                let e = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Planning the spring'")).firstMatch
                if e.exists { e.click(); sleep(1); shot(n + "-reopened"); app.buttons["Remove this reminder"].firstMatch.click(); sleep(1); app.buttons["Save"].firstMatch.click(); sleep(1); shot(n + "-reminder-only") }
            }
        }
    }
    func test9Months() {
        for (wide, side) in [(1000, true), (725, true), (560, false)] {
            launch(tasks: false, side: side, ["-wide", "\(wide)"]); sleep(3); key("3"); sleep(1); shot("m-\(wide)-areas"); app.buttons["Months"].click(); sleep(1); shot("m-\(wide)-1")
            for _ in 0..<2 { app.buttons["Zoom out"].click(); usleep(500_000) }; shot("m-\(wide)-2-out")
            for _ in 0..<4 { app.buttons["Zoom in"].click(); usleep(500_000) }; shot("m-\(wide)-3-in")
            at(0.6, 0.5).scroll(byDeltaX: -900, deltaY: 0); sleep(1); shot("m-\(wide)-4-along"); app.buttons["Today"].firstMatch.click(); sleep(1); shot("m-\(wide)-5-today")
            key("s", .command); usleep(130_000); shot("m-\(wide)-6-sliding"); sleep(1); shot("m-\(wide)-7-side")
            app.typeKey(.escape, modifierFlags: []); sleep(1); shot("m-\(wide)-8-esc")
        }
        launch(tasks: false, ["-wide", "700", "-high", "420"]); sleep(3); key("3"); sleep(1); app.buttons["Months"].click(); sleep(1); shot("m-low")
    }
    /// The four hour heights in every view and size, on the way between them, and mixed with everything else that moves.
    func test10Levels() {
        for (wide, high, tasks) in [(1000, 700, false), (1000, 620, true), (735, 620, true), (560, 620, false), (735, 420, false)] {
            launch(tasks: tasks, side: wide == 1000, ["-quiet", "YES", "-short", "YES", "-soon", "YES", "-asis", "YES", "-clock", "840", "-wide", "\(wide)", "-high", "\(high)", "-panelWidth", "<real>240</real>"]); sleep(3)
            let n = "h-\(wide)-\(high)"; at(0.4, 0.5).hover()
            shot(n + "-1"); key("=", .command); sleep(1); shot(n + "-0")
            key("-", .command); sleep(1); key("-", .command); usleep(60_000); shot(n + "-moving"); sleep(1); shot(n + "-2"); key("-", .command); sleep(1); shot(n + "-3"); key("-", .command); sleep(1)
            at(0.4, 0.5).hover(); key(" "); sleep(1); shot(n + "-3-day"); key("=", .command); key("=", .command); sleep(1); shot(n + "-1-day"); key(" "); usleep(120_000); shot(n + "-day-closing"); sleep(1); shot(n + "-1-after")
        }
        // Everything at once, quickly, at the lowest height and back.
        launch(tasks: false, ["-asis", "YES", "-clock", "840", "-wide", "1000"]); sleep(3); at(0.5, 0.5).hover()
        for i in 0..<6 { key(i % 2 == 0 ? "-" : "=", .command); key("s"); key("s", .command); if i % 3 == 0 { shot("h-mix-\(i)") }; key(i % 2 == 0 ? "-" : "="  , .command); key("]"); key("t") }
        sleep(1); shot("h-mix-rest")
        for _ in 0..<5 { key("-", .command) }; sleep(1); shot("h-busy-3"); key("m"); sleep(1); shot("h-busy-3-month"); key("w"); sleep(1); shot("h-busy-3-week")
        // Making, moving and pulling at the lowest height.
        launch(tasks: false, ["-quiet", "YES", "-asis", "YES", "-clock", "840", "-wide", "1000", "-high", "700"]); sleep(3); for _ in 0..<3 { key("-", .command) }; sleep(1)
        at(0.45, 0.72).press(forDuration: 0.1, thenDragTo: at(0.45, 0.80)); sleep(1); shot("h-3-drawn"); app.typeKey(.escape, modifierFlags: []); sleep(1); key("=", .command); sleep(1); shot("h-2-after-esc")
        // Scrolling sideways and up and down by the test's own wheel, and up to the very top and bottom.
        at(0.5, 0.5).scroll(byDeltaX: 0, deltaY: 3000); sleep(1); shot("h-top"); at(0.5, 0.5).scroll(byDeltaX: 0, deltaY: -6000); sleep(1); shot("h-bottom")
        at(0.5, 0.5).scroll(byDeltaX: -300, deltaY: 0); sleep(2); shot("h-side")
        // A slow pan and its rest, at the lowest height.
        launch(tasks: false, ["-film", "swipe", "-asis", "YES", "-wide", "1000"]); sleep(3); for _ in 0..<3 { key("-", .command) }; sleep(4); for i in 0..<8 { shot("h-pan-\(i)"); usleep(500_000) }; sleep(5); shot("h-pan-rest")
    }
    func test11Fixes() {
        for wide in [1000, 560] { launch(tasks: false, ["-soon", "YES", "-clock", "900", "-wide", "\(wide)", "-state", "present"]); sleep(4); shot("p-\(wide)"); print("FIELD present \(wide): \(app.buttons["Join Zoom"].exists)"); at(0.5, 0.95).click(); sleep(1); shot("p-\(wide)-tasks") }
        launch(tasks: false, ["-fakeGoogle", "YES", "-quiet", "YES", "-clock", "900", "-defaultCalendar", "google|me@example.com|me@example.com", "-wide", "735", "-panelWidth", "<real>240</real>"]); sleep(4)
        at(0.4, 0.60).press(forDuration: 0.1, thenDragTo: at(0.4, 0.68)); sleep(1); app.typeText("Planning the spring programme"); app.textFields["Add guests"].click(); app.typeText("sam@example.com"); app.typeKey(.return, modifierFlags: []); sleep(1)
        app.buttons["Add Google Meet?"].click(); sleep(1); app.buttons["Repeat"].firstMatch.click(); sleep(1); app.menuItems["Every week"].click(); sleep(1); shot("f-240-new")
        app.buttons["Repeat"].firstMatch.exists ? () : app.buttons["Every week"].firstMatch.click(); sleep(1); if app.menuItems["Never"].exists { app.menuItems["Never"].click() } else { shot("f-240-repeat-menu"); app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Does'")).firstMatch.click() }; sleep(1)
        app.buttons["Add event"].firstMatch.click(); sleep(1); app.windows.buttons["Save without emailing"].firstMatch.click(); sleep(6); shot("f-240-link-pill"); print("FIELD link pill: \(app.buttons["Copy link"].exists)")
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Planning the spring'")).firstMatch
        e.click(); sleep(1); shot("f-240-reopened"); app.buttons["Add a reminder"].firstMatch.click(); sleep(1); app.menuItems["10 minutes before"].click(); sleep(1); app.buttons["Save"].firstMatch.click(); sleep(1); shot("f-240-reminder")
        print("FIELD asks after a reminder: \(app.windows.buttons["Send email"].firstMatch.exists)")
    }
}
