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
        let starts = app.textFields["Starts at"], ends = app.textFields["Ends at"]
        func type(_ t: String, _ f: XCUIElement) { f.click(); app.typeKey("a", modifierFlags: .command); app.typeText(t) }
        func moved(_ name: String, _ a: String, _ b: String) {
            sleep(2)
            let n = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Early flight, \(a)–\(b)")).count
            print("BLOCK \(name): \(a) to \(b) found \(n)"); XCTAssertGreaterThan(n, 0, name)
        }
        type("1320", starts); app.buttons["Save"].firstMatch.click(); moved("saved at once", "13:20", "14:20"); shot("e-1-saved-at-once")
        fresh(); type("1320", starts); app.typeKey(.return, modifierFlags: .command); moved("command return", "13:20", "14:20")
        fresh(); type("1320", starts); app.typeKey(.tab, modifierFlags: []); sleep(1); reads("tab"); shot("e-2-tab")
        app.typeKey(.tab, modifierFlags: []); sleep(1); reads("tab twice"); app.buttons["Save"].firstMatch.click(); moved("tab twice, saved", "13:20", "14:20")
        fresh(); type("1320", starts); app.typeKey(.tab, modifierFlags: []); app.typeText("1500"); reads("both typed"); app.buttons["Save"].firstMatch.click(); moved("both typed", "13:20", "15:00")
        fresh(); type("0610", ends); app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.29)).click(); moved("end typed, clicked away", "04:40", "06:10")
        fresh(); type("1320", starts); app.typeKey(.escape, modifierFlags: []); sleep(1); app.typeKey(.escape, modifierFlags: []); sleep(1); reads("esc")
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Early flight, 13:20–14:20'")).count, 0)
        // The outline of an event that another one lies on.
        launch(tasks: false, ["-state", "details"]); sleep(3)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.41, dy: 0.24)).click(); sleep(2); shot("e-3-outline")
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
