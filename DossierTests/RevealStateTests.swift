import Foundation
import SwiftData
import Testing
@testable import Dossier

/// The numbers that a document's page shows in full.
@MainActor
struct RevealStateTests {
    private let context: ModelContext
    private let document: SourceDocument
    private let number: Fact

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
        document = SourceDocument(contentHash: "passport", fileName: "passport.pdf", kind: .passport, title: "Passport", engine: .onDevice, pageCount: 1)
        context.insert(document)
        // Sealed with the ordinary key: a test has no Face ID, and says itself what the number is.
        number = Fact(
            key: .documentNumber, sealedValue: try Sealer.shared.seal("X1234821", sensitive: false),
            sealedHint: try Sealer.shared.seal("4821", sensitive: false), status: .verified, check: .mrz, page: 1
        )
        number.document = document
        context.insert(number)
    }

    @Test func aNumberThatChangedDoesntShowItsOldValue() throws {
        let reveal = RevealState(), before = DocumentPage(document)
        reveal.show([number.sealedValue: "X1234821"])
        #expect(reveal.value(for: before.main[0]) == "X1234821" && reveal.value(for: number) == "X1234821")

        // You correct a digit in the middle, so its last four stay the same.
        number.sealedValue = try Sealer.shared.seal("X1294821", sensitive: false)
        let after = DocumentPage(document)
        #expect(after != before && after.numbers != before.numbers, "The page is drawn again")
        #expect(after.main[0].masked == before.main[0].masked)
        #expect(reveal.value(for: after.main[0]) == nil && reveal.value(for: number) == nil, "Masked until the new one is open")
    }

    @Test func aSecondReadingShowsWithItsNumber() throws {
        number.sealedAlternate = try Sealer.shared.seal("X1234827", sensitive: false)
        number.status = .needsReview
        number.check = .conflict
        let reveal = RevealState(), page = DocumentPage(document)
        #expect(page.numbers.count == 2 && page.main[0].alternate == nil)
        reveal.show([number.sealedValue: "X1234821", try #require(number.sealedAlternate): "X1234827"])
        #expect(reveal.alternate(for: page.main[0]) == "X1234827")
    }

    @Test func numbersOnAPageGoWhenTheCheckEnds() {
        let reveal = RevealState(), page = DocumentPage(document)
        reveal.show([number.sealedValue: "X1234821"])
        #expect(reveal.isUnlocked)
        // With the app lock off, Dossier never locks: leaving it ends the check.
        VaultSession.shared.end()
        #expect(!reveal.isUnlocked && reveal.numbers.isEmpty)
        #expect(reveal.value(for: page.main[0]) == nil)
    }

    @Test func aPageThatIsGoneIsntKeptForItsNumbers() {
        weak var gone: RevealState?
        do {
            let reveal = RevealState()
            reveal.show([number.sealedValue: "X1234821"])
            gone = reveal
        }
        #expect(gone == nil)
    }
}
