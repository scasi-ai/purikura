import XCTest

/// Launches the spike app on a phone, lets the suite run, and attaches its numbers and a screenshot.
final class SpikeRunTests: XCTestCase {
    func testRunSuite() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Camera") { alert in
            for label in ["Allow", "OK", "許可"] where alert.buttons[label].firstMatch.exists {
                alert.buttons[label].firstMatch.tap(); return true
            }
            return false
        }
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        app.tap()

        let results = app.staticTexts["spike.results"]
        XCTAssertTrue(results.waitForExistence(timeout: 20))
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline, !(results.label.hasSuffix("done")) { sleep(2) }
        let text = results.label
        let attachment = XCTAttachment(string: text)
        attachment.name = "Spike results"
        attachment.lifetime = .keepAlways
        add(attachment)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Spike screen"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(text.hasSuffix("done"), "Suite did not finish: \(text)")
    }
}
