import XCTest

/// Device-only journeys against the installed (TestFlight) Pirikura build. Each journey uses the real camera,
/// Photos and system sheets, checks the outcome rather than just the screen, and keeps a screenshot per step.
/// Runs only when PIRIKURA_DEVICE_TOUR is set. It never reinstalls the app.
final class DeviceJourneyTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.mediaglyphics.pirikura")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var step = 0

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["PIRIKURA_DEVICE_TOUR"] != nil else {
            throw XCTSkip("Set PIRIKURA_DEVICE_TOUR to run journeys on a device.")
        }
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-PirikuraLegacyShell", "YES"]
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Shoot solo"].waitForExistence(timeout: 15), "Booth home did not appear")
    }

    /// Hold the phone upright and look at it: one camera screenshot with no simulated rotation.
    func testCameraAsHeld() throws {
        guard ProcessInfo.processInfo.environment["PIRIKURA_CAMERA_AS_HELD"] != nil else { throw XCTSkip("Manual check.") }
        app.buttons["Shoot solo"].tap()
        tapIfPresent(app.buttons["Start shooting"], timeout: 6)
        tapIfPresent(app.buttons["Continue"], timeout: 4)
        allowSystemPrompt()
        sleep(8)
        shot("Camera as held")
        let diagnostics = app.staticTexts["camera.diagnostics"]
        if diagnostics.waitForExistence(timeout: 3) { print("CAMERA-DIAGNOSTICS " + diagnostics.label) }
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// The camera preview follows the app window: upright in portrait, and it turns with the UI in landscape.
    func testCameraFollowsTheInterfaceOrientation() throws {
        XCUIDevice.shared.orientation = .portrait
        app.buttons["Shoot solo"].tap()
        tapIfPresent(app.buttons["Start shooting"], timeout: 6)
        tapIfPresent(app.buttons["Continue"], timeout: 4)
        allowSystemPrompt()
        let burst = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Four shots'")).firstMatch
        XCTAssertTrue(burst.waitForExistence(timeout: 15))
        sleep(2)
        shot("Camera portrait")
        let diagnostics = app.staticTexts["camera.diagnostics"]
        if diagnostics.waitForExistence(timeout: 3) {
            let note = XCTAttachment(string: diagnostics.label)
            note.name = "Camera diagnostics"
            note.lifetime = .keepAlways
            add(note)
            print("CAMERA-DIAGNOSTICS " + diagnostics.label)
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        shot("Camera landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        shot("Camera portrait again")
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// Shoot four real frames, caption them with the agent, save to Photos, open print and share, find it in the album.
    func testSoloShootEditSaveAndAlbum() throws {
        app.buttons["Shoot solo"].tap()
        tapIfPresent(app.buttons["Start shooting"], timeout: 6)
        tapIfPresent(app.buttons["Continue"], timeout: 6)
        allowSystemPrompt()
        let burst = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Four shots'")).firstMatch
        XCTAssertTrue(burst.waitForExistence(timeout: 15), "Timed four-shot button missing")
        waitEnabled(burst, 15, "Camera never became ready")
        shot("Camera ready")
        burst.tap()
        // Watch the burst: a screenshot every 5 seconds until the "Your four" review appears.
        let review = app.staticTexts["Your four"]
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, !review.exists {
            sleep(5)
            shot("Capturing")
        }
        XCTAssertTrue(review.waitForExistence(timeout: 5), "Capture did not finish with the four-shot review")
        shot("Your four")
        let edit = app.buttons.matching(NSPredicate(format: "label == 'Edit strip' AND isEnabled == true")).allElementsBoundByIndex
            .first { $0.isHittable }
        XCTAssertNotNil(edit, "No tappable Edit strip after capture")
        edit?.tap()
        let agent = app.buttons["Ask Pirikura"]
        XCTAssertTrue(agent.waitForExistence(timeout: 10), "Editor did not open")
        shot("Editor with four shots")
        reveal(agent)
        agent.tap()
        let input = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields["Editing request"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("Add caption \"Pirikura device journey\"")
        app.buttons["Review"].tap()
        let apply = app.buttons["Apply changes"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "Agent produced no proposal")
        reveal(apply)
        apply.tap()
        XCTAssertTrue(app.staticTexts["Changes applied."].waitForExistence(timeout: 10), "Agent change not applied")
        app.buttons["Done"].firstMatch.tap()
        shot("Captioned strip")

        let output = app.buttons["Save and share"]
        XCTAssertTrue(output.waitForExistence(timeout: 8), "No Save and share button")
        output.tap()
        XCTAssertTrue(app.navigationBars["Your strip"].waitForExistence(timeout: 10), "Result screen missing")
        shot("Result")
        let download = app.buttons["Download to Photos"]
        XCTAssertTrue(download.waitForExistence(timeout: 8))
        download.tap()
        allowSystemPrompt()
        let saved = app.buttons["Saved to Photos"]
        let ok = saved.waitForExistence(timeout: 20)
        shot("After saving to Photos")
        XCTAssertTrue(ok, "Saving to Photos did not report success")

        app.buttons["Print"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS[c] 'Print'")).firstMatch.waitForExistence(timeout: 8)
                      || app.images["Print preview"].waitForExistence(timeout: 2), "Print preview missing")
        shot("Print preview")
        app.navigationBars.buttons["Done"].firstMatch.tap()

        app.buttons["Share to apps"].tap()
        XCTAssertTrue(app.staticTexts["Instagram"].waitForExistence(timeout: 8) || app.buttons["Instagram"].exists,
                      "Share destinations missing")
        shot("Share destinations")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        sleep(1)
        app.navigationBars["Your strip"].buttons["Done"].tap()

        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists { back.tap() }
        sleep(1)
        if !tab("Album").isHittable, app.navigationBars.buttons.element(boundBy: 0).exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        tab("Album").tap()
        XCTAssertFalse(app.staticTexts["No strips yet"].waitForExistence(timeout: 3), "Album is still empty after a shoot")
        shot("Album after shoot")
    }

    /// Real photos through native filters, every layout and an emoji sticker, checked on the rendered pixels.
    func testFiltersStickersAndLayoutsOnRealPhotos() throws {
        shootFourAndEdit()
        let preview = app.images["Strip preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        sleep(2)
        let colorful = PixelProbe.saturation(PixelProbe.sample(preview))
        shot("Editor before filters")
        let filters = app.buttons["editor.allFilters"]
        reveal(filters)
        filters.tap()
        let noir = app.buttons["filter.photos.noir"]
        XCTAssertTrue(noir.waitForExistence(timeout: 8), "Filter picker did not open")
        noir.tap()
        sleep(1)
        shot("Filter picker")
        app.buttons["filters.done"].tap()
        sleep(2)
        let gray = PixelProbe.saturation(PixelProbe.sample(preview))
        XCTAssertLessThan(gray, max(0.02, colorful * 0.6), "Noir did not reach the strip (saturation \(colorful) -> \(gray))")
        shot("Strip with Noir")
        for layout in ["2 × 2 grid", "Postcard", "Four-shot strip"] {
            let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Layout'")).firstMatch
            reveal(picker)
            picker.tap()
            let option = app.buttons[layout]
            XCTAssertTrue(option.waitForExistence(timeout: 5), "No \(layout) option")
            option.tap()
            sleep(2)
            shot("Layout \(layout)")
        }
        let plain = PixelProbe.sample(preview)
        app.buttons["Stickers"].firstMatch.tap()
        let stickers = app.buttons["editor.emojiStickers"]
        reveal(stickers)
        stickers.tap()
        let field = app.textViews["stickers.emojiField"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Sticker studio did not open")
        field.tap()
        field.typeText("🦄")
        XCTAssertTrue(app.staticTexts["stickers.addedCount"].waitForExistence(timeout: 5), "The emoji was not added")
        shot("Sticker studio")
        app.buttons["stickers.done"].tap()
        sleep(2)
        XCTAssertGreaterThan(PixelProbe.difference(plain, PixelProbe.sample(preview)), 0.003, "The sticker did not change the strip")
        shot("Strip with sticker")
    }

    /// Object Capture opens on a LiDAR iPhone and reaches "Find the object". Walking around a real object
    /// and the on-device reconstruction need a person, so they are checked by hand.
    func testObjectCaptureStarts() throws {
        shootFourAndEdit(shoot: false)
        app.buttons["Stickers"].firstMatch.tap()
        let model3d = app.buttons.matching(NSPredicate(format: "label CONTAINS '3D model'")).firstMatch
        reveal(model3d)
        model3d.tap()
        let scan = app.buttons["studio.capture3d"]
        XCTAssertTrue(scan.waitForExistence(timeout: 8), "No 3D scan button (Object Capture unsupported?)")
        scan.tap()
        let start = app.buttons["capture3d.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        allowSystemPrompt()
        let find = app.buttons["capture3d.continue"]
        XCTAssertTrue(find.waitForExistence(timeout: 30), "Object Capture did not become ready")
        shot("Object Capture ready")
        app.buttons["Cancel"].firstMatch.tap()
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() }
    }

    private func shootFourAndEdit(shoot: Bool = true) {
        app.buttons["Shoot solo"].tap()
        tapIfPresent(app.buttons["Start shooting"], timeout: 6)
        tapIfPresent(app.buttons["Continue"], timeout: 6)
        allowSystemPrompt()
        if shoot {
            let burst = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Four shots'")).firstMatch
            XCTAssertTrue(burst.waitForExistence(timeout: 15), "Timed four-shot button missing")
            waitEnabled(burst, 15, "Camera never became ready")
            burst.tap()
            XCTAssertTrue(app.staticTexts["Your four"].waitForExistence(timeout: 90), "Capture did not finish")
        }
        let edit = app.buttons.matching(NSPredicate(format: "label == 'Edit strip' AND isEnabled == true")).allElementsBoundByIndex
            .first { $0.isHittable }
        XCTAssertNotNil(edit, "No tappable Edit strip")
        edit?.tap()
        XCTAssertTrue(app.buttons["Ask Pirikura"].waitForExistence(timeout: 10), "Editor did not open")
    }

    /// Changing the countdown in Settings changes the camera's timed button.
    func testSettingsCountdownReachesCamera() throws {
        // Whatever happens, leave the tester's timer at the default 3 seconds.
        addTeardownBlock { [self] in
            app.terminate()
            app.launch()
            let more = app.buttons.matching(NSPredicate(format: "label ==[c] 'More'")).firstMatch
            guard more.waitForExistence(timeout: 10) else { return }
            more.tap()
            tapIfPresent(app.buttons["Settings"].firstMatch, timeout: 3)
            guard app.navigationBars["Settings"].waitForExistence(timeout: 8) else { return }
            chooseCountdown("3 s")
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Timer' AND label CONTAINS '3'")).firstMatch.waitForExistence(timeout: 3),
                          "Timer was not restored to 3 s")
            app.navigationBars["Settings"].buttons["Done"].tap()
        }
        let more = app.buttons.matching(NSPredicate(format: "label ==[c] 'More'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 6), "No settings entry on Booth")
        more.tap()
        shot("More menu")
        let settings = app.buttons["Settings"].firstMatch
        tapIfPresent(settings, timeout: 3)
        let opened = app.navigationBars["Settings"].waitForExistence(timeout: 8)
        shot("After choosing Settings")
        XCTAssertTrue(opened, "Settings did not open")
        shot("Settings")
        chooseCountdown("5 s")
        shot("Countdown set to 5 s")
        app.navigationBars["Settings"].buttons["Done"].tap()

        app.buttons["Shoot solo"].tap()
        tapIfPresent(app.buttons["Start shooting"], timeout: 6)
        tapIfPresent(app.buttons["Continue"], timeout: 4)
        allowSystemPrompt()
        let burst = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Four shots'")).firstMatch
        XCTAssertTrue(burst.waitForExistence(timeout: 10))
        shot("Camera after countdown change")
        XCTAssertTrue(burst.label.contains("5"), "Camera still shows \(burst.label)")

        // The teardown block puts the countdown back to 3 seconds.
    }

    /// Each Studio maker opens its capture flow and can be closed again.
    func testStudioMakersOpen() throws {
        tab("Studio").tap()
        for maker in ["Sticker from a photo", "Prop from a real object", "Backdrop"] {
            let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", maker)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), "\(maker) missing")
            button.tap()
            allowSystemPrompt()
            sleep(2)
            shot("Studio \(maker)")
            let close = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Done', 'Close'}")).firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 8), "\(maker) could not be closed")
            close.tap()
            // A notification banner can swallow the tap; make sure the sheet really closed.
            if close.waitForExistence(timeout: 2), close.isHittable { close.tap() }
            sleep(1)
        }
    }

    /// Close whatever room is open on the current draft (cleanup after an interrupted room journey).
    func testCloseOpenRoom() throws {
        guard ProcessInfo.processInfo.environment["PIRIKURA_CLOSE_ROOM"] != nil else { throw XCTSkip("Cleanup only.") }
        let last = app.buttons["home.lastStrip"]
        XCTAssertTrue(last.waitForExistence(timeout: 8))
        last.tap()
        let room = app.buttons["Private room"]
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let close = app.buttons["room.close"]
        for _ in 0..<8 where !(close.exists && close.isHittable) { app.swipeUp() }
        close.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Close room", "room.close")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()
        XCTAssertTrue(app.buttons["Start private room"].waitForExistence(timeout: 15), "Room did not close")
        shot("Leftover room closed")
    }

    /// The unique name is claimed on the release service, then a circle is created, invited to and closed.
    func testNameClaimAndCircle() throws {
        tab("Together").tap()
        let newCircle = app.buttons["New circle"]
        for _ in 0..<4 where !newCircle.exists { app.swipeUp() }
        let claimed = newCircle.waitForExistence(timeout: 25)
        shot("Circles section")
        XCTAssertTrue(claimed, "Unique name was not claimed on the release service (circles still ask for a name)")
        guard claimed else { return }
        let qaCircles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pirikura QA circle'"))
        // Close circles left behind by an interrupted earlier run.
        for _ in 0..<3 where qaCircles.count > 0 { closeCircle(qaCircles.firstMatch) }
        let before = qaCircles.count
        newCircle.tap()
        let field = app.textFields["Circle name"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("Pirikura QA circle")
        app.buttons["Create"].firstMatch.tap()
        let circle = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pirikura QA circle'")).firstMatch
        XCTAssertTrue(circle.waitForExistence(timeout: 20), "Circle was not created")
        shot("Circle created")
        XCTAssertEqual(qaCircles.count, before + 1)
        circle.tap()
        let more = app.navigationBars.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "Circle feed did not open")
        shot("Circle feed")
        more.tap()
        app.buttons["Invite to circle"].tap()
        XCTAssertTrue(app.navigationBars["Invite to circle"].waitForExistence(timeout: 15), "No invite code")
        shot("Circle invite code")
        app.navigationBars["Invite to circle"].buttons["Done"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        closeCircle(circle)
        XCTAssertEqual(qaCircles.count, before, "Circle is still listed after closing it")
        shot("Circle closed")
    }

    /// Opens a circle from the Together list and closes it as its owner.
    private func closeCircle(_ row: XCUIElement) {
        guard row.waitForExistence(timeout: 5) else { return }
        row.tap()
        let more = app.navigationBars.buttons["More"].firstMatch
        guard more.waitForExistence(timeout: 10) else { return }
        more.tap()
        app.buttons["Close circle"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label == 'Close circle'")).allElementsBoundByIndex.last?.tap()
        sleep(3)
        if app.navigationBars.buttons.element(boundBy: 0).exists, !app.navigationBars["Together"].exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        sleep(1)
    }

    /// Start a private room against the release service, show the invite QR, then close the room.
    func testStartRoomReachesService() throws {
        tab("Together").tap()
        let start = app.buttons["Start a room"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        tapIfPresent(app.buttons["Start shooting"], timeout: 6)
        tapIfPresent(app.buttons["Continue"], timeout: 4)
        allowSystemPrompt()
        let edit = app.buttons.matching(NSPredicate(format: "label == 'Edit strip' AND isEnabled == true")).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "Edit strip not available in Shoot together")
        edit.tap()
        let room = app.buttons["Private room"]
        XCTAssertTrue(room.waitForExistence(timeout: 10), "No Private room button in the editor")
        room.tap()
        let name = app.textFields["Display name"]
        if name.waitForExistence(timeout: 8) {
            name.tap()
            let existing = (name.value as? String) ?? ""
            name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
            name.typeText("Device journey")
        }
        shot("Room setup")
        let begin = app.buttons["Start private room"]
        XCTAssertTrue(begin.waitForExistence(timeout: 8), "No Start private room button")
        begin.tap()
        let invite = app.buttons["Invite friends"].firstMatch
        let started = invite.waitForExistence(timeout: 30)
        shot("Room result")
        XCTAssertTrue(started, "Room did not start against the release service")
        guard started else { return }
        invite.tap()
        let show = app.buttons["Show QR"]
        if show.waitForExistence(timeout: 15) { show.tap() }
        XCTAssertTrue(app.images["Show QR"].firstMatch.waitForExistence(timeout: 10), "Invite QR did not appear")
        shot("Invite QR")
        app.buttons["room.done"].tap()
        room.tap()
        let close = app.buttons["room.close"]
        for _ in 0..<8 where !(close.exists && close.isHittable) { app.swipeUp() }
        XCTAssertTrue(close.waitForExistence(timeout: 5), "Close room not found")
        close.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Close room", "room.close")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()
        XCTAssertTrue(app.buttons["Start private room"].waitForExistence(timeout: 15), "Room did not close")
        shot("Room closed")
    }

    // MARK: Helpers

    private func chooseCountdown(_ value: String) {
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Timer'")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "Countdown picker missing")
        picker.tap()
        let option = app.buttons[value].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "Countdown choice \(value) missing")
        option.tap()
    }

    private func allowSystemPrompt() {
        for label in ["Allow", "Allow While Using App", "Allow Full Access", "Allow Access to All Photos", "OK"] {
            let button = springboard.buttons.matching(identifier: label).firstMatch
            if button.waitForExistence(timeout: 2) { button.tap() }
        }
    }

    private func tapIfPresent(_ element: XCUIElement, timeout: TimeInterval) {
        if element.waitForExistence(timeout: timeout), element.isHittable { element.tap() }
    }

    private func waitEnabled(_ element: XCUIElement, _ timeout: TimeInterval, _ message: String) {
        let enabled = expectation(for: NSPredicate(format: "exists == true AND isEnabled == true"), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: timeout), .completed, message)
    }

    /// Scrolls until the element can be tapped and sits clear of the floating tab bar's overlay.
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        let bottom = app.windows.firstMatch.frame.maxY - 180
        for _ in 0..<4 where element.frame.maxY > bottom {
            // Drag on the tool panel near the bottom: the strip canvas above takes drags for its own gestures.
            let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -220)))
        }
    }

    private func tab(_ name: String) -> XCUIElement {
        let bar = app.tabBars.buttons[name]
        return bar.exists ? bar : app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    private func shot(_ name: String) {
        step += 1
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = String(format: "%@ %02d %@", String(describing: type(of: self)), step, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
