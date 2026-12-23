import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What a search in the Vault finds.
@MainActor
struct VaultSearchTests {
    private let context: ModelContext

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    @discardableResult
    private func add(_ hash: String, _ kind: DocumentKind, title: String, in place: LibraryPlacement? = nil) -> SourceDocument {
        let document = SourceDocument(contentHash: hash, fileName: "\(hash).pdf", kind: kind, title: title, engine: .privateCloudCompute, pageCount: 1)
        context.insert(document)
        document.placement = place
        return document
    }

    @discardableResult
    private func add(_ key: FactKey, _ value: String, label: String? = nil, to document: SourceDocument, status: FactStatus = .verified) throws -> Fact {
        // Sealed with the ordinary key, numbers too: a test has no Face ID.
        let fact = Fact(
            key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false),
            sealedHint: key.isSensitive ? try Sealer.shared.seal(String(value.suffix(4)), sensitive: false) : nil,
            status: status, check: .pageText, page: 1
        )
        fact.label = label
        fact.document = document
        context.insert(fact)
        return fact
    }

    /// The hashes of the documents that a search for `query` finds.
    private func find(_ query: String, in documents: [SourceDocument]) async -> Set<String> {
        let found = await SearchText.make(documents.map(SearchText.Source.init)).documents(with: query)
        return Set(documents.filter { found.contains($0.persistentModelID) }.map(\.contentHash))
    }

    @Test func aSearchGoesThroughWhatYouCanRead() async throws {
        let passport = add("scan-7", .passport, title: "Passport", in: LibraryPlacement(person: "Zoë", category: "Identity", folder: "Passports", name: "Zoë · Passport"))
        try add(.placeOfBirth, "Straßburg", to: passport)
        try add(.documentNumber, "X1234821", to: passport)
        try add(.surname, "OLDNAME", to: passport, status: .superseded)
        let record = add("record", .other, title: "Health record")
        try add(.detail, "O positive", label: "Blood type", to: record)
        let documents = [passport, record]

        #expect(await find("PASSPORT", in: documents) == ["scan-7"], "The title, whatever the case")
        #expect(await find("scan-7.pdf", in: documents) == ["scan-7"], "The file's name")
        #expect(await find("identity", in: documents) == ["scan-7"], "Its place in the library")
        #expect(await find("zoë", in: documents) == ["scan-7"], "Whose it is")
        #expect(await find("blood", in: documents) == ["record"], "A field's name")
        #expect(await find("O pos", in: documents) == ["record"], "A field's value")
        #expect(await find("straßburg", in: documents) == ["scan-7"])
        #expect(await find("zoe", in: documents) == [], "An accent counts, as before")
        #expect(await find("4821", in: documents) == [], "Numbers stay hidden, their last digits too")
        #expect(await find("document number", in: documents) == [])
        #expect(await find("oldname", in: documents) == [], "A value that isn't used any more")
        #expect(await find("record.pdfHealth", in: documents) == [], "A match never runs from one value into the next")
    }

    @Test func aSearchFollowsTheDocuments() async throws {
        let record = add("record", .other, title: "Health record")
        let doctor = try add(.detail, "Dr. Rossi", label: "Doctor", to: record)
        let search = VaultSearch()
        search.update([record])
        search.begin()
        await search.find("rossi")
        #expect(search.found == [record.persistentModelID])
        await search.find("ross and")
        #expect(search.found == [], "Nothing found isn't the same as no search")

        doctor.sealedValue = try Sealer.shared.seal("Dr. Bianchi", sensitive: false)
        let changes = search.changes
        search.documentsChanged()
        #expect(search.changes == changes + 1, "The field searches again")
        await search.find("bianchi")
        #expect(search.found == [record.persistentModelID])

        let letter = add("letter", .other, title: "Letter to Dr. Bianchi")
        search.update([letter, record])
        await search.find("bianchi")
        #expect(search.found == [letter.persistentModelID, record.persistentModelID])
        await search.find("")
        #expect(search.found == nil, "Every document shows again")
    }

    @Test func theKeyboardWaitsForTheField() async throws {
        let search = VaultSearch()
        search.update([add("record", .other, title: "Health record")])
        let window = try showWhatMoves { CGSize(width: 0, height: search.isOpen ? 100 : 0) }
        defer { window.isHidden = true }
        search.open()
        #expect(search.isOpen && !search.isReady, "The field is still on its way")
        for _ in 0..<100 where !search.isReady { try await Task.sleep(for: .milliseconds(20)) }
        #expect(search.isReady && search.takesKeyboard())
        #expect(!search.takesKeyboard(), "Not again when you come back from a document")
        search.end()
        #expect(!search.isOpen && !search.isReady)
    }

    @Test func aPullOpensTheSearchWhenYouLetGo() {
        let pull = SearchPull()
        pull.isHeld = true
        pull.update(40)
        #expect(!pull.isFar)
        pull.update(90)
        #expect(pull.isFar && !pull.opensSearch, "Your finger is still down")
        pull.isHeld = false
        #expect(pull.opensSearch)
        pull.update(-3)
        #expect(pull.distance == 0 && !pull.opensSearch)
    }

    @Test func aFastScrollToTheTopOpensNothing() {
        let pull = SearchPull()
        pull.update(-1)
        pull.update(90)
        #expect(!pull.isFar && !pull.opensSearch, "The Vault goes past its top by itself")
        pull.isHeld = true
        pull.update(95)
        pull.isHeld = false
        #expect(pull.opensSearch, "You caught it there and let go")
    }

    @Test func aQuickPullOpensTheSearch() {
        let pull = SearchPull()
        pull.update(-1)
        pull.update(0)
        pull.rest()
        pull.isHeld = true
        pull.update(40)
        pull.isHeld = false
        #expect(!pull.opensSearch)
        pull.update(80)
        #expect(pull.opensSearch, "Your finger is gone, but it gave the Vault this speed")
    }

    @Test func whatASearchReadGoesWithTheSearch() async throws {
        let record = add("record", .other, title: "Health record")
        let search = VaultSearch()
        search.update([record])
        search.begin()
        await search.find("health")
        #expect(search.found?.count == 1)
        search.end()
        #expect(search.found == nil && VaultReader.searchText == nil)
        let changes = search.changes
        search.documentsChanged()
        #expect(search.changes == changes, "Without a search, a change reads nothing")
    }
}
