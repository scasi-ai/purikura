import XCTest

/// Device journeys for the approved purikura app (build 18 and later), run against the installed TestFlight build.
/// Each journey screenshots every step so a person can check what the phone really showed.
final class PurikuraJourneyTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.mediaglyphics.pirikura")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var step = 0

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        #if targetEnvironment(simulator)
        // The Simulator has no camera: shoot stock portraits instead, and skip the name setup.
        app.launchArguments += ["-PirikuraFixtureShots", "YES", "-PirikuraSkipProfileSetup", "YES"]
        #else
        guard ProcessInfo.processInfo.environment["PIRIKURA_DEVICE_TOUR"] != nil else {
            throw XCTSkip("Set PIRIKURA_DEVICE_TOUR to run journeys on a device.")
        }
        #endif
        app.terminate()
        app.launch()
        allowSystemPrompt()
        XCTAssertTrue(app.buttons["home.solo"].waitForExistence(timeout: 20), "Home did not appear")
        shot("Home")
    }

    func testSoloSheetJourney() throws {
        app.buttons["home.solo"].tap()
        allowSystemPrompt()
        shot("Shoot")
        // Auto shutter: six poses with a 3-2-1 and a two-second look each.
        XCTAssertTrue(app.buttons["rakugaki.finish"].waitForExistence(timeout: 120), "Rakugaki did not open after the shoot")
        shot("Rakugaki")
        let canvas = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Shot 1 canvas'")).firstMatch
        if canvas.waitForExistence(timeout: 5) {
            let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7))
            start.press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.75)))
        }
        // The tool tray has no stickers of its own until someone pins one.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add '")).firstMatch.exists, "Preset favourites in the tool tray")
        app.buttons["Stickers, emoji and Genmoji"].firstMatch.tap()
        let kawaii = app.buttons["Kawaii"].firstMatch
        XCTAssertTrue(kawaii.waitForExistence(timeout: 5), "No Kawaii pack")
        for _ in 0..<6 where !kawaii.isHittable { app.buttons["Cats"].firstMatch.swipeLeft() }
        kawaii.tap()
        let star = app.buttons["Hoshi"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 8), "No star sticker")
        shot("Kawaii pack")
        star.tap()
        if app.buttons["stickers.done"].waitForExistence(timeout: 2) { app.buttons["stickers.done"].tap() }
        shot("Rakugaki decorated")
        app.buttons["rakugaki.finish"].tap()
        XCTAssertTrue(app.buttons["sheets.done"].waitForExistence(timeout: 15), "Sheet chooser did not open")
        shot("Choose sheet")
        for name in ["Side by side", "Centre stage", "Spotlight"] {
            let option = app.buttons[name]
            if option.exists { option.tap(); shot("Template \(name)") }
        }
        app.buttons["sheets.done"].tap()
        XCTAssertTrue(app.buttons["reveal.save"].waitForExistence(timeout: 20), "Reveal did not show")
        shot("Reveal")
        app.buttons["reveal.save"].tap()
        // Pirikura explains saving first, then iOS may ask (not if Photos access was already given). The toast is
        // brief, so watch for it and the prompts together.
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved'")).firstMatch
        var done = false
        for _ in 0..<60 where !done {
            if saved.exists { done = true; break }
            let goOn = app.buttons["Continue"].firstMatch
            if goOn.exists { goOn.tap() }
            let allow = springboard.buttons["Allow"].firstMatch
            if allow.exists { allow.tap() }
            let all = springboard.buttons["Allow Full Access"].firstMatch
            if all.exists { all.tap() }
            usleep(500_000)
        }
        XCTAssertTrue(done, "Saving to Photos did not finish")
        shot("Saved")
        app.buttons["Done"].firstMatch.tap()
        let home = app.buttons["wrap.home"]
        XCTAssertTrue(home.waitForExistence(timeout: 5), "That's a wrap did not show")
        shot("That's a wrap")
        home.tap()
        XCTAssertTrue(app.buttons["home.solo"].waitForExistence(timeout: 10))
        app.buttons["Album"].firstMatch.tap()
        sleep(2)
        shot("Album")
    }

    func testPostcardJourney() throws {
        app.buttons["home.postcard"].tap()
        let solo = app.buttons["Solo"].firstMatch
        XCTAssertTrue(solo.waitForExistence(timeout: 8), "Postcard didn't ask Solo, Start or Join")
        shot("Postcard start")
        solo.tap()
        allowSystemPrompt()
        XCTAssertTrue(app.buttons["rakugaki.finish"].waitForExistence(timeout: 40), "Rakugaki did not open after the one shot")
        app.buttons["rakugaki.finish"].tap()
        let done = app.buttons["Send as e-card"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Postcard designer did not open")
        shot("Postcard design")
        done.tap()
        XCTAssertTrue(app.buttons["reveal.save"].waitForExistence(timeout: 20), "Postcard reveal did not show")
        shot("Postcard reveal")
    }

    func testEffectsSheetOpensDuringTheShoot() throws {
        app.buttons["home.solo"].tap()
        allowSystemPrompt()
        let gear = app.buttons["shoot.effects"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        let bunny = app.buttons["Bunny"].firstMatch
        XCTAssertTrue(bunny.waitForExistence(timeout: 10), "Effects sheet did not open")
        bunny.tap()
        shot("Effects and beauty")
        app.swipeDown()
        sleep(2)
        shot("Shoot with bunny ears")
    }

    /// Beauty parity (board beautyTune): Skin, Eyes and Face shape, each alone at a high setting, reach the saved
    /// photo of the same fixture portrait. Where each effect lands is checked by ContractChecks/beauty on a Mac: the
    /// Simulator finds the face but misplaces its eyes and lips.
    func testBeautySlidersChangeTheSavedPhotoIndependently() throws {
        // The shutter must wait for a tap, and settings are read at launch.
        app.terminate()
        app.launchArguments += ["-pk.solo.shutter", "tap"]
        app.launch()
        XCTAssertTrue(app.buttons["home.solo"].waitForExistence(timeout: 20), "Home did not appear")
        app.buttons["home.solo"].tap()
        allowSystemPrompt()
        // Fixture-Portrait-1's face on the review screen, in fractions of the window.
        let face = CGRect(x: 0.2, y: 0.39, width: 0.67, height: 0.27)
        let zero = try shootWithBeauty(nil)
        let noise = PixelProbe.changedFraction(zero, try shootWithBeauty(nil), in: face)
        XCTAssertLessThan(noise, 0.0001, "Two shots at zero differ, so a comparison means nothing")
        for label in ["Skin", "Eyes", "Face shape"] {
            let changed = PixelProbe.changedFraction(zero, try shootWithBeauty(label), in: face)
            print("BEAUTY \(label) changed \(changed), noise \(noise)")
            XCTAssertGreaterThan(changed, 0.0005, "\(label) at a high setting did not change the saved photo")
        }
    }

    /// Sets Beauty to Off plus at most one slider in the effects sheet, shoots, and returns the review screen (the
    /// finished photo fills it). Redo then leaves the same shot ready to take again.
    private func shootWithBeauty(_ slider: String?) throws -> CGImage {
        let effects = app.buttons["shoot.effects"]
        XCTAssertTrue(effects.waitForExistence(timeout: 10))
        effects.tap()
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "Effects sheet did not open")
        // Beauty is at the end of a lazy Form: its rows don't exist until scrolled near.
        let off = app.buttons["Off"]
        for _ in 0..<8 where !(off.exists && off.isHittable) { app.swipeUp() }
        XCTAssertTrue(off.exists, "Beauty level control did not show")
        off.tap()
        let reset = app.buttons["Reset to the level"]
        reveal(reset)
        reset.tap()
        if let slider {
            let control = app.sliders[slider]
            reveal(control)
            control.adjust(toNormalizedSliderPosition: 0.95)
            shot("Beauty sheet \(slider)")
        }
        // Dragging the bar moves the sheet itself; a swipe on the Form would only scroll it.
        let shutter = app.buttons["shoot.shutter"]
        for _ in 0..<3 where bar.exists {
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            _ = bar.waitForNonExistence(timeout: 3)
        }
        XCTAssertTrue(shutter.waitForExistence(timeout: 10), "Shoot screen did not return after closing the effects sheet")
        shutter.tap()
        XCTAssertTrue(app.buttons["shoot.next"].waitForExistence(timeout: 30), "Review did not show after the shot")
        sleep(1)
        shot("Beauty \(slider ?? "zero")")
        let photo = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let redo = app.buttons["Redo"]
        XCTAssertTrue(redo.waitForExistence(timeout: 5), "Redo did not show")
        redo.tap()
        return photo
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<4 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) not reachable")
    }

    /// The heart roll stamp: pick it in the pens row, drag, and the pattern is on the photo; the eraser takes it off
    /// when it touches the hearts rather than the line itself.
    func testHeartRollStampDrawsAndErases() throws {
        app.buttons["home.solo"].tap()
        allowSystemPrompt()
        XCTAssertTrue(app.buttons["rakugaki.finish"].waitForExistence(timeout: 120), "Rakugaki did not open after the shoot")
        let canvas = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Shot 1 canvas'")).firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        let roll = app.buttons["Heart roll"]
        XCTAssertTrue(roll.waitForExistence(timeout: 5), "No heart roll pen")
        roll.tap()
        let before = PixelProbe.sample(canvas)
        at(0.1, 0.75).press(forDuration: 0.05, thenDragTo: at(0.9, 0.75))
        sleep(1)
        shot("Heart roll")
        let stamped = PixelProbe.difference(before, PixelProbe.sample(canvas))
        XCTAssertGreaterThan(stamped, 0.005, "The roll stamp drew nothing")
        app.buttons["Eraser"].tap()
        at(0.5, 0.72).tap()
        sleep(1)
        XCTAssertLessThan(PixelProbe.difference(before, PixelProbe.sample(canvas)), stamped / 4, "The eraser left the roll stamp")
        // A tiny dab still stamps one heart.
        roll.tap()
        at(0.5, 0.5).press(forDuration: 0.05, thenDragTo: at(0.505, 0.5))
        sleep(1)
        shot("Heart dab")
        XCTAssertGreaterThan(PixelProbe.difference(before, PixelProbe.sample(canvas)), 0.0005, "A short stroke drew nothing")
    }

    func testLiveBoothOpensWithACode() throws {
        app.buttons["home.together"].tap()
        app.buttons["Start a booth"].firstMatch.tap()
        let live = app.descendants(matching: .any)["start.live"]
        XCTAssertTrue(live.waitForExistence(timeout: 8), "Start a booth sheet did not open")
        live.tap()
        allowSystemPrompt()
        let micOn = app.buttons["mic.turnOn"]
        if micOn.waitForExistence(timeout: 8) { shot("Microphone ask"); micOn.tap(); allowSystemPrompt() }
        XCTAssertTrue(app.staticTexts["Join code"].waitForExistence(timeout: 20), "No join code: signalling unreachable?")
        shot("Host lobby")
        // The microphone prompt can arrive after the code; answer it so it can't swallow the next tap.
        allowSystemPrompt()
        app.buttons["Leave"].firstMatch.tap()
        let end = app.buttons["End booth for everyone"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 5), "Leave did not ask to confirm")
        end.tap()
        XCTAssertTrue(app.buttons["home.solo"].waitForExistence(timeout: 10))
    }

    func testThemesSettingsAndCircles() throws {
        app.buttons["home.more"].tap()
        app.buttons["Theme"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Neon night"].waitForExistence(timeout: 8), "Theme picker did not open")
        shot("Themes")
        // Close the picker, and wait until it has fully gone before opening another sheet.
        app.buttons["themes.done"].tap()
        let gone = NSPredicate(format: "exists == false")
        wait(for: [expectation(for: gone, evaluatedWith: app.buttons["Neon night"])], timeout: 8)
        sleep(1)
        app.buttons["home.more"].tap()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "No Settings button")
        shot("Before Settings \(settings.frame)")
        settings.tap()
        sleep(2)
        shot("After Settings tap")
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), "Settings did not open")
        shot("Settings")
        close.tap()
        sleep(1)
        app.buttons["home.more"].tap()
        app.buttons["Circles"].firstMatch.tap()
        sleep(3)
        shot("Circles")
    }

    /// Stickers (packs, words, finishes), cut-outs from a shot, and filters on a shot, all in rakugaki.
    func testStickersCutOutsAndFilters() throws {
        app.buttons["home.solo"].tap()
        allowSystemPrompt()
        XCTAssertTrue(app.buttons["rakugaki.finish"].waitForExistence(timeout: 120), "Rakugaki did not open after the shoot")
        // Stickers: a pack sticker, a word sticker, and one with the puffy finish.
        app.buttons["Stickers, emoji and Genmoji"].firstMatch.tap()
        XCTAssertTrue(app.buttons["🎀"].firstMatch.waitForExistence(timeout: 8), "Sticker packs did not show")
        app.buttons["🎀"].firstMatch.tap()
        app.buttons["Puffy"].firstMatch.tap()
        app.buttons["💖"].firstMatch.tap()
        let word = app.buttons["BFF"].firstMatch
        if !word.isHittable { app.swipeUp() }
        if word.waitForExistence(timeout: 3) { word.tap() }
        shot("Sticker packs")
        // Cut out the people from shot 2.
        app.buttons["Scan"].firstMatch.tap()
        let fromShot = app.buttons["Cut out from shot 2"].firstMatch
        XCTAssertTrue(fromShot.waitForExistence(timeout: 8), "Cut-out tab did not show the shots")
        fromShot.tap()
        #if targetEnvironment(simulator)
        // Vision's subject cut-out needs the Neural Engine, which the Simulator lacks; the phone run checks it.
        let cutOrNote = app.staticTexts.matching(NSPredicate(format: "label == 'Tap to place' OR label BEGINSWITH 'Nothing stood out'")).firstMatch
        XCTAssertTrue(cutOrNote.waitForExistence(timeout: 30), "Cut-out didn't finish")
        #else
        XCTAssertTrue(app.staticTexts["Tap to place"].waitForExistence(timeout: 30), "No cut-outs were made")
        #endif
        shot("Cut-outs")
        app.buttons["stickers.done"].tap()
        sleep(1)
        shot("Rakugaki with stickers")
        // Filters: Pastel on this shot.
        app.buttons["Filters"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pastel"].firstMatch.waitForExistence(timeout: 15), "Filters did not show")
        app.buttons["Pastel"].firstMatch.tap()
        sleep(2)
        shot("Filter preview")
        app.buttons["Comic & drawing"].firstMatch.tap()
        sleep(1)
        shot("Comic filters")
        app.buttons["filters.thisShot"].tap()
        sleep(2)
        shot("Rakugaki with filter")
    }

    /// The live camera filter and light controls in the shoot's ⚙︎ sheet.
    func testLiveFiltersInTheShoot() throws {
        app.buttons["home.solo"].tap()
        allowSystemPrompt()
        let gear = app.buttons["shoot.effects"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        XCTAssertTrue(app.buttons["Sakura"].firstMatch.waitForExistence(timeout: 10), "Live filters did not show")
        app.buttons["Sakura"].firstMatch.tap()
        shot("Live filters")
        app.swipeUp()
        sleep(1)
        shot("Camera light and lens")
    }

    private func allowSystemPrompt() {
        for label in ["Allow", "Allow While Using App", "Allow Full Access", "Allow Access to All Photos", "OK"] {
            let button = springboard.buttons.matching(identifier: label).firstMatch
            if button.waitForExistence(timeout: 2) { button.tap() }
        }
    }

    private func shot(_ name: String) {
        step += 1
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = String(format: "%@ %02d %@", String(describing: type(of: self)), step, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
