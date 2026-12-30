import XCTest

/// The checker's tests. Not for merging.
final class OrchidUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = true }
    private func launch(tasks: Bool, side: Bool = true, _ more: [String]) {
        app = XCUIApplication()
        // <true/> and not YES: the app reads these as yes or no, and a word would count as yes.
        app.launchArguments = ["-demo", "YES", "-busy", "YES", "-sidebar", side ? "<true/>" : "<false/>", "-tasks", tasks ? "<true/>" : "<false/>", "-ApplePersistenceIgnoreState", "YES"] + more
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
    /// The dots during a slow slide, a peek, and quick toggling with the pointer at the left edge.
    func test1Dots() {
        launch(tasks: false, ["-slow", "YES", "-film", "sidebar", "-wide", "1000"]); usleep(5_500_000)
        for i in 0..<9 { shot(String(format: "dot-%02d", i)); usleep(500_000) }
        launch(tasks: false, ["-wide", "1000"]); sleep(3); dots("at rest")
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.004, dy: 0.5)), mid = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        for round in 0..<3 {
            edge.hover()
            for _ in 0..<(9 + round) { key("s", .command) }
            shot("dot-quick-\(round)-a"); sleep(1); shot("dot-quick-\(round)-b"); dots("quick \(round), at the edge")
            mid.hover(); sleep(1); shot("dot-quick-\(round)-c"); dots("quick \(round), pointer away")
        }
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
}
