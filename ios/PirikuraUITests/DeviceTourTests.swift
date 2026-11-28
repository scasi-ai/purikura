import XCTest

/// Device-only tour of the installed (TestFlight) Pirikura build, from first run through every tab and the editor.
/// Runs only when PIRIKURA_DEVICE_TOUR is set. It never reinstalls the app and keeps a screenshot of each step.
final class DeviceTourTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.mediaglyphics.pirikura")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func testTourInstalledBuild() throws {
        guard ProcessInfo.processInfo.environment["PIRIKURA_DEVICE_TOUR"] != nil else {
            throw XCTSkip("Set PIRIKURA_DEVICE_TOUR to tour the installed Pirikura build on a device.")
        }
        continueAfterFailure = true
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-PirikuraLegacyShell", "YES"]
        app.terminate()
        app.launch()
        shot("01 Launch")

        let start = app.buttons["Get started"]
        if start.waitForExistence(timeout: 6) {
            shot("02 Welcome")
            start.tap()
        }
        let name = app.textFields["Name friends see"]
        if name.waitForExistence(timeout: 6) {
            name.tap()
            name.typeText("Pirikura QA")
            let handle = app.textFields["unique.name"]
            if handle.exists {
                handle.tap()
                handle.typeText("pirikuraqa\(Int.random(in: 100...999))")
            }
            let next = app.buttons["Next"]
            let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: next)
            wait(for: [ready], timeout: 20)
            shot("03 Profile")
            next.tap()
            let done = app.buttons["Done"]
            XCTAssertTrue(done.waitForExistence(timeout: 20), "Recovery step did not appear")
            shot("04 Recovery code")
            done.tap()
        }

        let solo = app.buttons["Shoot solo"]
        XCTAssertTrue(solo.waitForExistence(timeout: 15), "Booth home did not appear")
        shot("05 Booth")
        for (index, tabName) in ["Album", "Studio", "Together", "Search"].enumerated() {
            let button = tab(tabName)
            guard button.waitForExistence(timeout: 6) else { XCTFail("No \(tabName) tab"); continue }
            button.tap()
            sleep(1)
            shot(String(format: "%02d %@", 6 + index, tabName))
        }
        tab("Booth").tap()

        XCTAssertTrue(solo.waitForExistence(timeout: 8))
        solo.tap()
        let shoot = app.buttons["Start shooting"]
        if shoot.waitForExistence(timeout: 6) {
            shot("10 Shoot setup")
            shoot.tap()
        }
        allowSystemPrompt()
        sleep(2)
        shot("11 Camera")
        let edit = app.buttons["Edit strip"]
        if edit.waitForExistence(timeout: 10) {
            allowSystemPrompt()
            edit.tap()
            sleep(1)
            shot("12 Editor")
            let agent = app.buttons["Ask Pirikura"]
            for _ in 0..<4 where !agent.isHittable { app.swipeUp() }
            if agent.isHittable {
                agent.tap()
                sleep(1)
                shot("13 Editing agent")
            }
        } else {
            XCTFail("Editor was not reachable from the camera")
        }
        shot("14 End")
    }

    private func allowSystemPrompt() {
        for label in ["Allow", "Allow While Using App", "OK"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 2) { button.tap() }
        }
    }

    private func tab(_ name: String) -> XCUIElement {
        let bar = app.tabBars.buttons[name]
        return bar.exists ? bar : app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
