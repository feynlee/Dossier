import XCTest

/// Walks through the guide that turns on filling. With `-FillSetupPreview` it opens by itself with everything
/// off, and it never leaves Dossier: the first trip to a page of Settings changes nothing, and the second turns
/// on the switch.
final class FillSetupUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SampleVault", "-FillSetupPreview"]
    }

    func testStartToSafariAndBack() {
        launch()
        keepScreenshots("Start", count: 5)

        tap(app.buttons["fill setup safari"])
        expect("Two switches in Settings", "The Safari page didn't open")
        // One round of the drawing.
        keepScreenshots("Safari", count: 8)

        // You come back and nothing has changed.
        tap(app.buttons["Open Settings"])
        expect("Allow Extension is still off.", "The guide doesn't say which switch is still off")
        keepScreenshot("Safari, still off")

        app.navigationBars["Safari"].buttons.firstMatch.tap()
        expect("Fill forms in one tap", "Back didn't return to the start")
        keepScreenshot("Start again")
    }

    func testTurningOnBothPlaces() {
        launch()
        tap(app.buttons["fill setup safari"])
        tap(app.buttons["Open Settings"])
        expect("Allow Extension is still off.", "The guide doesn't say which switch is still off")
        tap(app.buttons["Open Settings"])
        expect("Dossier is on in Safari", "The Safari page doesn't say that it's on")
        keepScreenshot("Safari, on")

        tap(app.buttons["Next: Other Apps"])
        expect("Fill a field in any app", "The next page didn't open")
        keepScreenshots("Other apps", count: 9)

        // The preview says no to Apple's alert, so the guide shows the switch in Settings.
        tap(app.buttons["Turn On"])
        expect("One switch in Settings", "The guide doesn't show where the switch is")
        keepScreenshots("AutoFill in Settings", count: 4)
        tap(app.buttons["Open Settings"])
        expect("Dossier is still off in AutoFill & Passwords.", "The guide doesn't say that it's still off")
        tap(app.buttons["Open Settings"])
        expect("Dossier is on in other apps", "The page doesn't say that it's on")
        keepScreenshot("Other apps, on")

        tap(app.buttons["Continue"])
        expect("Ready to fill", "The guide doesn't say that all is ready")
        keepScreenshot("Ready")
        closeGuide(with: "Done")

        openTab("Forms")
        XCTAssertTrue(app.buttons["fill setup status"].waitForExistence(timeout: 5), "The Forms tab doesn't say that filling is on")
        keepScreenshot("Forms tab, on")
    }

    func testFormsAndSettingsOpenTheGuide() {
        launch()
        closeGuide(with: "Not Now")
        openTab("Forms")
        XCTAssertTrue(app.buttons["open fill setup"].waitForExistence(timeout: 5), "The Forms tab doesn't offer to turn on filling")
        keepScreenshot("Forms tab, off")
        tap(app.buttons["open fill setup"])
        expect("Two switches in Settings", "The offer didn't open the guide")
        closeGuide(with: "Close")

        // Closed once, the offer stays away, and one line says where the guide is now.
        tap(app.buttons["close fill setup offer"])
        XCTAssertTrue(app.buttons["open fill setup"].waitForNonExistence(timeout: 5), "The offer is still there")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'in the Settings tab'")).firstMatch.waitForExistence(timeout: 5), "The Forms tab doesn't say where to turn on filling")
        keepScreenshot("Forms tab, offer closed")

        openTab("Settings")
        tap(app.buttons["settings fill guide"])
        expect("Fill forms in one tap", "Settings didn't open the guide")
        closeGuide(with: "Not Now")
        keepScreenshot("Settings, AutoFill")
        tap(app.buttons["settings safari"])
        XCTAssertTrue(app.buttons["safari fill guide"].waitForExistence(timeout: 5), "Safari's settings don't open the guide")
        keepScreenshot("Settings, Safari")
        XCTAssertTrue(reveal(app.switches["safari fill button"].firstMatch), "No switch for the Fill button")
        keepScreenshot("Settings, Safari, Fill button")
    }

    /// Everything on a page can still be reached when the text is as large as it gets.
    func testTheGuideAtTheLargestTextSize() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launch()
        keepScreenshot("Largest text, start")
        tap(app.buttons["fill setup safari"])
        expect("Two switches in Settings", "The Safari page didn't open")
        keepScreenshot("Largest text, Safari")
        tap(app.buttons["Open Settings"])
        keepScreenshot("Largest text, Safari buttons")
    }

    // MARK: Helpers

    private func launch() {
        app.launch()
        expect("Fill forms in one tap", "The guide didn't open", timeout: 15)
    }

    private func expect(_ text: String, _ message: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts[text].firstMatch.waitForExistence(timeout: timeout), message, file: file, line: line)
    }

    /// Scrolls down until an element is on screen. The rows of a list aren't made until they're near.
    private func reveal(_ element: XCUIElement) -> Bool {
        if element.waitForExistence(timeout: 3) {
            // A page that is still sliding in, or out of the way, can cover it for a moment.
            let end = Date().addingTimeInterval(1.5)
            while !element.isHittable, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        }
        for _ in 0..<10 {
            if element.exists, element.isHittable { return true }
            app.swipeUp(velocity: .slow)
        }
        return element.exists && element.isHittable
    }

    private func tap(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(reveal(button), "Couldn't find \(button)", file: file, line: line)
        button.tap()
    }

    private func closeGuide(with name: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[name]
        tap(button, file: file, line: line)
        XCTAssertTrue(button.waitForNonExistence(timeout: 5), "\(name) didn't close the guide", file: file, line: line)
    }

    private func openTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        app.tabBars.buttons[name].tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5), "\(name) didn't open", file: file, line: line)
    }

    /// Pictures of a drawing while it plays, about a second apart.
    private func keepScreenshots(_ name: String, count: Int) {
        for number in 1...count {
            keepScreenshot("\(name) \(number)")
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        }
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
