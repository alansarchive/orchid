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
        func fresh() { launch(tasks: false, ["-state", "details"]); sleep(3) }
        func reads(_ name: String) { for f in ["Starts at", "Ends at"] { print("FIELD \(name) \(f): \(app.textFields[f].exists ? "\(app.textFields[f].value ?? "")" : "gone")") } }
        fresh()
        let starts = app.textFields["Starts at"]
        func type(_ t: String) { starts.click(); app.typeKey("a", modifierFlags: .command); app.typeText(t) }
        func meeting(_ name: String) { for e in app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Meeting 1 about'")).allElementsBoundByIndex.prefix(4) { print("BLOCK \(name): \(e.label) \(e.frame)") } }
        meeting("before"); type("1320"); app.typeKey(.return, modifierFlags: []); sleep(1); reads("return"); shot("e-1-return"); app.buttons["Save"].firstMatch.click(); sleep(2); meeting("return, saved"); shot("e-2-return-saved")
        fresh(); type("1320"); app.buttons["Save"].firstMatch.click(); sleep(2); meeting("saved at once"); shot("e-3-saved-at-once")
        fresh(); type("1320"); app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.29)).click(); sleep(2); reads("clicked away"); meeting("clicked away"); shot("e-4-clicked-away")
        fresh(); type("1320"); app.typeKey(.tab, modifierFlags: []); sleep(1); reads("tab"); shot("e-5-tab")
        fresh(); type("banana"); app.typeKey(.return, modifierFlags: []); sleep(1); reads("nonsense")
        fresh(); app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Starts on'")).firstMatch.click(); sleep(1)
        app.typeKey(.escape, modifierFlags: []); sleep(1); reads("esc in the day picker"); shot("e-6-esc")
        app.typeKey(.escape, modifierFlags: []); sleep(1); reads("esc again")
        launch(tasks: false, []); sleep(2); app.typeKey("t", modifierFlags: []); sleep(1)
        let mid = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)); mid.hover()
        app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: -2000); sleep(1); shot("e-7-early")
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
