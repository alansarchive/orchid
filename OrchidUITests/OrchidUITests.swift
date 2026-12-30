import XCTest

/// The checker's tests. Not for merging.
final class OrchidUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = true }
    private func launch(_ more: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-busy", "YES", "-sidebar", "YES", "-ApplePersistenceIgnoreState", "YES"] + more
        app.launch()
    }
    private func shot(_ name: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orchid-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }
    /// Pictures twice a second while the app plays one slide, 30 times slower than usual.
    private func film(_ name: String, _ more: [String]) {
        launch(["-slow", "YES"] + more); let start = Date()
        while Date().timeIntervalSince(start) < 4 { usleep(100_000) }
        for i in 0..<26 { shot(String(format: "%@-%02d", name, i)); usleep(350_000) }
    }
    func test1Film() { film("f-close", ["-tasks", "YES", "-film", "tasks"]); film("f-side", ["-tasks", "NO", "-film", "sidebar"]); film("f-swipe", ["-tasks", "NO", "-film", "swipe"]) }
    func test2Narrow() {
        for wide in [560, 700, 725, 760, 820] {
            for (state, tasks) in [("week", "NO"), ("week", "YES"), ("details", "NO"), ("day", "YES"), ("month", "YES")] {
                launch(["-wide", "\(wide)", "-state", state, "-tasks", tasks]); sleep(3); shot("n-\(wide)-\(state)-\(tasks)")
            }
        }
        launch(["-wide", "740", "-state", "week", "-tasks", "YES", "-panelWidth", "480"]); sleep(3); shot("n-740-widepanel")
    }
}
