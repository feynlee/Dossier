import XCTest

/// The answer on top of a search in the sample vault.
final class SearchAnswerTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SampleVault"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Vault"].waitForExistence(timeout: 15), "The tabs didn't come")
        app.tabBars.buttons["Vault"].tap()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5), "The Vault didn't open")
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 5), "No search field")
        search.tap()
    }

    func testAQuestionIsAnswered() {
        app.searchFields.firstMatch.typeText("when does my passport expire")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '14 Mar 2029'")).firstMatch.waitForExistence(timeout: 5), "No answer")
        keepScreenshot("Answer in search")
        let copy = app.buttons["copy answer"]
        copy.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Copied'")).firstMatch.waitForExistence(timeout: 3), "No sign it was copied")

        app.buttons["open answer"].tap()
        XCTAssertTrue(app.navigationBars["Passport"].waitForExistence(timeout: 5), "Its document didn't open")
    }

    func testADocumentsNameHasNoAnswer() {
        app.searchFields.firstMatch.typeText("passport")
        XCTAssertTrue(app.buttons["document Li · Passport · 2019-03-14 to 2029-03-14"].waitForExistence(timeout: 5), "The passport wasn't found")
        XCTAssertFalse(app.buttons["copy answer"].exists, "There was nothing to answer")
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
