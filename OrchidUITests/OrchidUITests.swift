import XCTest

/// The checker's tests. Not for merging.
final class OrchidUITests: XCTestCase {
    private var app: XCUIApplication!
    private var window: XCUIElement { app.windows.firstMatch }
    override func setUp() { continueAfterFailure = true }
    private func launch(_ tasks: Bool) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-busy", "YES", "-slow", "YES", "-tasks", tasks ? "YES" : "NO", "-sidebar", "YES", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 20)); sleep(2)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).scroll(byDeltaX: 0, deltaY: 700); sleep(1)
    }
    private func shot(_ name: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orchid-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }
    private func film(_ name: String, _ key: String, _ m: XCUIElement.KeyModifierFlags = []) {
        shot(name + "-0"); app.typeKey(key, modifierFlags: m)
        for i in 1...4 { shot(name + "-\(i)"); usleep(700_000) }
        sleep(8); shot(name + "-end")
    }
    func test1Tasks() { launch(true); film("e1-close", "s"); film("e2-open", "s") }
    func test2Sidebar() { launch(false); film("e3-side", "s", .command); film("e4-side", "s", .command) }
}
