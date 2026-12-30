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
        film("f-close", 18, tasks: true, ["-slow", "YES", "-film", "tasks"])
        film("f-open", 18, tasks: false, ["-slow", "YES", "-film", "tasks"])
        film("f-side", 14, tasks: true, ["-slow", "YES", "-film", "sidebar"])
        film("f-back", 18, tasks: true, ["-slow", "YES", "-film", "back"])
        film("f-flurry", 34, tasks: true, ["-film", "flurry"])
        film("f-present", 26, tasks: true, ["-film", "present"])
        launch(tasks: true, ["-film", "days"]); usleep(6_000_000)
        for i in 0..<110 { shot(String(format: "f-days-%02d", i)) }
        launch(tasks: false, side: false, ["-film", "peek"]); usleep(9_000_000); shot("f-peek")
    }
    func test3Craft() {
        launch(tasks: true, ["-fakeGoogle", "YES"]); sleep(3); shot("k-craft")
    }
    func test2Sizes() {
        for wide in [560, 725, 1000] {
            for state in ["week", "details", "day", "month"] { for tasks in [false, true] where !(tasks && state == "details") {
                launch(tasks: tasks, ["-wide", "\(wide)", "-state", state]); sleep(3); shot("n-\(wide)-\(state)-\(tasks ? "tasks" : "bare")")
            } }
        }
        launch(tasks: true, ["-wide", "740", "-panelWidth", "<real>480</real>"]); sleep(3); shot("n-740-widepanel")
        launch(tasks: false, side: false, ["-wide", "560"]); sleep(3); shot("n-560-noside")
        launch(tasks: false, ["-wide", "1000", "-state", "present"]); sleep(4); shot("n-1000-present")
        launch(tasks: false, ["-wide", "560", "-state", "present"]); sleep(4); shot("n-560-present")
        // As few days as it goes.
        launch(tasks: false, ["-wide", "520"]); sleep(3); shot("n-520-week")
        launch(tasks: true, ["-wide", "722", "-panelWidth", "<real>480</real>"]); sleep(3); shot("n-722-widepanel")
    }
}
