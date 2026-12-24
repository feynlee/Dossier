import XCTest

/// Taps through the Vault with the sample vault: cards, folders, papers and back again.
final class VaultNavigationTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SampleVault"]
        app.launch()
        // The Vault is the first tab, so Dossier opens on it.
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 15), "The Vault didn't open first")
    }

    private let passport = "Li · Passport · 2019-03-14 to 2029-03-14"
    private let exam = "Li · Medical exam I-693 · 2024-02-10"
    private let newCard = "Mei · EAD card C09 · 2024-05-01 to 2026-04-30"
    private let oldCard = "Mei · EAD card C09 · 2022-05-01 to 2024-04-30"
    private let lease = "Household · Lease 88 Pine Ave · 2023-06-01 to 2024-05-31"

    func testOpeningADocumentInAFolderAndGoingBack() {
        keepScreenshot("Vault")
        openFolder("Immigration")
        keepScreenshot("Folder open")
        openPaper(newCard)
        XCTAssertTrue(app.staticTexts["EAD card"].firstMatch.exists, "The page doesn't say what it is")
        keepScreenshot("Document opened from a folder")

        goBack()
        XCTAssertTrue(app.buttons["open file"].waitForNonExistence(timeout: 5), "The page is still showing")
        // The other paper in the same folder opens too.
        openPaper(oldCard)
        goBack()
        goBack()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5), "Back didn't return to the Vault")
        XCTAssertTrue(app.buttons["document \(newCard)"].waitForNonExistence(timeout: 5), "The folder is still open")
        XCTAssertTrue(reveal(app.buttons["category Identity"]), "The other folders didn't come back")
    }

    func testWhatADocumentSaysShowsUnderItsPage() {
        openFolder("Health")
        openPaper(exam)
        // What the exam records shows under its own sections. A tap on a line shows where it was read.
        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'IGRA result'")).firstMatch
        XCTAssertTrue(reveal(result), "The exam's results are missing")
        result.tap()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 3), "The field didn't open")
        XCTAssertTrue(reveal(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'MMR · dose 2'")).firstMatch), "The exam's vaccinations are missing")
        keepScreenshot("Medical exam contents")
        goBack()
        goBack()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))
    }

    func testTheWholeFileOpensFromThePaper() {
        openFolder("Home")
        openPaper(lease)
        app.buttons["open file"].tap()
        let close = app.buttons["close file"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "The file didn't open")
        keepScreenshot("The whole file")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "The file didn't close")
        XCTAssertTrue(app.buttons["open file"].exists, "The page went with the file")
    }

    func testVaultShowsEveryonesDocumentsTogether() {
        // No person switcher: Li's, Mei's and the household's documents all show.
        XCTAssertFalse(app.segmentedControls.firstMatch.exists, "The person switcher is back")
        for (folder, document) in [("Identity", passport), ("Immigration", newCard), ("Home", lease)] {
            openFolder(folder)
            XCTAssertTrue(app.buttons["document \(document)"].waitForExistence(timeout: 5), "\(document) isn't in \(folder)")
            goBack()
            XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))
        }
    }

    func testAPullPutsTheFolderBack() {
        openFolder("Immigration")
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5), "Pulling the folder down didn't close it")

        // A tap on the thin stack at the bottom does the same, from a page too.
        openFolder("Immigration")
        openPaper(newCard)
        app.descendants(matching: .any)["whole vault"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5), "A tap on the stack didn't close everything")
        XCTAssertFalse(app.buttons["open file"].exists)
    }

    func testAFoldersMenu() {
        openFolder("Immigration")
        app.buttons["folder menu"].tap()
        app.buttons["Edit Category"].tap()
        XCTAssertTrue(app.navigationBars["Immigration"].waitForExistence(timeout: 5), "The category's settings didn't open")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["document \(newCard)"].waitForExistence(timeout: 5), "The folder didn't stay open")

        app.buttons["folder menu"].tap()
        app.buttons["Select Documents"].tap()
        XCTAssertTrue(app.navigationBars["Select documents"].waitForExistence(timeout: 5), "Select mode didn't start")
        XCTAssertTrue(app.buttons["document \(newCard)"].exists && !app.buttons["document \(passport)"].exists, "The list isn't of this folder")
        app.buttons["Done"].tap()
        XCTAssertTrue(reveal(app.buttons["category Immigration"]), "The folders didn't come back")
    }

    func testAKeyDocumentGrowsIntoItsPage() {
        let card = app.buttons["card \(passport)"]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "No passport card")
        XCTAssertFalse(app.collectionViews.buttons["card \(passport)"].exists, "The card is in a list")
        card.tap()
        let focused = app.buttons["focused card"]
        XCTAssertTrue(focused.waitForExistence(timeout: 5), "The card didn't open")
        keepScreenshot("Card open")

        // The button next to a field copies it: the row reads "Copied" for a moment.
        let copy = app.buttons["copy Surname"]
        XCTAssertTrue(reveal(copy), "No surname field")
        copy.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Surname copied'")).firstMatch.waitForExistence(timeout: 3), "No sign the surname was copied")

        goBack()
        XCTAssertTrue(focused.waitForNonExistence(timeout: 5), "Back didn't close the card")
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))

        // A tap on the open card puts it back too.
        card.tap()
        XCTAssertTrue(focused.waitForExistence(timeout: 5), "The card didn't open again")
        focused.tap()
        XCTAssertTrue(focused.waitForNonExistence(timeout: 5), "Tapping the card didn't put it back")
        XCTAssertTrue(card.waitForExistence(timeout: 5) && card.isHittable, "The card isn't back in the deck")
    }

    func testDraggingAFolderReordersTheFolders() {
        let folders = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'category '"))
        XCTAssertTrue(folders.firstMatch.waitForExistence(timeout: 5), "No folders")
        func order() -> [String] { folders.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }.map(\.identifier) }
        let before = order()
        XCTAssertGreaterThan(before.count, 2)
        let first = app.buttons[before[0]], name = first.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 30))

        // A hold without a move changes nothing, and doesn't open the folder.
        name.press(forDuration: 0.8)
        XCTAssertFalse(app.buttons["back"].waitForExistence(timeout: 1), "A hold opened the folder")
        XCTAssertEqual(order(), before)

        name.press(forDuration: 0.6, thenDragTo: name.withOffset(CGVector(dx: 0, dy: 62)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let expected = [before[1], before[0]] + before.dropFirst(2), end = Date().addingTimeInterval(4)
        while Date() < end, order() != expected { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(order(), expected, "The folder didn't go under the next one")
        keepScreenshot("Folders reordered")

        // A tap still opens it, and the order is there after a new launch.
        app.buttons[before[0]].coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 30)).tap()
        XCTAssertTrue(app.buttons["back"].waitForExistence(timeout: 5), "The folder didn't open")
        app.terminate()
        app.launch()
        XCTAssertTrue(folders.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(order(), expected, "The new order wasn't kept")

        // Back as it was, for the other tests.
        let other = app.buttons[before[1]].coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 30))
        other.press(forDuration: 0.6, thenDragTo: other.withOffset(CGVector(dx: 0, dy: 62)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let back = Date().addingTimeInterval(4)
        while Date() < back, order() != before { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(order(), before)
    }

    func testDraggingACardReordersTheDeck() {
        // The sample vault has one Key document in use: pin the medical exam too.
        app.buttons["More"].tap()
        tap(app.buttons["edit key documents"])
        tap(app.buttons["pin key document"])
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Medical exam'")).firstMatch)
        while !app.navigationBars["Vault"].exists, app.navigationBars.firstMatch.buttons.firstMatch.exists { app.navigationBars.firstMatch.buttons.firstMatch.tap() }
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'card '"))
        let pinned = app.buttons["card \(exam)"]
        XCTAssertTrue(pinned.waitForExistence(timeout: 5), "The exam didn't join the deck")
        XCTAssertGreaterThanOrEqual(cards.count, 2)
        keepScreenshot("Deck with two cards")
        let top = cards.element(boundBy: 0)
        let topID = top.identifier
        let start = top.frame.minY
        // Touch and hold the top card, then drag it below the next one.
        top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
            .press(forDuration: 0.6, thenDragTo: top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).withOffset(CGVector(dx: 0, dy: 90)))
        let moved = app.buttons[topID]
        let end = Date().addingTimeInterval(3)
        while Date() < end, moved.frame.minY <= start + 1 { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertGreaterThan(moved.frame.minY, start + 20, "The top card didn't move down the deck")
        keepScreenshot("Deck reordered")

        // A card opens alone: the other card lies at the bottom.
        let other = app.buttons["card \(passport)"]
        pinned.tap()
        let focused = app.buttons["focused card"]
        XCTAssertTrue(focused.waitForExistence(timeout: 5), "The card didn't open")
        XCTAssertTrue(other.waitForNonExistence(timeout: 3), "Another card shows with the open one")
        keepScreenshot("One card open")
        goBack()
        XCTAssertTrue(focused.waitForNonExistence(timeout: 5))
        XCTAssertTrue(other.waitForExistence(timeout: 5), "The other card didn't come back")
    }

    func testSearchIsNotInTheToolbar() {
        // Pull down to search, or use the menu. The toolbar has only More and +.
        XCTAssertFalse(app.buttons["search documents"].exists, "The toolbar still has a search button")
        XCTAssertFalse(app.searchFields.firstMatch.exists, "The search field shows before you ask for it")
    }

    func testPullingDownOpensSearch() {
        let window = app.windows.firstMatch
        // Start the pull on a card: the cards' touch-and-hold mustn't stop the Vault from scrolling.
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'card '")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), "Pulling down didn't show search")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Pulling down didn't put the keyboard up for search")
        keepScreenshot("Pulled down to search")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5), "Cancel didn't close the search")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "The keyboard stayed")
    }

    func testPullingDownOnTheFoldersOpensSearch() {
        let window = app.windows.firstMatch
        XCTAssertTrue(app.buttons["category Identity"].waitForExistence(timeout: 5))
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Pulling down didn't put the keyboard up for search")
    }

    func testPersonalInformationIsATabNotAVaultRow() {
        // Personal has its own tab, so the Vault doesn't list it too.
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Personal information'")).firstMatch
        XCTAssertFalse(row.waitForExistence(timeout: 2), "The Vault still shows a Personal information row")
        app.tabBars.buttons["Personal"].tap()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Vault"].tap()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))
    }

    /// The first source button on screen ("Open Passport" or "Sources: 3 documents"). The other tab's
    /// Personal rows stay loaded off screen and match too, so only one you can tap counts.
    private func visibleSource(timeout: TimeInterval = 5) -> XCUIElement? {
        let query = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open ' OR label BEGINSWITH 'Sources:'"))
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if let match = query.allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }) { return match }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        return nil
    }

    func testPersonalInformationCopiesAndOpensTheSource() {
        app.tabBars.buttons["Personal"].tap()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 5))

        // Tapping a value copies it: the row reads "Copied" for a moment.
        let surname = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Surname'")).firstMatch
        XCTAssertTrue(surname.waitForExistence(timeout: 5), "No surname row")
        surname.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Surname copied'")).firstMatch.waitForExistence(timeout: 3), "No sign the surname was copied")
        keepScreenshot("Surname copied")

        // The document button opens the document the value comes from, or a menu of them.
        // The other tab keeps its own rows, off screen: use the one on this screen.
        guard let source = visibleSource() else { return XCTFail("No document button") }
        let isMenu = source.label.hasPrefix("Sources:")
        source.tap()
        if isMenu {
            keepScreenshot("Source menu")
            let item = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Passport'")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 3), "The menu doesn't list the passport")
            item.tap()
        }
        XCTAssertTrue(app.navigationBars["Personal"].waitForNonExistence(timeout: 5), "The document didn't open")
        keepScreenshot("Source document on the field")
        goBack()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 5), "Back didn't return to Personal")
    }

    func testTheVaultIsTheFirstTabAndPersonalCopies() {
        let tabs = app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(Array(tabs.prefix(2)), ["Vault", "Personal"], "The tabs are in another order: \(tabs)")
        app.tabBars.buttons["Personal"].tap()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 5))

        // Tapping a value copies it: "Copied" shows on the row for a moment.
        let surname = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Surname'")).firstMatch
        XCTAssertTrue(surname.waitForExistence(timeout: 5), "No surname row")
        surname.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Copied'")).firstMatch.waitForExistence(timeout: 3), "The row doesn't say Copied")
        keepScreenshot("Personal tab, surname copied")

        // The source on the right opens the document the value comes from.
        guard let source = visibleSource() else { return XCTFail("No source") }
        let isMenu = source.label.hasPrefix("Sources:")
        source.tap()
        if isMenu {
            let item = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Passport'")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 3), "The menu doesn't list the passport")
            item.tap()
        }
        XCTAssertTrue(app.navigationBars["Personal"].waitForNonExistence(timeout: 5), "The document didn't open")
        goBack()
        XCTAssertTrue(app.navigationBars["Personal"].waitForExistence(timeout: 5), "Back didn't return to Personal")
    }

    func testSearchResultsAndExpiredDocumentsOpen() {
        app.openSearch()
        app.searchFields.firstMatch.typeText("EAD")
        // The 2024 card is in use. The 2022 one was renewed, and a search finds it too.
        let new = app.buttons["document \(newCard)"], old = app.buttons["document \(oldCard)"]
        XCTAssertTrue(new.waitForExistence(timeout: 5), "The search didn't find the card")
        XCTAssertTrue(old.exists, "The search didn't find the card before it")
        XCTAssertTrue(app.buttons["category Health"].waitForNonExistence(timeout: 3), "A folder without a match still shows")
        keepScreenshot("Search results")
        for card in [new, old] {
            card.tap()
            XCTAssertTrue(app.buttons["open file"].waitForExistence(timeout: 5), "A search result didn't open")
            goBack()
            XCTAssertTrue(card.waitForExistence(timeout: 5), "Back didn't return to the results")
        }
    }

    func testSelectModeSelectsInsteadOfOpening() {
        app.buttons["More"].tap()
        app.buttons["Select"].tap()
        XCTAssertTrue(app.navigationBars["Select documents"].waitForExistence(timeout: 5), "Select mode didn't start")
        app.buttons["document \(passport)"].tap()
        XCTAssertTrue(app.navigationBars["1 selected"].waitForExistence(timeout: 5), "Tapping a row in Select mode didn't select it")
        XCTAssertFalse(app.buttons["open file"].exists, "Tapping a row in Select mode opened it")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Vault"].waitForExistence(timeout: 5))
        // Out of Select mode, the passport is a card again, and a tap opens it.
        tap(app.buttons["card \(passport)"])
        XCTAssertTrue(app.buttons["focused card"].waitForExistence(timeout: 5), "After Select mode, the card didn't open")
    }

    func testTimelineShowsOnlyYourDocuments() {
        app.tabBars.buttons["Timeline"].tap()
        XCTAssertTrue(app.buttons["List"].waitForExistence(timeout: 5), "The timeline didn't open")
        // Mei's EAD cards are hers: her status isn't on Li's timeline.
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'EAD'")).firstMatch.waitForExistence(timeout: 3),
                       "A family member's status shows on your timeline")
    }

    // MARK: Helpers

    /// Scrolls until the element is on screen. Rows further down aren't made until they're near, and the
    /// document page's list scrolls on its own below the page preview, so each list gets a turn.
    @discardableResult
    private func reveal(_ element: XCUIElement) -> Bool {
        if element.waitForExistence(timeout: 3), element.isHittable { return true }
        for _ in 0..<6 {
            app.swipeUp()
            if element.exists, element.isHittable { return true }
        }
        // A swipe flings past lazy rows, so the lists are dragged a little at a time.
        // Down first, then back up, since the swipes above can fling a list past it to the end.
        for list in app.collectionViews.allElementsBoundByIndex where list.isHittable {
            for (from, to) in [(0.8, 0.45), (0.45, 0.8)] {
                for _ in 0..<12 {
                    if element.exists, element.isHittable { return true }
                    list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                        .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
                }
            }
        }
        return element.exists && element.isHittable
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(reveal(element), "Couldn't find \(element)", file: file, line: line)
        element.tap()
    }

    private func openFolder(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["category \(name)"], file: file, line: line)
        XCTAssertTrue(app.buttons["folder menu"].waitForExistence(timeout: 5), "\(name) didn't open", file: file, line: line)
    }

    private func openPaper(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["document \(name)"], file: file, line: line)
        XCTAssertTrue(app.buttons["open file"].waitForExistence(timeout: 5), "\(name) didn't open", file: file, line: line)
    }

    /// One step back in the Vault, which has its own Back button. On other screens, the one of the system.
    private func goBack() {
        let back = app.buttons["back"].firstMatch
        if back.exists { back.tap() } else { app.navigationBars.firstMatch.buttons.firstMatch.tap() }
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension XCUIApplication {
    /// Opens the Vault's search from its menu.
    func openSearch() {
        buttons["More"].tap()
        buttons["Search"].tap()
        XCTAssertTrue(searchFields.firstMatch.waitForExistence(timeout: 5), "No search field")
        XCTAssertTrue(keyboards.firstMatch.waitForExistence(timeout: 5), "The keyboard didn't come up")
    }
}
