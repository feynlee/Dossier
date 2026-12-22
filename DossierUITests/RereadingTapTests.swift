import XCTest

/// Taps rows while Dossier is reading every document again, as it does after an update changes how
/// documents are read. Each row gets one tap, and the screen it opens has to appear.
final class RereadingTapTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SampleVault", "-SampleVaultStale"]
        app.launch()
        // Personal is the first tab, so Dossier opens on it.
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 15), "Personal didn't open first")
        app.tabBars.buttons["Vault"].tap()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5), "The Vault didn't open")
    }

    private var card: XCUIElement { app.buttons["card Li · Passport · 2019-03-14 to 2029-03-14"] }

    func testEverythingOpensWithOneTapWhileReading() {
        for _ in 0..<3 {
            tapOnce(card, opens: app.buttons["focused card"])
            goBack(to: card)
            let folder = app.buttons["category Immigration"], paper = app.buttons["document Mei · EAD card C09 · 2024-05-01 to 2026-04-30"]
            tapOnce(folder, opens: paper)
            tapOnce(paper, opens: app.buttons["open file"])
            goBack(to: paper)
            goBack(to: folder)
        }
    }

    func testDocumentStaysOpenWhileItIsRead() {
        tapOnce(card, opens: app.buttons["focused card"])
        // Reading all five takes a while; the page must stay put the whole time.
        for _ in 0..<15 {
            XCTAssertTrue(app.buttons["focused card"].exists, "The passport closed while it was being read")
            sleep(1)
        }
        goBack(to: card)
    }

    func testCardsStayPutWhileReading() {
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let start = card.frame.minY
        // Documents finish reading one by one. Nothing above the cards may appear or go away meanwhile.
        for _ in 0..<12 {
            sleep(1)
            XCTAssertEqual(card.frame.minY, start, accuracy: 1, "The passport moved while documents were being read")
        }
    }

    // MARK: Helpers

    private func tapOnce(_ element: XCUIElement, opens opened: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Couldn't find \(element)", file: file, line: line)
        element.tap()
        XCTAssertTrue(opened.waitForExistence(timeout: 4), "One tap didn't open \(element)", file: file, line: line)
    }

    private func goBack(to element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["back"].firstMatch.tap()
        XCTAssertTrue(element.waitForExistence(timeout: 4), "Back didn't return to \(element)", file: file, line: line)
    }
}
