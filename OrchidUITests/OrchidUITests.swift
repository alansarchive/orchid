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

    func test1TodayFromOpenDay() {
        launch(); key("t"); shot("c1-week-before"); key(" "); shot("c1-day-open"); key("t"); sleep(1); shot("c1-after-T")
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
    func test4Looks() {
        launch(); key("t"); shot("d1-week3")
        let edge = app.descendants(matching: .any)["Resize the panel"].firstMatch
        if edge.exists { edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).hover(); usleep(500_000); shot("d2-edge") }
        at(0.037, 0.80).hover(); usleep(500_000); shot("d3-side-hover")
        key("s"); shot("d4-week7")
        at(0.5, 0.4).hover(); at(0.5, 0.4).scroll(byDeltaX: -150, deltaY: 0); shot("d5-swiping"); sleep(1); shot("d6-settled")
        at(0.998, 0.5).hover(); usleep(500_000); shot("d7-right-edge")
        key("t"); key(" "); shot("d8-day"); key("t"); key("m"); shot("d9-month")
    }
    func test7SmallWindowAndHelp() {
        launch(); key("?"); shot("c7-help"); app.typeKey(.escape, modifierFlags: []); sleep(1)
        let corner = at(1, 1).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: at(0.45, 0.9)); sleep(2); shot("c7-small")
        key("s"); shot("c7-small-no-tasks")
    }
}
