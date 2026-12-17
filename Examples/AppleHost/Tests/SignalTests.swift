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

extension SignalTests {
    func testNativeSurface() throws { try exerciseSurface(half: false) }
    func testHalfSurface() throws { try exerciseSurface(half: true) }

    private func exerciseSurface(half: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = half ? ["--surface-test", "--half"] : ["--surface-test"]
        app.launch()
        let surface = app.descendants(matching: .any)["surface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 20))
        let screenshot = try XCTUnwrap(app.screenshot().image.cgImage)
        let scale = CGFloat(screenshot.width) / app.frame.width * (half ? 0.5 : 1)
        let pixels = app.staticTexts["pixels"]
        let contacts = app.staticTexts["contact"]
        for size in [CGSize(width: 240, height: 280), CGSize(width: 180, height: 200)] {
            if size.width == 180 { app.buttons["Resize"].tap() }
            let expected = "\(Int(size.width * scale))x\(Int(size.height * scale))"
            XCTAssertTrue(pixels.wait(for: \.label, toEqual: expected, timeout: 10), "Got \(pixels.label), want \(expected)")
            XCTAssertEqual(surface.frame.size, size)
            let center = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.tap()
            let x = size.width * scale
            let y = size.height * scale
            let tap = "\(Int(x / 2)),\(Int(y / 2))"
            XCTAssertTrue(contacts.wait(for: \.label, toEqual: "\(tap) 0,0 \(tap)", timeout: 5), contacts.label)
            let near = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1))
            let far = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9))
            near.press(forDuration: 0.1, thenDragTo: far)
            let values = contacts.label.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            XCTAssertEqual(values.count, 6, contacts.label)
            XCTAssertEqual(values[0], x * 0.1, accuracy: 2)
            XCTAssertEqual(values[1], y * 0.1, accuracy: 2)
            // The last move may precede the lift by a few frames.
            XCTAssertGreaterThan(values[2], x * 0.6)
            XCTAssertGreaterThan(values[3], y * 0.6)
            XCTAssertEqual(values[4], x * 0.9, accuracy: 2)
            XCTAssertEqual(values[5], y * 0.9, accuracy: 2)
        }
        let frames = app.staticTexts["frames"]
        app.buttons["Pause"].tap()
        let paused = try XCTUnwrap(Int(frames.label))
        XCTAssertGreaterThan(paused, 0)
        app.buttons["Read"].tap()
        XCTAssertEqual(Int(frames.label), paused)
        app.buttons["Resume"].tap()
        app.buttons["Read"].tap()
        XCTAssertGreaterThan(try XCTUnwrap(Int(frames.label)), paused)
    }
}
