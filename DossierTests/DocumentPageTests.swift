import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import Dossier

/// Where the document page puts each field.
@MainActor
struct DocumentPageTests {
    private let context: ModelContext
    private let document: SourceDocument

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
        document = SourceDocument(contentHash: "record", fileName: "record.pdf", kind: .other, title: "Health record", engine: .privateCloudCompute, pageCount: 2)
        context.insert(document)
    }

    @discardableResult
    private func add(
        _ key: FactKey, _ value: String, label: String? = nil, of person: (Relation, String)? = nil, in section: String? = nil, at position: Int = 0,
        status: FactStatus = .verified, check: FactCheck = .pageText, alternate: String? = nil
    ) throws -> Fact {
        // Sealed with the ordinary key, numbers too: nothing here opens them, and a test has no Face ID.
        let fact = Fact(
            key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false),
            sealedHint: key.isSensitive ? try Sealer.shared.seal(String(value.suffix(4)), sensitive: false) : nil,
            status: status, check: check, page: 1
        )
        fact.label = label
        fact.relationRaw = person?.0.rawValue
        fact.sealedPersonName = try person.map { try Sealer.shared.seal($0.1, sensitive: false) }
        fact.section = section
        fact.position = position
        fact.sealedAlternate = try alternate.map { try Sealer.shared.seal($0, sensitive: false) }
        fact.document = document
        context.insert(fact)
        return fact
    }

    @Test func eachFieldHasOnePlace() throws {
        try add(.expiryDate, "2029-03-14")
        try add(.surname, "LI")
        try add(.detail, "175 cm", label: "Height")
        try add(.detail, "Dr. Rossi", label: "Doctor")
        try add(.detail, "Brown", label: "Eye colour")
        try add(.detail, "2019-05-01", label: "Date of birth", of: (.child, "Emma Li"))
        try add(.detail, "EMMA LI", label: "Name", of: (.child, "EMMA LI"))
        try add(.detail, "Dose 2", label: "Hepatitis B", in: "Vaccinations", at: 8)
        try add(.detail, "Negative", label: "TB test", in: "Lab results", at: 3)
        try add(.detail, "Dose 1", label: "MMR", in: "Vaccinations", at: 7)
        try add(.givenNames, "OLD NAME", status: .superseded)
        document.askedFieldsJSON = ReadingFields(fields: [AskedField(name: "Pets allowed"), AskedField(name: "doctor")]).json
        document.fieldSourceRaw = "rule:Health"

        let page = DocumentPage(document)
        #expect(page.main.map(\.key) == [.surname, .expiryDate], "The order of the detail screen, without a value that isn't used")
        #expect(page.askedTitle == "Health rule")
        #expect(page.asked.map(\.name) == ["Pets allowed", "doctor"], "In your order, found or not")
        #expect(page.asked.map(\.field?.value) == [nil, "Dr. Rossi"])
        #expect(page.details.map(\.label) == ["Eye colour", "Height"], "Not the one you asked for")
        #expect(page.sections.map(\.title) == ["Lab results", "Vaccinations"], "In the document's order")
        #expect(page.sections[1].fields.map(\.label) == ["MMR", "Hepatitis B"])
        #expect(page.family.count == 1 && page.family[0].title.hasPrefix("Child · "), "One person, however the name is written")
        #expect(page.family[0].fields.map(\.value) == ["EMMA LI", "2019-05-01"], "The name comes first")
        #expect(!page.needsFaceID && page.uncertainCount == 0 && page.strongestCheck == .pageText)
        #expect(page.row == nil, "It's ready, so the page doesn't show it as a row")
    }

    @Test func numbersStaySealed() throws {
        let number = try add(.documentNumber, "X1234821", check: .mrz)
        let page = DocumentPage(document)
        #expect(page.main[0].isNumber && page.main[0].value == nil && page.main[0].alternate == nil)
        #expect(page.main[0].masked == "•••• •• 4821")
        #expect(page.needsFaceID && page.strongestCheck == .mrz)
        #expect(page.field(number.persistentModelID) == page.main[0])
        #expect(!String(describing: page).contains("X1234821"))
    }

    @Test func aLineThatShowsANumberNeedsFaceID() throws {
        let name = try add(.surname, "LI")
        #expect(!DocumentPage(document).needsFaceID)
        name.cropRevealsNumber = true
        #expect(DocumentPage(document).needsFaceID)
    }

    @Test func twoReadingsThatDifferAreBothThere() throws {
        document.kindRaw = DocumentKind.driversLicense.rawValue
        let fact = try add(.expiryDate, "2029-03-14", status: .needsReview, check: .conflict, alternate: "2029-08-14")
        fact.setCrop(page: 2, rect: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.03))
        let page = DocumentPage(document), field = page.main[0]
        #expect(page.uncertainCount == 1 && field.isConflict)
        #expect(field.value == "2029-03-14" && field.alternate == "2029-08-14" && field.alternateSource == "From the licence barcode")
        #expect(field.spot == PageSpot(page: 2, rect: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.03)))
    }

    @Test func thePageIsTheSameUntilTheDocumentChanges() throws {
        let fact = try add(.surname, "LI", status: .needsReview)
        let page = DocumentPage(document)
        #expect(DocumentPage(document) == page)
        FactEditor.markConfirmed(fact)
        let confirmed = DocumentPage(document)
        #expect(confirmed != page && confirmed.uncertainCount == 0 && confirmed.main[0].check == .userConfirmed)
        document.state = .reading
        #expect(DocumentPage(document).row?.subtitle == "Reading…")
    }

    @Test func thePreviewOpensTheFileAgainAfterItsPagesChanged() {
        let bookmark = Data("a file".utf8)
        let waiting = PreviewFile.Version(bookmark: bookmark, hash: "\(SourceDocument.pendingPrefix)1")
        let read = PreviewFile.Version(bookmark: bookmark, hash: "one")
        #expect(read.hasPages(of: read) && read.hasPages(of: waiting), "Reading a new file doesn't change it")
        #expect(!PreviewFile.Version(bookmark: bookmark, hash: "two").hasPages(of: read), "Edit Pages wrote other pages")
        #expect(!PreviewFile.Version(bookmark: Data("another file".utf8), hash: "one").hasPages(of: read))
    }

    @Test func aFileThatCantBeFoundCountsAsAPDF() async {
        let file = await SourceFile.load(nil)
        #expect(file.isPDF && file.location == nil)
    }
}
