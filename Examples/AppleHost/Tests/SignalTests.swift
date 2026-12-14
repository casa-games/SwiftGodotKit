import XCTest

@MainActor
final class SignalTests: XCTestCase {
    func testTouchAndResetAfterResume() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let status = app.staticTexts["status"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Signal 0", timeout: 15))
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Godot scene in SwiftUI"
        preview.lifetime = .keepAlways
        add(preview)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.tap()
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Signal 1", timeout: 5))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        // Foregrounding the app can finish before the engine has drawn.
        let resumed = NSPredicate(format: "value == %@", "Resumed")
        let frame = XCTNSPredicateExpectation(predicate: resumed, object: status)
        wait(for: [frame], timeout: 10)
        XCTAssertEqual(status.label, "Signal 1")
        center.tap()
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Signal 2", timeout: 5))
        app.buttons["Reset"].tap()
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Signal 0", timeout: 5))
    }

    func testMissingPack() {
        let app = XCUIApplication()
        app.launchArguments = ["--missing-pack"]
        app.launch()
        XCTAssertTrue(app.staticTexts["status"].wait(for: \.label, toEqual: "Startup failed", timeout: 12))
    }
}
