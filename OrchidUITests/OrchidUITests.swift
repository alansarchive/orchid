import XCTest

/// The checker's tests: each one tries a difference from the planner that was found by reading the code. Not for merging.
final class OrchidUITests: XCTestCase {
    private var app: XCUIApplication!
    private var window: XCUIElement { app.windows.firstMatch }
    private func launch(_ more: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-tasks", "YES", "-sidebar", "YES", "-ApplePersistenceIgnoreState", "YES"] + more
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 20)); sleep(2)
    }
    override func setUp() { continueAfterFailure = true }
    private func shot(_ name: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orchid-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }
    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    private func key(_ k: String) { app.typeKey(k, modifierFlags: []); sleep(1) }
    private func block(_ s: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", s)).firstMatch }

    func test1Views() {
        shot("1-week")
        app.typeKey("m", modifierFlags: []); sleep(1); shot("2-month")
        app.typeKey("]", modifierFlags: []); sleep(1); shot("2-next-month"); app.typeKey("[", modifierFlags: []); sleep(1)
        app.typeKey("w", modifierFlags: []); sleep(1)
        app.typeKey(" ", modifierFlags: []); usleep(120_000); shot("3-day-opening"); sleep(1); shot("3-day")
        XCTAssertTrue(app.buttons["Back to the week"].exists)
        app.typeKey(.escape, modifierFlags: []); sleep(1)
        app.typeKey("s", modifierFlags: []); app.typeKey("s", modifierFlags: .command); sleep(1); shot("4-only-calendar")
    }
    func test2TodayFromMonth() {
        launch(); key("m"); key("t"); shot("c2-after-T")
    }
    func test3PullShutLosesDraft() {
        launch(); key("t")
        at(0.45, 0.88).press(forDuration: 0.1, thenDragTo: at(0.45, 0.95)); sleep(1)
        app.typeText("Keep me"); sleep(1); shot("c3-typed")
        let edge = app.descendants(matching: .any)["Resize the panel"].firstMatch
        XCTAssertTrue(edge.exists)
        let grab = edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        grab.press(forDuration: 0.1, thenDragTo: grab.withOffset(CGVector(dx: 330, dy: 0))); sleep(2)
        shot("c3-pulled-shut")
        XCTAssertTrue(block("Keep me").exists, "CHECK pulling the panel shut keeps the typed event")
    }

    func test6Playful() {
        at(0.45, 0.50).scroll(byDeltaX: -40, deltaY: 0); shot("19-swiping"); sleep(2); shot("20-settled")
        app.typeKey("t", modifierFlags: []); sleep(1)
        at(0.278, 0.445).hover(); usleep(400_000); shot("21-owl")
        app.typeKey("s", modifierFlags: []); sleep(1)
        at(0.996, 0.5).hover(); usleep(500_000); shot("22-right-edge")
        at(0.996, 0.5).click(); sleep(1); shot("23-week-panel")
        at(0.037, 0.76).hover(); usleep(400_000); shot("24-tip")
    }
    func test7SmallWindowAndHelp() {
        launch(); key("?"); shot("c7-help"); app.typeKey(.escape, modifierFlags: []); sleep(1)
        let corner = at(1, 1).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: at(0.45, 0.9)); sleep(2); shot("c7-small")
        key("s"); shot("c7-small-no-tasks")
    }
}
