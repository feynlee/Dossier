import XCTest

/// Measures Dossier with a full vault. A normal run skips these tests: they take minutes, and their times are only
/// worth something next to earlier ones from the same iPhone. To run them:
///
///     TEST_RUNNER_SPEED_TESTS=1 xcodebuild test -scheme Dossier -only-testing:DossierUITests/SpeedTests \
///         -destination 'platform=iOS,name=<your iPhone>' SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule
///
/// The last two make a Debug build, which has the sample vault, about as fast as the app you use. The documents you
/// added to the iPhone stay. Late frames are only counted on an iPhone, not in the Simulator.
final class SpeedTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SPEED_TESTS"] == "1", "Measures only when TEST_RUNNER_SPEED_TESTS=1 is set")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SampleVaultLarge"]
        // The first launch makes the vault. The ones after it find it.
        launch()
    }

    func testLaunch() {
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true), mark("Launch to first frame"), mark("Open the database")]) {
            app.launch()
        }
    }

    /// From a tap on the tab, right after a launch, to the first folder.
    func testOpeningTheVault() {
        let options = XCTMeasureOptions()
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        measure(metrics: [XCTClockMetric(), mark("Make the library")], options: options) {
            launch()
            startMeasuring()
            openVault()
            stopMeasuring()
        }
    }

    func testScrollingTheVault() {
        openVault()
        let vault = element("vault")
        let options = XCTMeasureOptions()
        options.invocationOptions = [.manuallyStop]
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric] + lateFrames, options: options) {
            vault.swipeUp(velocity: .fast)
            vault.swipeUp(velocity: .fast)
            stopMeasuring()
            vault.swipeDown(velocity: .fast)
            vault.swipeDown(velocity: .fast)
        }
    }

    /// Into a folder, into a document, and back.
    func testOpeningAndClosingADocument() {
        openVault()
        let folder = element("category Identity"), document = element("document Li · Passport · 2024-03-14 to 2034-03-13")
        reveal(folder)
        measure(metrics: [XCTClockMetric(), mark("Open a folder"), mark("Open a document")] + lateFrames) {
            folder.tap()
            // The list makes only the rows near the screen, and this one starts below it.
            XCTAssertTrue(app.navigationBars["Identity"].waitForExistence(timeout: 5), "The folder didn't open")
            reveal(document)
            document.tap()
            XCTAssertTrue(app.navigationBars["Passport"].waitForExistence(timeout: 5), "The document didn't open")
            goBack()
            XCTAssertTrue(app.navigationBars["Passport"].waitForNonExistence(timeout: 5), "The document didn't close")
            goBack()
            XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5), "The folder didn't close")
        }
    }

    // MARK: What is measured

    /// A step that Dossier marks itself (see `Speed`).
    private func mark(_ name: String) -> any XCTMetric {
        XCTOSSignpostMetric(subsystem: "liziyue.Dossier", category: "Speed", name: name)
    }

    private var lateFrames: [any XCTMetric] {
        #if targetEnvironment(simulator)
        []
        #else
        [XCTHitchMetric(application: app)]
        #endif
    }

    // MARK: Steps

    private func launch() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 60), "Personal didn't open first")
    }

    private func openVault() {
        app.tabBars.buttons["Vault"].tap()
        XCTAssertTrue(element("category Identity").waitForExistence(timeout: 20), "The Vault didn't show its folders")
    }

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    /// Scrolls down until you can tap it.
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "Couldn't scroll to \(element)")
    }

    private func goBack() { app.navigationBars.firstMatch.buttons.firstMatch.tap() }
}
