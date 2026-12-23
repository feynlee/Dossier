import StoreKitTest
import XCTest

/// The sample vault holds five documents, so with the free limit on it's full. The purchase goes to Xcode's local
/// test store, without real money.
final class UnlimitedUITests: XCTestCase {
    private var app: XCUIApplication!
    private var session: SKTestSession!

    override func setUpWithError() throws {
        continueAfterFailure = false
        // The Simulator can read the project's folder on the Mac.
        let store = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "DossierTests/Dossier.storekit")
        session = try SKTestSession(contentsOf: store)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        app = XCUIApplication()
        app.launchArguments = ["-SampleVault", "-usesFreeLimit", "YES"]
    }

    override func tearDown() {
        session?.clearTransactions()
    }

    func testTheSixthDocumentAsksToUnlockAndBuyingDoes() {
        openVault()
        let note = app.buttons["free documents"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), "The Vault doesn't say how many documents are free")
        XCTAssertTrue(note.label.contains("5 of 5"), note.label)

        app.buttons["Add Documents"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose Files'")).firstMatch.tap()
        let unlock = app.buttons["unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 5), "The unlock screen didn't open")
        XCTAssertTrue(unlock.wait(for: \.label, toEqual: "Unlock for $19.99", timeout: 15), "No price: \(unlock.label)")
        unlock.tap()

        XCTAssertTrue(app.staticTexts["You have Dossier Unlimited"].waitForExistence(timeout: 15), "It didn't unlock")
        XCTAssertFalse(app.buttons["restore purchase"].exists)
        unlock.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5), "The Vault still counts free documents")

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings unlimited"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings unlimited"].firstMatch.label.contains("Unlocked for good"))
    }

    func testNotBuyingChangesNothing() {
        openVault()
        app.buttons["free documents"].tap()
        XCTAssertTrue(app.buttons["unlock"].waitForExistence(timeout: 5))
        app.buttons["close unlimited"].tap()
        XCTAssertTrue(app.buttons["unlock"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["free documents"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["category Identity"].firstMatch.exists)
    }

    private func openVault() {
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Vault"].waitForExistence(timeout: 60))
        app.tabBars.buttons["Vault"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["category Identity"].firstMatch.waitForExistence(timeout: 20))
    }
}
