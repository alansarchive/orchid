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

    /// Orion's chat, with a stand-in for Claude.
    func test10Orion() {
        launch(["-orionWith", URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tools/fake_claude.py").path])
        app.typeKey("c", modifierFlags: []); usleep(150_000); shot("30-chat-opening"); sleep(1); shot("30-chat")
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Message to Orion'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        app.typeText("What does today look like?"); app.typeKey(.return, modifierFlags: [])
        let said = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'Would you like it' OR label CONTAINS 'Would you like it'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 15), "the answer comes in, and Claude was told the calendar and tasks"); shot("31-answer")
        // Drafts: see-through until the yes, real after it, and gone again with Undo.
        func words(_ t: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", t, t)).firstMatch }
        app.typeText("Plan my morning"); app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(words("I put a walk first").waitForExistence(timeout: 15), "drafts are taken, and a wrong one is refused"); usleep(400_000); shot("31-drafts")
        let all = app.buttons["Accept all 3"].firstMatch
        XCTAssertTrue(all.exists)
        app.typeKey(.escape, modifierFlags: []); app.typeKey("s", modifierFlags: []); sleep(1); shot("31-see-through"); app.typeKey("s", modifierFlags: []); app.typeKey("c", modifierFlags: []); sleep(1)
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(words("✓ Added").waitForExistence(timeout: 5)); shot("31-accepted")
        app.typeText("Tick the registrar one"); app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(words("that one is ticked").waitForExistence(timeout: 15), "ticking works straight away, and Orion knows its drafts were accepted"); shot("31-ticked")
        app.typeKey(.escape, modifierFlags: []); usleep(400_000)
        app.typeKey("z", modifierFlags: .command); usleep(600_000); app.typeKey("z", modifierFlags: .command); sleep(1)
        app.typeKey("c", modifierFlags: []); sleep(1)
        XCTAssertTrue(words("Undone").waitForExistence(timeout: 5)); shot("31-undone")
        app.typeText("Remember that walks go before nine"); app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(words("I wrote that down").waitForExistence(timeout: 15), "it knows the rules, writes one down, and refuses a password")
        XCTAssertTrue(words("Remembered: Walks go before nine").exists); shot("31-remembered")
        // A pasted picture goes with the message, and what Orion made can be opened.
        let dot = NSImage(size: NSSize(width: 60, height: 40), flipped: false) { NSColor.systemPink.setFill(); $0.fill(); return true }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setData(dot.tiffRepresentation, forType: .tiff)
        app.typeKey("v", modifierFlags: .command); usleep(500_000)
        app.typeText("Read this"); shot("31-attached"); app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(words("I saved a plan").waitForExistence(timeout: 15)); shot("31-files")
        // Dictation: words while you speak, a second reading, the names put right, and a word you change is learned.
        app.typeKey("d", modifierFlags: .command); sleep(2); shot("41-listening"); sleep(3)
        app.typeKey(.return, modifierFlags: []); usleep(700_000); shot("41-names")
        XCTAssertTrue(words("Korea group → Choria group").waitForExistence(timeout: 10), "the names are checked"); shot("41-dictated")
        XCTAssertEqual(field.value as? String, "Move the walk to three and tell the Choria group that Harbour House is booked")
        app.typeKey("a", modifierFlags: .command); app.typeText("Move the walk to three and tell the Choria group that Harbour Hoos is booked"); app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(words("meant “Hoos”").waitForExistence(timeout: 5), "what you change is learned"); sleep(3); shot("41-learned")
        app.typeText("fail"); app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'signed in to Claude' OR label CONTAINS 'signed in to Claude'")).firstMatch.waitForExistence(timeout: 10)); shot("32-not-signed-in")
        XCTAssertTrue(words("fail").isHittable, "the newest message stays in view above the notice")
        app.typeKey(.escape, modifierFlags: []); sleep(1); shot("33-chat-closed")
        XCTAssertFalse(field.exists && field.isHittable, "Esc closes the chat")
        // Wide, with the tasks away: the calendar makes room for it.
        app.typeKey("s", modifierFlags: [])
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: 300, dy: 0))); sleep(1)
        app.typeKey("c", modifierFlags: []); usleep(150_000); shot("34-wide-opening"); sleep(1); shot("34-wide")
        app.typeKey(.escape, modifierFlags: []); sleep(1); app.typeKey("1", modifierFlags: []); app.typeKey("c", modifierFlags: []); sleep(1); shot("35-on-back")
        app.typeKey(.escape, modifierFlags: []); sleep(1); app.typeKey("4", modifierFlags: []); sleep(1); shot("37-context")
        XCTAssertTrue(words("Walks go before nine").exists, "what it wrote down is on the Context page")
        words("Leave the evenings free").click(); usleep(400_000); app.typeKey("a", modifierFlags: .command); app.typeText("Keep the evenings free"); app.typeKey(.return, modifierFlags: []); sleep(1); shot("38-context-changed")
        XCTAssertTrue(words("Keep the evenings free").exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reading group'")).firstMatch.click(); usleep(500_000); shot("39-context-note")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Files'")).firstMatch.click(); usleep(500_000); shot("39-context-files")
        XCTAssertTrue(words("Lake plan.md").exists)
        // A chat that's turned off stays out of everything Orion can read.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chats'")).firstMatch.click(); sleep(1)
        let landlord = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Orion can read Landlord'")).firstMatch
        XCTAssertTrue(landlord.waitForExistence(timeout: 3)); landlord.click(); usleep(500_000); shot("39-context-chats")
        app.typeKey("c", modifierFlags: []); sleep(1); shot("39-context-and-chat")
        app.typeText("Who wrote about the walk?"); app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(words("Maya asked to move the walk").waitForExistence(timeout: 15), "it reads Beeper, but not the chat that's off"); shot("39-beeper")
        app.typeKey(.escape, modifierFlags: []); sleep(1); app.typeKey("2", modifierFlags: []); app.typeKey("s", modifierFlags: .command); sleep(1); shot("36-no-sidebar")
        app.typeKey("c", modifierFlags: []); sleep(1); shot("36-chat-brings-sidebar")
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
        sleep(1)
        XCTAssertTrue(dot.exists)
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
        at(0.996, 0.5).hover(); usleep(500_000); shot("22-right-edge")
        at(0.996, 0.5).click(); sleep(1); shot("23-week-panel")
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
        app.buttons["Add event"].click()
        let send = app.windows.buttons["Send email"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5)); shot("13-ask")
        send.click(); sleep(2)
        XCTAssertTrue(block("Coffee").exists); shot("14-google")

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
