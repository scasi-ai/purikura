import XCTest

final class BoothUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-PirikuraSkipProfileSetup", "YES", "-PirikuraLegacyShell", "YES"]
    }

    func testTabsReachEveryArea() throws {
        app.launch()
        XCTAssertTrue(app.buttons["Shoot solo"].waitForExistence(timeout: 10))
        for (name, title) in [("Album", "Private album"), ("Studio", "Studio"), ("Together", "Together"), ("Search", "Search")] {
            tab(name).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8), title)
            keepScreenshot("Tab \(name)")
        }
        tab("Booth").tap()
        XCTAssertTrue(app.buttons["Shoot solo"].waitForExistence(timeout: 8))
        keepScreenshot("Tab Booth")
    }

    /// A replacement phone enters a capsule ID and recovery code. An unknown pair gets the service's
    /// neutral `recovery_failed`, the sheet says so, and nothing is kept in a pending transfer.
    func testCapsuleRecoveryRejectsAnUnknownCode() throws {
        app.launch()
        tab("Together").tap()
        let recover = app.buttons["keepsakes.recoverCapsule"]
        XCTAssertTrue(app.navigationBars["Together"].waitForExistence(timeout: 8))
        reveal(recover)
        recover.tap()
        let id = app.textFields["keepsakes.recoverID"]
        XCTAssertTrue(id.waitForExistence(timeout: 8))
        id.tap()
        id.typeText("uitest-" + UUID().uuidString.lowercased())
        let code = app.textFields["keepsakes.recoverCode"].exists ? app.textFields["keepsakes.recoverCode"]
            : app.secureTextFields["keepsakes.recoverCode"]
        code.tap()
        code.typeText(String(repeating: "A", count: 43))
        app.buttons["keepsakes.recoverSubmit"].tap()
        let failed = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "That ID and code didn't work")).firstMatch
        XCTAssertTrue(failed.waitForExistence(timeout: 30))
        keepScreenshot("Capsule recovery rejected")
        app.buttons["Cancel"].tap()
    }

    /// Native filters, emoji stickers with a finish, and every layout, checked on the rendered pixels.
    func testFiltersStickersAndEveryLayout() throws {
        app.launchArguments += ["-PirikuraFixtureShots", "YES"]
        app.launch()
        openEditor()
        let preview = app.images["Strip preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        sleep(2)
        let before = PixelProbe.sample(preview)
        let colorful = PixelProbe.saturation(before)
        XCTAssertGreaterThan(colorful, 0.08, "The fixture frames should have color to remove")
        keepScreenshot("Editor before filters")

        // Noir from the native filter picker turns the frames gray.
        let filters = app.buttons["editor.allFilters"]
        reveal(filters)
        filters.tap()
        XCTAssertTrue(app.buttons["filters.group.photos"].waitForExistence(timeout: 8))
        let noir = app.buttons["filter.photos.noir"]
        XCTAssertTrue(noir.waitForExistence(timeout: 8))
        noir.tap()
        sleep(1)
        keepScreenshot("Filter picker with Noir")
        for group in ["classic", "comic", "distort"] {
            app.buttons["filters.group." + group].tap()
            sleep(1)
            keepScreenshot("Filter group \(group)")
        }
        app.buttons["filters.done"].tap()
        sleep(2)
        let gray = PixelProbe.saturation(PixelProbe.sample(preview))
        XCTAssertLessThan(gray, colorful * 0.3, "Noir did not reach the strip (saturation \(colorful) -> \(gray))")
        keepScreenshot("Strip with Noir")

        // Every layout keeps the filter.
        for layout in ["2 × 2 grid", "Postcard", "Four-shot strip"] {
            let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Layout'")).firstMatch
            reveal(picker)
            picker.tap()
            let option = app.buttons[layout].exists ? app.buttons[layout] : app.collectionViews.buttons[layout]
            XCTAssertTrue(option.waitForExistence(timeout: 5), "No \(layout) option")
            option.tap()
            sleep(2)
            app.swipeDown()
            let layoutSaturation = PixelProbe.saturation(PixelProbe.sample(preview))
            XCTAssertLessThan(layoutSaturation, colorful * 0.3, "\(layout) lost the filter (\(layoutSaturation))")
            keepScreenshot("Layout \(layout)")
        }

        // An emoji sticker with the Shiny finish lands on the strip.
        for _ in 0..<4 where preview.frame.minY < 60 { app.swipeDown() }
        let plain = PixelProbe.sample(preview)
        app.buttons["Stickers"].firstMatch.tap()
        let stickers = app.buttons["editor.emojiStickers"]
        reveal(stickers)
        stickers.tap()
        let field = app.textViews["stickers.emojiField"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        let shiny = app.buttons["Shiny"]
        if shiny.waitForExistence(timeout: 3) { shiny.tap() }
        field.tap()
        field.typeText("🦄")
        XCTAssertTrue(app.staticTexts["stickers.addedCount"].waitForExistence(timeout: 5), "The emoji was not added")
        keepScreenshot("Sticker studio")
        app.buttons["stickers.done"].tap()
        sleep(2)
        // Bring the strip back into view so the screenshot and the measurement show the sticker.
        for _ in 0..<4 where preview.frame.minY < 60 { app.swipeDown() }
        sleep(1)
        let decorated = PixelProbe.sample(preview)
        XCTAssertGreaterThan(PixelProbe.difference(plain, decorated), 0.004, "The sticker did not change the strip")
        keepScreenshot("Strip with a shiny unicorn")

        // A PencilKit drawing over the whole strip becomes a layer on top of the photos.
        let pencil = app.buttons["editor.pencil"]
        reveal(pencil)
        pencil.tap()
        let canvas = app.descendants(matching: .any)["pencil.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 8), "The PencilKit canvas did not open")
        let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25))
        from.press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.75)))
        let back = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.25))
        back.press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.75)))
        keepScreenshot("PencilKit canvas")
        app.buttons["drawing.add"].tap()
        sleep(2)
        for _ in 0..<4 where preview.frame.minY < 60 { app.swipeDown() }
        sleep(1)
        XCTAssertGreaterThan(PixelProbe.difference(decorated, PixelProbe.sample(preview)), 0.002, "The drawing did not reach the strip")
        keepScreenshot("Strip with a drawing")
    }

    /// The same new surfaces on the Metal panel used where Liquid Glass isn't available (debug switch).
    func testNewSurfacesOnTheMetalFallback() throws {
        app.launchArguments += ["-PirikuraFixtureShots", "YES", "-PirikuraForceMetal", "YES"]
        app.launch()
        openEditor()
        XCTAssertTrue(app.images["Strip preview"].waitForExistence(timeout: 10))
        keepScreenshot("Metal: editor")
        let filters = app.buttons["editor.allFilters"]
        reveal(filters)
        filters.tap()
        XCTAssertTrue(app.buttons["filters.group.portrait"].waitForExistence(timeout: 8))
        app.buttons["filters.group.portrait"].tap()
        sleep(2)
        keepScreenshot("Metal: filter picker, Portrait group")
        app.buttons["filters.done"].tap()
        app.buttons["Stickers"].firstMatch.tap()
        let stickers = app.buttons["editor.emojiStickers"]
        reveal(stickers)
        keepScreenshot("Metal: sticker tools")
        XCTAssertTrue(stickers.isHittable)
    }

    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// iPhone shows a bottom tab bar; iPad shows the same tabs at the top of the window.
    private func tab(_ name: String) -> XCUIElement {
        let bar = app.tabBars.buttons[name]
        return bar.exists ? bar : app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    func testSoloDraftAgentPreviewAndUndo() throws {
        app.launch()
        openEditor()
        let agent = app.buttons["Ask Pirikura"]
        reveal(agent)
        agent.tap()
        let input = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields["Editing request"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("Add caption \"Pirikura fixture\"")
        app.buttons["Review"].tap()
        let apply = app.buttons["Apply changes"]
        XCTAssertTrue(apply.waitForExistence(timeout: 8))
        reveal(apply)
        apply.tap()
        XCTAssertTrue(app.staticTexts["Changes applied."].waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        undo.tap()
        XCTAssertTrue(app.buttons["Redo"].isEnabled)
    }

    func testNativeHostCanShowAnInviteQR() throws {
        guard let origin = ProcessInfo.processInfo.environment["PIRIKURA_UI_TEST_ORIGIN"] else {
            throw XCTSkip("Set PIRIKURA_UI_TEST_ORIGIN to the authorized staging origin.")
        }
        app.launchArguments += ["-PirikuraServiceOrigin", origin]
        app.launch()
        openEditor()
        app.buttons["Private room"].tap()
        let name = app.textFields["Display name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Synthetic Mac UI test")
        app.buttons["Start private room"].tap()
        let invite = app.buttons["Invite friends"].firstMatch
        XCTAssertTrue(invite.waitForExistence(timeout: 20))
        invite.tap()
        let show = app.buttons["Show QR"]
        XCTAssertTrue(show.waitForExistence(timeout: 15))
        show.tap()
        XCTAssertTrue(app.images["Show QR"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["room.done"].tap()
        app.buttons["Private room"].tap()
        XCTAssertTrue(show.waitForExistence(timeout: 15))
        if !app.images["Show QR"].firstMatch.exists { show.tap() }
        XCTAssertTrue(app.images["Show QR"].firstMatch.waitForExistence(timeout: 8))
        let roomAgent = app.buttons["room.agent"]
        XCTAssertTrue(roomAgent.waitForExistence(timeout: 8))
        roomAgent.tap()
        let request = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields["Editing request"]
        XCTAssertTrue(request.waitForExistence(timeout: 8))
        request.tap()
        request.typeText("Add caption \"Shared fixture\"")
        app.buttons["Review"].tap()
        let apply = app.buttons["Apply changes"]
        XCTAssertTrue(apply.waitForExistence(timeout: 15))
        reveal(apply)
        apply.tap()
        XCTAssertTrue(app.staticTexts["Changes applied."].waitForExistence(timeout: 15))
        reveal(request)
        request.tap()
        request.typeText("Undo")
        app.buttons["Review"].tap()
        XCTAssertTrue(apply.waitForExistence(timeout: 15))
        reveal(apply)
        apply.tap()
        XCTAssertTrue(app.staticTexts["Changes applied."].waitForExistence(timeout: 15))
        app.buttons["room.agent.done"].tap()
        let close = app.buttons["room.close"]
        reveal(close)
        close.tap()
        XCTAssertTrue(app.staticTexts["Close the room and remove access to its media?"].waitForExistence(timeout: 8))
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Close room", "room.close")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()
        XCTAssertTrue(app.buttons["Start private room"].waitForExistence(timeout: 10))
    }

    private func openEditor() {
        let solo = app.buttons["Shoot solo"]
        XCTAssertTrue(solo.waitForExistence(timeout: 8))
        solo.tap()
        let start = app.buttons["Start shooting"]
        if start.waitForExistence(timeout: 5) { start.tap() }
        let edit = app.buttons["Edit strip"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        if !edit.isHittable {
            let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if permission.exists { permission.tap() }
        }
        edit.tap()
    }

    /// Scrolls until the element can be tapped and sits clear of the floating tab bar, whose overlay
    /// covers roughly the bottom 130 pt even where the element still reports itself as hittable.
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        let bottom = app.windows.firstMatch.frame.maxY - 180
        for _ in 0..<4 where element.frame.maxY > bottom {
            // Drag on the tool panel near the bottom: the strip canvas above takes drags for its own gestures.
            let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -220)))
        }
        XCTAssertTrue(element.isHittable)
    }
}
