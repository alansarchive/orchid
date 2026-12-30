import XCTest

/// Uses the app the way a person does, on made-up calendars.
final class OrchidUITests: XCTestCase {
    private var app: XCUIApplication!
    private var window: XCUIElement { app.windows.firstMatch }

    override func setUp() {
        continueAfterFailure = true
        if !name.contains("Google") { launch() }
    }

    private func launch(_ more: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-tasks", "YES", "-sidebar", "YES", "-ApplePersistenceIgnoreState", "YES"] + more
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 20))
        sleep(2)
    }

    private func shot(_ name: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orchid-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }
    /// The one that's on screen, when the end of a night shows on two days.
    private func block(_ start: String) -> XCUIElement {
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)), w = window.frame
        guard all.firstMatch.exists else { return all.firstMatch }
        return all.allElementsBoundByIndex.first { $0.frame.midY > w.minY + 60 && $0.frame.midY < w.maxY && $0.frame.midX > w.minX && $0.frame.midX < w.maxX } ?? all.firstMatch
    }
    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

    func test1Views() {
        shot("1-week")
        app.typeKey("m", modifierFlags: []); sleep(1); shot("2-month")
        app.typeKey("]", modifierFlags: []); sleep(1); shot("2-next-month"); app.typeKey("[", modifierFlags: []); sleep(1)
        app.typeKey("w", modifierFlags: []); sleep(1)
        app.typeKey(" ", modifierFlags: []); usleep(120_000); shot("3-day-opening"); sleep(1); shot("3-day")
        XCTAssertTrue(app.buttons["Back to the week"].exists)
        app.typeKey("]", modifierFlags: []); sleep(1); shot("3-day-next-week"); app.typeKey("[", modifierFlags: []); sleep(1); shot("3-day-again")
        app.typeKey(.escape, modifierFlags: []); sleep(1)
        app.typeKey("s", modifierFlags: []); app.typeKey("s", modifierFlags: .command); sleep(1); shot("4-only-calendar")
        app.typeKey("p", modifierFlags: []); sleep(1); shot("4-plan-hidden"); app.typeKey("p", modifierFlags: [])
    }

    func test2DragMakesAnEvent() {
        launch(["-clock", "1640"])
        app.typeKey("t", modifierFlags: []); sleep(1)
        let title = app.textFields["Event title"].exists ? app.textFields["Event title"] : app.textViews.firstMatch
        XCTAssertFalse(title.exists)
        at(0.45, 0.90).click(); sleep(1)
        XCTAssertFalse(title.exists, "a click on empty time must not make an event")
        at(0.45, 0.88).press(forDuration: 0.1, thenDragTo: at(0.45, 0.95)); sleep(1)
        shot("5-new-event")
        app.typeText("Made by dragging"); sleep(1)
        // A time typed by hand; the end keeps the event's length when the start moves.
        let starts = app.textFields["Starts at"]
        XCTAssertTrue(starts.exists)
        starts.click(); app.typeKey("a", modifierFlags: .command); app.typeText("1115 pm"); app.typeKey(.return, modifierFlags: []); sleep(1); shot("5-typed-time")
        XCTAssertEqual(starts.value as? String, "23:15")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Starts on'")).firstMatch.click(); sleep(1); shot("5-day-picker"); app.typeKey(.escape, modifierFlags: []); sleep(1)
        XCTAssertTrue(starts.exists, "Esc closes the small calendar, not the event")
        app.textFields["Event title"].exists ? app.textFields["Event title"].click() : app.textViews.firstMatch.click()
        app.typeKey(.return, modifierFlags: []); sleep(1)
        let made = block("Made by dragging")
        let found = made.waitForExistence(timeout: 5)
        shot("6-saved")
        // Late at night the week opens further down.
        if found { let y = window.frame.minY + window.frame.height * 0.62 - made.frame.midY; if abs(y) > 80 { at(0.45, 0.5).scroll(byDeltaX: 0, deltaY: y); sleep(1); shot("6-in-view") } }
        if !found { print("@@TREE\n" + app.debugDescription + "\n@@TREEEND"); return XCTFail("the new event isn't there") }

        let before = made.label
        made.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: at(0.30, 0.70)); sleep(1)
        XCTAssertNotEqual(block("Made by dragging").label, before, "dragging moves it")
        shot("7-moved")
        app.typeKey("z", modifierFlags: .command); sleep(1)
        XCTAssertEqual(block("Made by dragging").label, before, "Command Z puts it back")

        block("Made by dragging").click(); sleep(1); shot("8-details")
        // Times that are typed and then left with Tab, Save or Command Return, never with Return.
        let ends = app.textFields["Ends at"]
        func minutes(_ e: XCUIElement) -> Int { let p = (e.value as? String ?? "").split(separator: ":").compactMap { Int($0) }; return p.count == 2 ? p[0] * 60 + p[1] : -1 }
        func fill(_ e: XCUIElement, _ t: String) { e.click(); app.typeKey("a", modifierFlags: .command); app.typeText(t) }
        let long = (minutes(ends) - minutes(starts) + 1440) % 1440
        fill(starts, "2100"); app.typeKey(.tab, modifierFlags: []); sleep(1); shot("8-tab")
        XCTAssertEqual(minutes(starts), 1260); XCTAssertEqual(minutes(ends), 1260 + long, "the end follows the start")
        app.typeKey(.tab, modifierFlags: []); sleep(1)
        XCTAssertEqual(minutes(ends), 1260 + long, "leaving the end alone doesn't change it")
        fill(ends, "2310"); app.buttons["Save"].click(); sleep(1); shot("8-saved")
        XCTAssertFalse(starts.exists)
        XCTAssertTrue(block("Made by dragging").label.contains("21:00") && block("Made by dragging").label.contains("23:10"), "Save takes a typed time: " + block("Made by dragging").label)
        block("Made by dragging").click(); sleep(1)
        fill(starts, "2130"); app.typeKey(.return, modifierFlags: .command); sleep(1)
        XCTAssertTrue(block("Made by dragging").label.contains("21:30") && block("Made by dragging").label.contains("23:40"), "so does Command Return: " + block("Made by dragging").label)
        block("Made by dragging").click(); sleep(1)
        fill(starts, "2000"); app.typeKey(.escape, modifierFlags: []); sleep(1); app.typeKey(.escape, modifierFlags: []); sleep(1)
        XCTAssertTrue(block("Made by dragging").label.contains("21:30"), "Esc drops what was typed")
    }

    func test3Present() {
        app.menuBars.menuBarItems["View"].click()
        app.menuItems["Present"].click(); sleep(3); shot("9-present")
        app.typeKey(" ", modifierFlags: []); sleep(1); shot("10-back")
    }

    func test5ResizeAndBubble() {
        let edge = app.descendants(matching: .any)["Resize the panel"].firstMatch
        XCTAssertTrue(edge.exists)
        let was = edge.frame.midX, grab = edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        grab.press(forDuration: 0.1, thenDragTo: grab.withOffset(CGVector(dx: -90, dy: 0))); sleep(1)
        XCTAssertEqual(edge.frame.midX, was - 90, accuracy: 12, "the panel follows its edge")
        edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).hover(); usleep(500_000)
        shot("16-wider")
        edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).doubleTap(); sleep(1)
        XCTAssertEqual(edge.frame.midX, was, accuracy: 4, "double-click gives the normal width")
        app.typeKey("s", modifierFlags: []); sleep(1); shot("17-closed")
        app.typeKey("s", modifierFlags: .command); sleep(1); shot("17-no-sidebar")
        app.typeKey("s", modifierFlags: .command); sleep(1)
        app.typeKey("m", modifierFlags: []); sleep(1)
        app.typeKey("t", modifierFlags: []); sleep(1); shot("17-month-to-today")
        app.typeKey("s", modifierFlags: []); sleep(1)
        XCTAssertEqual(edge.frame.midX, was, accuracy: 4)
        app.typeKey("t", modifierFlags: []); sleep(1)
        at(0.20, 0.45).hover()
        for y in stride(from: 0.30, to: 0.50, by: 0.01) { at(0.20, y).hover(); if y > 0.33 && y < 0.38 { shot("18-line-\(Int(y * 100))") } }
    }

    func test7QuickAndNarrow() {
        for _ in 0..<9 { app.typeKey("s", modifierFlags: []) }
        shot("30-mid-toggle"); sleep(1); shot("31-after-toggles")
        app.typeKey("s", modifierFlags: []); sleep(1)
        // The window's dots go with the sidebar, however quickly it's toggled.
        let dot = window.buttons["_XCUI:CloseWindow"]
        XCTAssertTrue(dot.exists)
        let home = dot.exists ? dot.frame.minX : 0
        for _ in 0..<7 { app.typeKey("s", modifierFlags: .command) }
        shot("30-dots-moving"); sleep(1); shot("31-dots-gone")
        XCTAssertFalse(dot.exists && dot.isHittable, "no dots without the sidebar")
        for _ in 0..<5 { app.typeKey("s", modifierFlags: .command) }
        sleep(1); shot("31-dots-back")
        XCTAssertTrue(dot.waitForExistence(timeout: 3), "the dots come back with the sidebar")
        if dot.exists { XCTAssertEqual(dot.frame.minX, home, accuracy: 1, "back where they were") }
        // At the left edge the sidebar floats out, and the dots with it, also right after quick toggling. A pointer that was there already has to move first.
        for _ in 0..<5 { app.typeKey("s", modifierFlags: .command) }
        at(0.02, 0.4).hover(); at(0.004, 0.5).hover(); sleep(1); shot("31-dots-floating")
        XCTAssertTrue(dot.exists && dot.isHittable)
        at(0.45, 0.5).hover(); sleep(1); shot("31-floated-away")
        app.typeKey("s", modifierFlags: .command); sleep(1)
        at(0.45, 0.50).scroll(byDeltaX: 0, deltaY: 200); sleep(1); shot("32-titles")
        // Narrow, with a new event's details open.
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: -(window.frame.width - 730), dy: 0))); sleep(1)
        shot("33-narrow")
        at(0.30, 0.60).press(forDuration: 0.1, thenDragTo: at(0.30, 0.68)); sleep(1); shot("34-narrow-details")
        let field = app.textFields["Location"].firstMatch
        if field.exists { field.click(); app.typeText("coffee shop"); sleep(1); shot("35-location") }
    }

    func test6Playful() {
        at(0.45, 0.50).scroll(byDeltaX: -40, deltaY: 0); shot("19-swiping"); sleep(2); shot("20-settled")
        app.typeKey("t", modifierFlags: []); sleep(1)
        at(0.278, 0.445).hover(); usleep(400_000); shot("21-owl")
        app.typeKey("s", modifierFlags: []); sleep(1)
        let edge = app.descendants(matching: .any)["Resize the panel"].firstMatch
        at(0.996, 0.5).hover(); usleep(500_000); shot("22-right-edge")
        XCTAssertEqual(edge.value as? String, "lit")
        at(0.996, 0.5).click(); sleep(1); shot("23-week-panel")
        XCTAssertEqual(edge.value as? String, "", "the light goes out when the edge slides away from the mouse")
        edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover(); usleep(400_000)
        XCTAssertEqual(edge.value as? String, "lit", "and comes back under the mouse")
        app.typeKey("s", modifierFlags: []); sleep(1); XCTAssertEqual(edge.value as? String, "", "also with the key"); app.typeKey("s", modifierFlags: []); sleep(1)
        at(0.037, 0.76).hover(); usleep(400_000); shot("24-tip")
        app.typeKey("s", modifierFlags: .command); sleep(1); shot("25-sidebar-away")
        at(0.004, 0.5).hover(); usleep(700_000); shot("26-sidebar-out")
        let dots = ["Close", "Minimize", "Zoom", "FullScreen"].map { window.buttons["_XCUI:\($0)Window"] }.filter(\.exists).map(\.frame.midY)
        XCTAssertGreaterThan(dots.count, 1)
        XCTAssertLessThan((dots.max() ?? 0) - (dots.min() ?? 0), 2, "the window's dots stand in one row")
        at(0.03, 0.5).hover(); sleep(1); shot("27-sidebar-stays")
        at(0.4, 0.5).hover(); sleep(1); shot("28-sidebar-gone")
    }

    func test8Back() {
        // A tick asks how long it took, and Back shows the answer.
        app.buttons.matching(identifier: "Mark done").firstMatch.click(); sleep(1); shot("39-took")
        XCTAssertTrue(app.buttons["Mark not done"].firstMatch.exists, "a ticked task looks ticked under Done today")
        let took = app.textFields["Minutes it took"]
        XCTAssertTrue(took.exists)
        took.click(); app.typeText("soon"); app.typeKey(.return, modifierFlags: []); sleep(1); shot("39-took-wrong")
        XCTAssertTrue(took.exists, "words that aren't a length are asked again")
        app.typeKey("a", modifierFlags: .command); app.typeText("1h 30"); app.typeKey(.return, modifierFlags: []); sleep(1)
        XCTAssertFalse(took.exists)
        app.typeKey("1", modifierFlags: []); sleep(1); shot("40-back")
        XCTAssertTrue(app.staticTexts["1h 30m"].firstMatch.exists)
        let title = app.staticTexts["back-title"]
        XCTAssertTrue(title.exists)
        let now = title.value as? String ?? title.label
        app.typeKey("[", modifierFlags: []); sleep(1); shot("41-back-last-week")
        XCTAssertNotEqual(title.value as? String ?? title.label, now)
        app.typeKey("]", modifierFlags: []); app.typeKey("]", modifierFlags: []); sleep(1)
        XCTAssertEqual(title.value as? String ?? title.label, now, "Back must not go past this week")
        app.typeKey("m", modifierFlags: []); sleep(1); shot("42-back-month")
        app.typeKey("s", modifierFlags: .command); sleep(1); shot("43-back-no-sidebar")
        // A corner pull makes the window small.
        at(0.999, 0.999).press(forDuration: 0.1, thenDragTo: at(0.55, 0.9)); sleep(1); shot("44-back-narrow")
        app.typeKey(.escape, modifierFlags: []); sleep(1); shot("45-back-to-now")
        XCTAssertFalse(title.exists)
    }

    func test9Ahead() {
        app.typeKey("3", modifierFlags: []); sleep(1); shot("50-ahead")
        app.buttons["Months"].click(); sleep(1); shot("56-months")
        app.buttons["Zoom out"].click(); sleep(1); shot("57-months-out")
        app.typeKey(.escape, modifierFlags: []); sleep(1)
        XCTAssertTrue(app.buttons["ahead-work"].exists, "Esc goes back to the areas")
        app.buttons["ahead-work"].click(); sleep(1); shot("51-ahead-work")
        XCTAssertTrue(app.buttons["All areas"].exists)
        app.typeKey(.rightArrow, modifierFlags: []); sleep(1); shot("52-ahead-school")
        app.buttons["Look ahead"].click(); sleep(1); shot("53-look")
        for _ in 0..<2 { app.typeKey(.rightArrow, modifierFlags: []); usleep(400_000) }
        shot("53-look-long")
        XCTAssertTrue(app.buttons["Next"].isHittable, "a lot of words don't push Next away")
        XCTAssertTrue(window.frame.contains(app.buttons["Next"].frame) && window.frame.contains(app.buttons["Close"].firstMatch.frame))
        at(0.5, 0.5).scroll(byDeltaX: 0, deltaY: -900); sleep(1); shot("53-look-scrolled")
        app.typeKey(.rightArrow, modifierFlags: []); usleep(400_000)
        XCTAssertTrue(app.buttons["Done looking"].exists); shot("54-look-last")
        app.buttons["Done looking"].click(); sleep(1); app.typeKey(.escape, modifierFlags: []); sleep(1); shot("55-ahead-looked")
        app.typeKey("2", modifierFlags: []); sleep(1)
        XCTAssertFalse(app.staticTexts["ahead-title"].exists)
    }

    /// A Zoom call whose link is only in the notes, four minutes from now.
    func test10Calls() {
        launch(["-soon", "YES", "-clock", "900"])
        let pill = app.buttons["Join the call"].firstMatch, way = app.buttons["Join Weekly check-in"].firstMatch
        XCTAssertTrue(pill.exists); XCTAssertTrue(way.exists); shot("60-soon")
        let day = block("Weekly check-in"); day.click(); sleep(1); shot("61-call-details")
        XCTAssertTrue(app.buttons["Join Zoom"].exists); XCTAssertTrue(app.buttons["Copy link"].exists)
        app.typeKey(.escape, modifierFlags: []); sleep(1)
        app.menuBars.menuBarItems["View"].click(); app.menuItems["Present"].click(); sleep(3); shot("62-present-call")
        XCTAssertTrue(app.buttons["Join Zoom"].exists)
        app.typeKey(" ", modifierFlags: []); sleep(1)
        XCTAssertTrue(way.exists)
        // Pressed like a mouse would: click() goes by the event under the button, and scrolls the calendar to look for it.
        way.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(); sleep(1); shot("63-joined")
        XCTAssertFalse(app.buttons["Join the call"].exists, "once you've joined, the red line tells the time again")
        XCTAssertTrue(way.exists, "the event keeps its button")
        XCTAssertFalse(app.buttons["Join Zoom"].exists, "Join doesn't open the details")
    }

    /// A small window with the narrowest panel and a long list: nothing in the panel leaves it.
    func test11SmallPanel() {
        launch(["-full", "YES", "-clock", "1230"])
        app.typeKey("s", modifierFlags: .command); sleep(1)
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: -(window.frame.width - 735), dy: 0))); sleep(1); shot("80-small")
        let edge = app.descendants(matching: .any)["Resize the panel"].firstMatch, grab = edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        grab.press(forDuration: 0.2, thenDragTo: grab.withOffset(CGVector(dx: window.frame.maxX - edge.frame.midX - 215, dy: 0))); sleep(1); shot("81-narrowest")
        func inside(_ when: String) {
            let left = edge.frame.midX, right = window.frame.maxX
            XCTAssertEqual(right - left, 240, accuracy: 4, "the panel is at its narrowest")
            for name in ["All", "Today", "Past", "No time", "Mark done", "Add a task to Work"] {
                let all = app.buttons.matching(identifier: name).allElementsBoundByIndex, b = name == "Today" ? all.max { $0.frame.minX < $1.frame.minX } ?? app.buttons[name] : app.buttons[name].firstMatch
                guard b.exists else { XCTAssertTrue(name.hasPrefix("Add"), "\(name) is there, \(when)"); continue }
                XCTAssertGreaterThanOrEqual(b.frame.minX, left - 1, "\(name) starts in the panel, \(when)")
                XCTAssertLessThanOrEqual(b.frame.maxX, right + 1, "\(name) ends in the panel, \(when)")
            }
            XCTAssertLessThanOrEqual(app.buttons["Month"].firstMatch.frame.maxX, left, "the toolbar stays over the calendar, \(when)")
        }
        inside("at rest")
        at(0.85, 0.4).hover(); sleep(1); shot("82-narrowest-hover"); inside("under the mouse")
        app.buttons["Past"].firstMatch.click(); sleep(1); shot("83-narrowest-past"); inside("on Past")
        at(0.85, 0.5).scroll(byDeltaX: 0, deltaY: -600); sleep(1); shot("84-narrowest-scrolled")
    }

    /// Two fingers on the trackpad, with the phases a real one sends: 1 began, 2 changed, 4 ended, and what macOS adds afterwards.
    private func fingers(_ steps: [(x: Int32, y: Int32)], pause: useconds_t = 8000) {
        func send(_ x: Int32, _ y: Int32, _ phase: Int64, _ after: Int64 = 0) {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) else { return XCTFail("no event") }
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: after)
            e.post(tap: .cghidEventTap)
        }
        for (i, s) in steps.enumerated() { send(s.x, s.y, i == 0 ? 1 : 2); usleep(pause) }
        send(0, 0, 4)
        // The scroll view would run on with these; the calendar has to leave them out sideways.
        for i in 0..<12 { send((steps.last?.x ?? 0) * 3 / 4, (steps.last?.y ?? 0) * 3 / 4, 0, i == 0 ? 1 : 2); usleep(8000) }
        send(0, 0, 0, 3)
    }
    func test12Swiping() {
        launch(["-clock", "900"])
        let day = { (n: Int) -> XCUIElement in self.app.groups[Calendar.current.date(byAdding: .day, value: n, to: Date())!.formatted(date: .complete, time: .omitted)].firstMatch }
        at(0.45, 0.6).hover(); sleep(1)
        XCTAssertTrue(day(0).exists)
        let home = day(0).frame.minX, wide = day(0).frame.width, top = day(0).frame.minY
        func passed() -> CGFloat { (home - (day(0).exists ? day(0).frame.minX : -9999)) / wide }
        fingers(Array(repeating: (-6, 0), count: 12)); usleep(300_000); shot("90-coasting"); sleep(3); shot("91-at-rest")
        let soft = passed(); print("CHANGE swipe soft: \(soft) days")
        XCTAssertGreaterThan(soft, 0.9); XCTAssertEqual(soft, soft.rounded(), accuracy: 0.02, "at rest on a day")
        fingers(Array(repeating: (6, 0), count: 12)); sleep(3); print("CHANGE swipe back: \(passed()) days")
        XCTAssertEqual(passed(), 0, accuracy: 0.02)
        // Resting before letting go, less than half a day on, goes back.
        fingers(Array(repeating: (-4, 0), count: 10) + Array(repeating: (0, 0), count: 1), pause: 60_000); sleep(2); print("CHANGE swipe rested: \(passed()) days")
        XCTAssertEqual(passed(), passed().rounded(), accuracy: 0.02)
        fingers(Array(repeating: (0, -8), count: 12)); sleep(2); print("CHANGE upright: \(top - day(0).frame.minY) points")
        XCTAssertNotEqual(day(0).frame.minY, top, "up and down still scrolls the hours"); XCTAssertEqual(passed(), passed().rounded(), accuracy: 0.02)
    }

    /// Needs Tools/fake_google.py running. What it was sent is checked by the workflow.
    func test4Google() {
        launch(["-clock", "1640", "-fakeGoogle", "YES", "-defaultCalendar", "google|me@example.com|me@example.com"])
        app.typeKey("t", modifierFlags: []); sleep(1)
        XCTAssertTrue(block("Team sync").waitForExistence(timeout: 5))
        at(0.45, 0.88).press(forDuration: 0.1, thenDragTo: at(0.45, 0.95)); sleep(1)
        app.typeText("Coffee"); sleep(1)
        let guests = app.textFields["Add guests"]
        XCTAssertTrue(guests.exists)
        guests.click(); app.typeText("jo")
        let jordan = app.buttons["Jordan Lee, jordan@example.com"]
        XCTAssertTrue(jordan.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Jo Park, jo.park@example.com"].exists, "someone who only sent mail is suggested")
        shot("11-guests")
        jordan.click()
        app.textFields["Location"].click(); app.typeText("blue")
        let place = app.buttons["Blue Door Books, 12 Main St"]
        XCTAssertTrue(place.waitForExistence(timeout: 5)); shot("12-place")
        place.click(); sleep(1)
        // A second guest's address, left without Return.
        app.textFields["Add guests"].click(); app.typeText("sam@example.com")
        app.buttons["Video call"].click(); sleep(1); shot("12-call-menu"); app.menuItems["Google Meet"].click(); sleep(1)
        app.buttons["Add a reminder"].click(); sleep(1); app.menuItems["10 minutes before"].click(); sleep(1)
        app.buttons["Time zone"].click(); sleep(1); shot("12-zones"); app.typeKey(.escape, modifierFlags: []); sleep(1)
        shot("12-rows")
        app.buttons["Add event"].click()
        let send = app.windows.buttons["Send email"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5)); shot("13-ask")
        send.click(); sleep(2)
        XCTAssertTrue(block("Coffee").exists); shot("14-google")
        XCTAssertTrue(app.buttons["Copy link"].waitForExistence(timeout: 15), "the new Meet's link comes by itself"); shot("14-call-ready")
        block("Coffee").click(); sleep(1); shot("14-call-details")
        XCTAssertTrue(app.buttons["Join Google Meet"].exists)
        app.typeKey(.escape, modifierFlags: []); sleep(1)

        // Craft: a time in the title and a tick go there, and come back.
        XCTAssertTrue(app.staticTexts["Read chapter 4"].firstMatch.exists, "a Craft task's title without its link and time")
        XCTAssertTrue(app.staticTexts["Run 5-10 min"].firstMatch.exists, "a range isn't a time")
        shot("14-craft")
        app.buttons["45m"].firstMatch.click(); sleep(1); shot("14-menu")
        app.menuItems["30m"].firstMatch.click(); sleep(3)
        app.buttons.matching(identifier: "Mark done").element(boundBy: 1).click(); sleep(3); shot("14-craft-after")
        // Thousands of old tasks in one area open at once.
        let misc = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Miscellaneous'")).firstMatch
        if misc.exists {
            let from = Date(); misc.click(); sleep(1); shot("14-many")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Old note' OR value BEGINSWITH 'Old note'")).firstMatch.exists)
            XCTAssertLessThan(Date().timeIntervalSince(from), 12, "a long list doesn't hold Orchid up")
            misc.click(); sleep(1)
        } else { XCTFail("no Miscellaneous") }
        // Ahead reads your pages, and only reads them.
        app.typeKey("3", modifierFlags: []); sleep(2); shot("14-ahead-craft")
        app.buttons["ahead-work"].click(); sleep(1)
        XCTAssertTrue(app.staticTexts["A calmer spring"].firstMatch.exists, "words without their marks")
        XCTAssertTrue(app.staticTexts["hand it over"].firstMatch.exists, "a dated line is on the path")
        XCTAssertFalse(app.staticTexts["Not a thought"].firstMatch.exists)
        app.typeKey("2", modifierFlags: []); sleep(1)

        block("Team sync").click(); sleep(1); shot("15-series")
        app.typeKey(.escape, modifierFlags: []); sleep(1)
        block("Team sync").click(); sleep(1)
        app.buttons["Delete (⌫)"].firstMatch.exists ? app.buttons["Delete (⌫)"].firstMatch.click() : app.buttons["Delete"].firstMatch.click()
        let later = app.windows.buttons["This and later ones"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 5)); later.click(); sleep(2)
        XCTAssertFalse(block("Team sync").exists)
    }
}
