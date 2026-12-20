import XCTest

/// Walks through screens with the sample vault and keeps a screenshot of each, to look for layout and state
/// problems. Checks only what must hold; the screenshots are for review.
class ExplorationTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-SampleVault"] + extraArguments
        app.launch()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 30), "Personal didn't open first")
    }

    /// Extra launch arguments for a subclass (Dynamic Type).
    var extraArguments: [String] { [] }

    func testSettingsRowsOpen() {
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        keep("Settings top")
        for title in ["Categories", "Key documents", "Also look for", "Custom fields", "Try a question", "Safari"] {
            let row = app.staticTexts[title].firstMatch
            guard reveal(row) else { XCTFail("No row \(title)"); continue }
            row.tap()
            sleep(1)
            keep("Settings › \(title)")
            if !app.navigationBars["Settings"].exists { goBack() }
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Back from \(title) didn't return to Settings")
        }
        swipeUp(times: 6)
        keep("Settings bottom")
    }

    func testSettingsTogglePersists() {
        app.tabBars.buttons["Settings"].tap()
        let toggle = app.switches.matching(NSPredicate(format: "label CONTAINS 'Family and other details'")).firstMatch
        XCTAssertTrue(reveal(toggle), "No family toggle")
        let before = toggle.value as? String
        toggle.switches.firstMatch.tap()
        sleep(1)
        let after = toggle.value as? String
        XCTAssertNotEqual(before, after, "The toggle didn't change")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Settings"].tap()
        let again = app.switches.matching(NSPredicate(format: "label CONTAINS 'Family and other details'")).firstMatch
        XCTAssertTrue(reveal(again))
        XCTAssertEqual(again.value as? String, after, "The toggle didn't persist")
        // Put it back.
        again.switches.firstMatch.tap()
    }

    func testDocumentDetailAndMenu() {
        app.tabBars.buttons["Vault"].tap()
        let exam = app.buttons["document Li · Medical exam I-693 · 2024-02-10"]
        XCTAssertTrue(reveal(exam))
        exam.tap()
        XCTAssertTrue(app.navigationBars["Report of medical examination"].waitForExistence(timeout: 10))
        sleep(2)
        keep("Exam detail")
        let more = app.navigationBars.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'more'")).firstMatch
        if more.waitForExistence(timeout: 3) {
            more.tap()
            sleep(1)
            keep("Exam ••• menu")
            app.tap()
        } else {
            keep("Exam no more button")
            XCTFail("No ••• button: \(app.navigationBars.buttons.allElementsBoundByIndex.map(\.label))")
        }
        let row = app.buttons["IGRA result"]
        if reveal(row) {
            row.tap()
            sleep(1)
            keep("Exam row tapped")
            row.press(forDuration: 1.2)
            sleep(1)
            keep("Exam row menu")
        }
    }

    func testPersonalEditAndBack() {
        keep("Personal")
        let value = app.staticTexts["SAMPLE"].firstMatch
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.press(forDuration: 1.2)
        sleep(1)
        keep("Personal context menu")
        let edit = app.buttons["Edit"].firstMatch
        if edit.waitForExistence(timeout: 3) {
            edit.tap()
            sleep(1)
            keep("Personal edit sheet")
            let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
            if field.waitForExistence(timeout: 3) {
                field.tap()
                // Replace the whole value: the caret can land anywhere in it.
                field.press(forDuration: 1.0)
                if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
                field.typeText("SAMPLEX")
                keep("Personal edit typed")
                let save = app.buttons["Save"].firstMatch
                if save.exists { save.tap() } else { XCTFail("No Save: \(app.buttons.allElementsBoundByIndex.map(\.label))") }
                sleep(1)
                keep("Personal after save")
                XCTAssertTrue(save.waitForNonExistence(timeout: 5), "Save didn't close the sheet")
                XCTAssertTrue(app.staticTexts["SAMPLEX"].waitForExistence(timeout: 5), "The edit didn't show")
            }
        } else {
            XCTFail("No Edit in the menu: \(app.buttons.allElementsBoundByIndex.map(\.label))")
        }
        // The source opens the document, and back returns to Personal.
        let source = app.buttons.matching(NSPredicate(format: "label CONTAINS 'document'")).firstMatch
        if source.waitForExistence(timeout: 3) {
            source.tap()
            sleep(2)
            keep("Personal source tapped")
            if !app.navigationBars["Personal"].exists { goBack() }
            XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 5))
        }
    }

    func testTimelineAndForms() {
        app.tabBars.buttons["Timeline"].tap()
        sleep(2)
        keep("Timeline")
        for segment in ["List", "Map", "Overview"] {
            let button = app.buttons[segment].firstMatch
            if button.exists { button.tap(); sleep(2); keep("Timeline \(segment)") }
        }
        app.tabBars.buttons["Forms"].tap()
        sleep(2)
        keep("Forms")
    }

    func testAddMenuAndChooseFiles() {
        app.tabBars.buttons["Vault"].tap()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))
        let add = app.navigationBars["Vault"].buttons.matching(NSPredicate(format: "label CONTAINS[c] 'add'")).firstMatch
        guard add.waitForExistence(timeout: 3) else {
            XCTFail("No add button: \(app.navigationBars["Vault"].buttons.allElementsBoundByIndex.map(\.label))")
            return
        }
        add.tap()
        sleep(1)
        keep("Add menu")
        let choose = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose'")).firstMatch
        guard choose.waitForExistence(timeout: 3) else { XCTFail("No Choose Files: \(app.buttons.allElementsBoundByIndex.map(\.label))"); return }
        choose.tap()
        sleep(3)
        keep("Files picker")
        // On My iPhone › Samples › Lease 2020.
        let browse = app.buttons["Browse"].firstMatch
        if browse.exists { browse.tap(); sleep(1) }
        let onMyPhone = app.staticTexts["On My iPhone"].firstMatch
        if onMyPhone.waitForExistence(timeout: 20) { onMyPhone.tap(); sleep(2) }
        let samples = app.staticTexts["Samples"].firstMatch
        if samples.waitForExistence(timeout: 20) { samples.tap(); sleep(2) }
        keep("Files Samples")
        let lease = app.staticTexts["Lease 2020"].firstMatch
        if lease.waitForExistence(timeout: 20) {
            lease.tap()
            sleep(1)
            let open = app.buttons["Open"].firstMatch
            if open.exists { open.tap() }
            sleep(3)
            keep("After choosing Lease 2020")
            sleep(30)
            keep("Lease 2020 after 30 s")
        } else {
            XCTFail("No Lease 2020 in the picker")
        }
    }

    // MARK: Helpers

    private func swipeUp(times: Int) {
        for _ in 0..<times { app.swipeUp() }
    }

    private func reveal(_ element: XCUIElement) -> Bool {
        for _ in 0..<10 {
            if element.exists, element.isHittable { return true }
            app.swipeUp(velocity: .slow)
        }
        for _ in 0..<10 {
            if element.exists, element.isHittable { return true }
            app.swipeDown(velocity: .slow)
        }
        return element.exists && element.isHittable
    }

    private func goBack() {
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The same walk with the largest accessibility text size.
final class LargeTextExplorationTests: ExplorationTests {
    override var extraArguments: [String] { ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"] }
    override func testSettingsTogglePersists() {}
    override func testAddMenuAndChooseFiles() {}
}
