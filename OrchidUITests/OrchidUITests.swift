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
    func test1Film() {
        launch(tasks: false, side: false, ["-film", "peek"]); usleep(9_000_000); shot("f-peek")
    }
    func test4Fields() {
        launch(tasks: false, []); sleep(2)
        app.typeKey("t", modifierFlags: []); sleep(1); shot("p-0"); app.typeKey("p", modifierFlags: []); sleep(1); shot("p-1"); app.typeKey("p", modifierFlags: []); sleep(1); shot("p-2")
        launch(tasks: false, ["-state", "details"]); sleep(3); shot("d-0")
        let starts = app.textFields["Starts at"]
        XCTAssertTrue(starts.waitForExistence(timeout: 5))
        // Typed, then Save clicked straight away, without Return.
        starts.click(); app.typeKey("a", modifierFlags: .command); app.typeText("1115 pm"); shot("d-1-typed")
        app.buttons["Save"].firstMatch.click(); sleep(2); shot("d-2-saved")
        let made = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Meeting 1 about' AND label CONTAINS '23:15'")).firstMatch
        XCTAssertTrue(made.waitForExistence(timeout: 3), "a typed time is saved without pressing Return")
        // Typed, then a click on the calendar.
        launch(tasks: false, ["-state", "details"]); sleep(3)
        starts.click(); app.typeKey("a", modifierFlags: .command); app.typeText("2215")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.97)).click(); sleep(2); shot("d-3-clicked-away")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Meeting 1 about' AND label CONTAINS '22:15'")).firstMatch.waitForExistence(timeout: 3), "and when clicking away")
        launch(tasks: false, ["-state", "details"]); sleep(3)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Starts on'")).firstMatch.click(); sleep(1); shot("d-4-day")
    }
    func test3Craft() {
        launch(tasks: true, ["-fakeGoogle", "YES"]); sleep(3); shot("k-craft")
    }
    func test2Sizes() {
        for wide in [560, 725, 1000] { launch(tasks: false, ["-wide", "\(wide)", "-state", "details"]); sleep(3); shot("n-\(wide)-details") }
        launch(tasks: true, ["-wide", "740", "-panelWidth", "<real>480</real>"]); sleep(3); shot("n-740-widepanel")
        launch(tasks: false, side: false, ["-wide", "560"]); sleep(3); shot("n-560-noside")
        launch(tasks: false, ["-wide", "1000", "-state", "present"]); sleep(4); shot("n-1000-present")
        launch(tasks: false, ["-wide", "560", "-state", "present"]); sleep(4); shot("n-560-present")
        // As few days as it goes.
        launch(tasks: false, ["-wide", "520"]); sleep(3); shot("n-520-week")
        launch(tasks: true, ["-wide", "722", "-panelWidth", "<real>480</real>"]); sleep(3); shot("n-722-widepanel")
    }
}
