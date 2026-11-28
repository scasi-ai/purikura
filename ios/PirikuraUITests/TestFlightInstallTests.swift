import XCTest

/// Device-only helper: drives the TestFlight app to install the current Pirikura build.
/// Runs only when PIRIKURA_TESTFLIGHT_INSTALL is set, on a phone signed in as a Pirikura Internal QA tester.
final class TestFlightInstallTests: XCTestCase {
    func testInstallPirikuraFromTestFlight() throws {
        guard ProcessInfo.processInfo.environment["PIRIKURA_TESTFLIGHT_INSTALL"] != nil else {
            throw XCTSkip("Set PIRIKURA_TESTFLIGHT_INSTALL to install Pirikura through TestFlight on a device.")
        }
        let testFlight = XCUIApplication(bundleIdentifier: "com.apple.TestFlight")
        testFlight.launch()
        shot(testFlight, "TestFlight opened")

        let row = testFlight.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Pirikura'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "Pirikura is not listed in TestFlight")
        row.tap()
        shot(testFlight, "Pirikura in TestFlight")

        let action = NSPredicate(format: "label ==[c] 'Install' OR label ==[c] 'Update' OR label ==[c] 'Reinstall' OR label ==[c] 'Open'")
        let button = testFlight.buttons.matching(action).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 90), "No Install, Update or Open button for Pirikura")
        shot(testFlight, "Pirikura build page")
        if button.label.lowercased() != "open" {
            button.tap()
            for label in ["Install", "Continue", "Accept", "Next", "Start Testing"] {
                let confirm = testFlight.alerts.buttons[label]
                if confirm.waitForExistence(timeout: 3) { confirm.tap() }
            }
        }
        let open = testFlight.buttons.matching(NSPredicate(format: "label ==[c] 'Open'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 600), "TestFlight did not finish installing Pirikura")
        shot(testFlight, "Installed from TestFlight")
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
