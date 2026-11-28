import XCTest

/// Two-phone Shoot Together, run on two real devices at once by mac/twophone.command: the host test prints the join
/// code, the Mac passes it to the guest test (TEST_RUNNER_PIRIKURA_JOIN_CODE), and both go through the whole booth.
final class ShootTogetherJourneyTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.mediaglyphics.pirikura")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var step = 0

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["PIRIKURA_TWO_PHONES"] != nil else {
            throw XCTSkip("Run through mac/twophone.command with two phones.")
        }
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.terminate()
        app.launch()
        allowSystemPrompt()
        XCTAssertTrue(app.buttons["home.solo"].waitForExistence(timeout: 30), "Home did not appear")
    }

    func testHost() throws {
        app.buttons["home.together"].tap()
        app.buttons["Start a booth"].firstMatch.tap()
        let live = app.descendants(matching: .any)["start.live"]
        XCTAssertTrue(live.waitForExistence(timeout: 8), "Start a booth sheet did not open")
        live.tap()
        answerMicrophone()
        XCTAssertTrue(app.staticTexts["Join code"].waitForExistence(timeout: 30), "No join code")
        // The lobby exposes the exact code as the accessibility value of lobby.code.
        let code = app.descendants(matching: .any)["lobby.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10), "Join code not found")
        let value = (code.value as? String ?? code.label).replacingOccurrences(of: " ", with: "")
        // The Mac reads this line from the test output and starts the guest.
        print("PIRIKURA_JOIN_CODE=\(value)")
        // Let nearby friends find the booth too, so the pre-prompt never sits over the lobby.
        let allowNearby = app.buttons["Allow"].firstMatch
        if allowNearby.waitForExistence(timeout: 3) { allowNearby.tap(); allowSystemPrompt() }
        shot("Host lobby")
        let start = app.buttons["lobby.start"]
        let ready = NSPredicate(format: "isEnabled == true")
        wait(for: [expectation(for: ready, evaluatedWith: start)], timeout: 240)
        shot("Friend joined")
        start.tap()
        boothToTheEnd(role: "Host")
    }

    func testGuest() throws {
        let code = try XCTUnwrap(ProcessInfo.processInfo.environment["PIRIKURA_JOIN_CODE"], "No join code from the host")
        app.buttons["home.together"].tap()
        app.buttons["Join a booth"].firstMatch.tap()
        let field = app.textFields["join.code"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(code)
        app.buttons["Join"].firstMatch.tap()
        let imIn = app.buttons["join.imIn"]
        XCTAssertTrue(imIn.waitForExistence(timeout: 8), "No I'm in step")
        shot("Your name")
        imIn.tap()
        answerMicrophone()
        shot("Guest lobby")
        // If the code is refused, record exactly what was tried, for the diagnosis.
        let tried = app.descendants(matching: .any)["join.triedCode"]
        if tried.waitForExistence(timeout: 8) { shot("Code refused"); XCTFail("Join refused: \(tried.label)") }
        boothToTheEnd(role: "Guest")
    }

    /// Shoot, rakugaki, sheet and reveal, the same on both phones.
    private func boothToTheEnd(role: String) {
        XCTAssertTrue(app.buttons["rakugaki.finish"].waitForExistence(timeout: 240), "\(role): rakugaki did not open after the shoot")
        shot("\(role) rakugaki")
        let canvas = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Shot 1 canvas'")).firstMatch
        if canvas.waitForExistence(timeout: 5) {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: role == "Host" ? 0.2 : 0.6, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: role == "Host" ? 0.4 : 0.8, dy: 0.7)))
        }
        sleep(3)
        shot("\(role) rakugaki shared")
        app.buttons["rakugaki.finish"].tap()
        XCTAssertTrue(app.buttons["sheets.done"].waitForExistence(timeout: 60), "\(role): sheet chooser did not open")
        shot("\(role) choose sheet")
        app.buttons["sheets.done"].tap()
        XCTAssertTrue(app.buttons["reveal.save"].waitForExistence(timeout: 60), "\(role): reveal did not show")
        shot("\(role) reveal")
    }

    private func answerMicrophone() {
        let micOn = app.buttons["mic.turnOn"]
        if micOn.waitForExistence(timeout: 8) { micOn.tap() }
        allowSystemPrompt()
    }

    private func allowSystemPrompt() {
        for label in ["Allow", "Allow While Using App", "OK"] {
            let button = springboard.buttons.matching(identifier: label).firstMatch
            if button.waitForExistence(timeout: 2) { button.tap() }
        }
    }

    private func shot(_ name: String) {
        step += 1
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = String(format: "ShootTogether %02d %@", step, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
