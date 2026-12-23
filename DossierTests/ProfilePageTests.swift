import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What each row of Personal information says, and where it leads.
@MainActor
@Suite(.serialized)
struct ProfilePageTests {
    private let context: ModelContext
    private let maker = ProfilePageMaker()

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    private func add(_ hash: String, _ kind: DocumentKind, title: String) -> SourceDocument {
        let document = SourceDocument(contentHash: hash, fileName: "\(hash).pdf", kind: kind, title: title, engine: .privateCloudCompute, pageCount: 1)
        context.insert(document)
        return document
    }

    @discardableResult
    private func add(_ key: FactKey, _ value: String, label: String? = nil, of person: (Relation, String)? = nil, to document: SourceDocument) throws -> Fact {
        // Sealed with the ordinary key, numbers too: nothing here opens them, and a test has no Face ID.
        let fact = Fact(
            key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false),
            sealedHint: key.isSensitive ? try Sealer.shared.seal(String(value.suffix(4)), sensitive: false) : nil,
            status: .verified, check: .pageText, page: 1
        )
        fact.label = label
        fact.relationRaw = person?.0.rawValue
        fact.sealedPersonName = try person.map { try Sealer.shared.seal($0.1, sensitive: false) }
        fact.fingerprint = key.isSensitive ? Data(value.utf8.reversed()) : nil
        if key.isDate { fact.plainDate = SimpleDate(iso: value)?.date }
        fact.document = document
        context.insert(fact)
        return fact
    }

    /// The page after what was just changed. Another test can save a vault of its own while this one is read, and
    /// the read then stops: so it's asked for again, but not forever.
    private func page(when isReady: (ProfilePage) -> Bool) async -> ProfilePage {
        for _ in 0..<50 {
            NotificationCenter.default.post(name: ModelContext.didSave, object: context)
            await maker.update(in: context)
            if isReady(maker.page) { break }
        }
        return maker.page
    }

    @Test func rowsAreReadyToDraw() async throws {
        let passport = add("passport", .passport, title: "Passport"), visa = add("visa", .visa, title: "Visa")
        let surname = try add(.surname, "LI", to: passport)
        try add(.surname, "Li", to: visa)
        try add(.dateOfBirth, "1988-03-14", to: passport)
        try add(.issueDate, "2019-05-02", to: passport)
        try add(.documentNumber, "X1234821", to: passport)
        try add(.detail, "175 cm", label: "Height", to: passport)
        try add(.detail, "EMMA LI", label: "Name", of: (.child, "Emma Li"), to: visa)

        let page = await page { !$0.standard.isEmpty }
        #expect(page.standard.map(\.title) == ["Identity", "Numbers"], "No heading without a value: there's no address")
        #expect(page.standard[0].items.map(\.key) == [.surname, .dateOfBirth])

        let name = try #require(page.item(.surname))
        #expect(name.value == .text("LI") && name.status == "2 documents agree" && name.badge == .agreed)
        #expect(name.sourceLabel == "2 documents" && name.sources.map(\.title) == ["Passport", "Visa"] && name.sources.allSatisfy(\.agrees))
        #expect(name.sources[0].id == passport.persistentModelID && name.sources[0].fact == surname.persistentModelID)
        #expect(name.sources.map(\.note) == ["LI · Issued 2 May 2019", "Li"])

        let birth = try #require(page.item(.dateOfBirth))
        #expect(birth.value == .text("14 Mar 1988") && birth.stored == "1988-03-14" && birth.usDate == "03/14/1988" && birth.isMonospaced)
        #expect(birth.sourceLabel == "1 document" && birth.status == "From Passport" && birth.badge == nil)

        #expect(page.more.map(\.label) == ["Height"] && page.more[0].value == .text("175 cm") && page.more[0].key == nil)
        #expect(page.family.map(\.title) == ["Child · Emma Li"] && page.family[0].items.map(\.value) == [.text("EMMA LI")])
    }

    @Test func numbersStaySealed() async throws {
        let passport = add("passport", .passport, title: "Passport")
        let fact = try add(.documentNumber, "X1234821", to: passport)
        let page = await page { !$0.standard.isEmpty }
        let number = try #require(page.item(.passportNumber))
        #expect(number.value == .number(SealedNumber(sealed: fact.sealedValue, hint: fact.sealedHint)) && number.stored == nil)
        #expect(number.sources.map(\.note) == ["•••• •• 4821"])
        #expect(page.hasNumbers)
        #expect(!String(describing: page).contains("X1234821"))
    }

    @Test func readingsThatDifferAreThereToChooseFrom() async throws {
        let passport = add("passport", .passport, title: "Passport"), visa = add("visa", .visa, title: "Visa")
        try add(.surname, "LI", to: passport)
        try add(.surname, "LEE", to: visa)
        var page = await page { $0.item(.surname) != nil }
        var name = try #require(page.item(.surname))
        #expect(name.needsChoice && name.badge == .question && name.status == "Documents disagree")
        #expect(Set(name.choices.map(\.stored)) == ["LI", "LEE"] && Set(name.choices.map(\.sources)) == ["Passport", "Visa"])

        try Profile.setOverride("LEE", for: .surname, in: context)
        page = await self.page { $0.item(.surname)?.isEdited == true }
        name = try #require(page.item(.surname))
        #expect(!name.needsChoice && name.value == .text("LEE") && name.status == "Edited by you" && name.sourceLabel == "Edited" && name.badge == nil)
    }

    @Test func aDetailLeadsToEveryDocumentThatShowsIt() async throws {
        let older = add("older", .other, title: "Health record"), newer = add("newer", .other, title: "Insurance card")
        newer.ingestedAt = older.ingestedAt.addingTimeInterval(60)
        let first = try add(.detail, "O+", label: "Blood type", to: older), second = try add(.detail, "A+", label: "BLOOD TYPE", to: newer)

        var page = await page { !$0.more.isEmpty }
        let detail = page.more[0]
        #expect(page.more.count == 1 && detail.value == .text("A+") && detail.badge == .question, "The newest document's reading")
        #expect(detail.status == "Documents differ · showing Insurance card")
        #expect(detail.sources.map(\.agrees) == [true, false] && detail.sources.map(\.title) == ["Insurance card", "Health record"])
        #expect(detail.deletionNote.hasPrefix("It’s removed from the 2 documents"))
        #expect(maker.facts(of: detail) == [second, first])

        context.delete(first)
        try context.save()
        page = await self.page { $0.more.first?.sources.count == 1 }
        #expect(page.more[0].status == "From Insurance card" && page.more[0].deletionNote.hasPrefix("It’s removed from Insurance card"))
        #expect(maker.facts(of: page.more[0]) == [second])
    }
}
