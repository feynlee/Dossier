import Foundation
import SwiftData
import Testing
@testable import Dossier

/// Reading a document again, and replacing it with a newer one: what you had isn't lost.
@MainActor
struct ReadingAgainTests {
    private let context: ModelContext
    private let importer = ImportCoordinator()

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    /// The Linux stand-ins have no key for numbers.
    nonisolated private static let sealsNumbers = (try? Sealer.shared.seal("1", sensitive: true)) != nil

    // MARK: Made-up documents

    private func reading(
        _ kind: DocumentKind, _ fields: [FactKey: String], travel: [(String, String, String)] = [], details: [String: String] = [:]
    ) -> DocumentReading {
        DocumentReading(
            kind: kind.rawValue, title: kind.displayName,
            fields: fields.sorted { $0.key.sortOrder < $1.key.sortOrder }
                .map { ReadField(key: $0.key.rawValue, value: $0.value, page: 1, confidence: "high") },
            contents: [],
            details: details.map { ReadDetail(person: "holder", personName: "", label: $0.key, value: $0.value, page: 1, confidence: "high", isNumber: "no") },
            travel: travel.map { ReadTravelEvent(date: $0.0, kind: $0.1, port: $0.2) }
        )
    }

    /// One page that shows every value of the reading.
    private func pages(_ reading: DocumentReading) -> [ReadPage] {
        let lines = reading.fields.map(\.value) + reading.details.map(\.value) + reading.travel.map { "\($0.date) \($0.kind) \($0.port)" }
        return [ReadPage(image: nil, lines: lines, boxes: [], barcodes: [])]
    }

    /// Reads a file that is new, or the file of a document that's in the vault already.
    @discardableResult
    private func read(_ reading: DocumentReading, as hash: String, into existing: SourceDocument? = nil, with importer: ImportCoordinator? = nil) throws -> SourceDocument {
        let document = existing ?? SourceDocument.pending(fileName: "\(hash).pdf", bookmark: Data(hash.utf8))
        if existing == nil { context.insert(document) }
        try (importer ?? self.importer).save(reading, engine: .privateCloudCompute, pages: pages(reading), hash: hash, info: nil, into: document, context: context)
        return document
    }

    private func value(_ key: FactKey, of document: SourceDocument) -> String? { document.fact(key).flatMap { VaultReader.value(of: $0) } }

    private let lease: [FactKey: String] = [.address: "88 Pine Ave, Seattle, WA 98101", .leaseStartDate: "2025-02-01", .leaseEndDate: "2026-01-31"]

    // MARK: Reading again

    @Test func whatWasReadStaysWhenTheKeyCannotBeRead() throws {
        let document = try read(reading(.lease, lease), as: "lease")
        let locked = ImportCoordinator(sealer: Sealer(keys: VaultKeys(isRefused: true)))
        #expect(throws: (any Error).self) { try read(reading(.lease, lease), as: "new pages", into: document, with: locked) }
        #expect(document.facts.count == 3 && value(.leaseEndDate, of: document) == "2026-01-31")
        #expect(document.contentHash == "lease", "It isn't taken for a document that shows the new pages")
    }

    @Test func aCorrectionStaysWhenTheSameFileIsReadAgain() throws {
        let document = try read(reading(.lease, lease, details: ["Landlord": "Uma Olsen"]), as: "lease")
        let end = try #require(document.fact(.leaseEndDate)), landlord = try #require(document.facts.first { $0.key == .detail })
        FactEditor.confirm(end, value: "2026-06-30", context: context)
        FactEditor.confirm(landlord, value: "Uma Olson", context: context)

        // The same misreading, and the landlord isn't found this time.
        try read(reading(.lease, lease), as: "lease", into: document)
        #expect(value(.leaseEndDate, of: document) == "2026-06-30" && document.fact(.leaseEndDate)?.check == .userConfirmed)
        #expect(document.fact(.leaseEndDate)?.plainDate == SimpleDate(iso: "2026-06-30")?.date)
        #expect(document.facts.count == 4 && document.facts.first { $0.key == .detail }.flatMap { VaultReader.value(of: $0) } == "Uma Olson")
        #expect(!document.needsReview)
    }

    @Test func aConfirmedValueIsCheckedAgainOnlyWhenTheNewFileSaysSomethingElse() throws {
        let document = try read(reading(.lease, lease), as: "lease")
        for fact in document.facts { FactEditor.confirm(fact, value: nil, context: context) }

        var longer = lease
        longer[.leaseEndDate] = "2027-01-31"
        try read(reading(.lease, longer), as: "lease, pages edited", into: document)
        #expect(document.fact(.address)?.check == .userConfirmed && document.fact(.leaseStartDate)?.check == .userConfirmed, "They say the same")
        #expect(value(.leaseEndDate, of: document) == "2027-01-31" && document.fact(.leaseEndDate)?.status == .needsReview)
    }

    @Test(.enabled(if: sealsNumbers)) func aNumberYouConfirmedIsCheckedAgainOnANewFile() throws {
        let passport: [FactKey: String] = [.surname: "OLSEN", .documentNumber: "X1234567", .expiryDate: "2031-05-01"]
        let document = try read(reading(.passport, passport), as: "passport")
        let number = try #require(document.fact(.documentNumber))
        FactEditor.confirm(number, value: "X7234567", context: context)

        try read(reading(.passport, passport), as: "passport", into: document)
        #expect(document.fact(.documentNumber)?.check == .userConfirmed, "The same pages")
        try read(reading(.passport, passport), as: "passport, scanned again", into: document)
        #expect(document.fact(.documentNumber)?.status == .needsReview, "Whether it's the number you corrected can't be seen without Face ID")
    }

    @Test func theDayItWasAddedStays() throws {
        let document = try read(reading(.lease, lease), as: "lease")
        let added = Date(timeIntervalSince1970: 1_700_000_000)
        document.ingestedAt = added
        try read(reading(.lease, lease), as: "lease", into: document)
        #expect(document.ingestedAt == added)
        try read(reading(.lease, lease), as: "a new file", into: document)
        #expect(document.ingestedAt > added, "It has the latest details now")
    }

    @Test func aDocumentThatTurnsOutToBeAnotherKindGetsAnotherPlace() throws {
        let document = try read(reading(.other, [.surname: "OLSEN"]), as: "scan")
        let other = LibraryPlacement(person: "Uma", category: "Other", folder: "Documents", name: "Uma · Card")
        document.placement = other
        try read(reading(.other, [.surname: "OLSEN"]), as: "scan", into: document)
        #expect(document.placement == other)
        try read(reading(.passport, [.surname: "OLSEN"]), as: "scan", into: document)
        #expect(document.placement == nil, "The library puts it with the passports")

        LibraryOrganizer.setYourPlacement(other, for: document)
        try read(reading(.visa, [.surname: "OLSEN"]), as: "scan", into: document)
        #expect(document.placement == other, "You put it there")
    }

    @Test func aReadingThatFailsKeepsTheOneBefore() throws {
        let document = try read(reading(.lease, lease), as: "lease")
        document.state = .reading
        importer.couldNotRead(document, hash: "lease", wasAsked: false, "Reading stopped.")
        #expect(document.state == .ready && document.facts.count == 3)
        document.state = .reading
        importer.couldNotRead(document, hash: "lease", wasAsked: true, "Reading stopped.")
        #expect(document.state == .failed && document.failureReason == "Reading stopped.", "You asked, so you're told")
        document.state = .reading
        importer.couldNotRead(document, hash: "edited", wasAsked: false, "Reading stopped.")
        #expect(document.state == .failed, "Its file isn't the one that was read")

        let new = SourceDocument.pending(fileName: "New.pdf", bookmark: Data())
        context.insert(new)
        importer.couldNotRead(new, hash: "new", wasAsked: false, "Reading stopped.")
        #expect(new.state == .failed)
    }

    // MARK: Travel history

    private let trips = [("2025-03-01", "departure", "SEA"), ("2025-03-20", "arrival", "SEA"), ("2025-08-02", "departure", "SFO")]
    private let uma: [FactKey: String] = [.surname: "OLSEN", .givenNames: "UMA", .dateOfBirth: "1990-04-05"]

    private func destinations(_ document: SourceDocument) -> [String] {
        document.travel.filter { !$0.isArrival }.sorted { VaultReader.open($0.sealedDate)! < VaultReader.open($1.sealedDate)! }
            .map { $0.sealedDestination.flatMap { VaultReader.open($0) } ?? "" }
    }

    private func setDestination(_ place: String, on day: String, of document: SourceDocument) throws {
        let event = try #require(document.travel.first { !$0.isArrival && VaultReader.open($0.sealedDate) == day })
        event.sealedDestination = try Sealer.shared.seal(place, sensitive: false)
    }

    @Test func whereYouWentStaysWithTheTrip() throws {
        let document = try read(reading(.i94, uma, travel: trips), as: "history")
        try setDestination("Oslo", on: "2025-03-01", of: document)
        try read(reading(.i94, uma, travel: trips), as: "history", into: document)
        #expect(destinations(document) == ["Oslo", ""])

        // A newer history replaces it.
        let newer = try read(reading(.i94, uma, travel: trips + [("2025-08-30", "arrival", "SFO"), ("2025-12-01", "departure", "SEA")]), as: "newer history")
        importer.classify(newer, among: [document, newer])
        #expect(newer.state == .awaitingDecision && newer.decision == .update)
        importer.resolve(newer, with: .replace, context: context)
        #expect(destinations(newer) == ["Oslo", "", ""])
    }

    @Test func anotherPersonsTravelHistoryIsNotAnUpdateOfYours() throws {
        let yours = try read(reading(.i94, uma, travel: trips), as: "yours")
        let theirs = try read(reading(.i94, [.surname: "OLSEN", .givenNames: "NILS", .dateOfBirth: "1988-01-02"], travel: trips), as: "theirs")
        importer.classify(theirs, among: [yours, theirs])
        #expect(theirs.state == .ready && theirs.decision == nil)

        var short = uma
        short[.givenNames] = "UMA K"
        let updated = try read(reading(.i94, short, travel: trips), as: "updated")
        importer.classify(updated, among: [yours, theirs, updated])
        #expect(updated.decision == .update && updated.relatedHash == "yours")
    }

    // MARK: Replacing

    private func lease(_ hash: String, until end: String) throws -> SourceDocument {
        try read(reading(.lease, lease.merging([.leaseEndDate: end]) { $1 }), as: hash)
    }

    @Test func theNewFileTakesTheOldOnesPlace() throws {
        let old = try lease("old lease", until: "2026-01-31")
        LibraryOrganizer.setYourPlacement(LibraryPlacement(person: "Household", category: "Home", folder: "Pine Ave", name: "The lease"), for: old)
        old.remindersOff = true
        KeyDocuments.update { $0.add("old lease") }
        defer { KeyDocuments.update { $0.remove("new lease", kind: .other); $0.remove("old lease", kind: .other) } }

        let new = try lease("new lease", until: "2026-07-31"), third = try lease("third lease", until: "2027-01-31")
        importer.classify(new, among: [old])
        importer.classify(third, among: [old])
        #expect(new.relatedHash == "old lease" && third.relatedHash == "old lease")

        importer.resolve(new, with: .replace, context: context)
        #expect(new.isReady && old.isGone)
        #expect(new.placementIsYours && new.libraryFolder == "Pine Ave" && new.remindersOff)
        #expect(KeyDocuments.current.pinned.contains("new lease") && !KeyDocuments.current.mentions("old lease"))
        #expect(third.state == .awaitingDecision && third.relatedHash == "new lease", "It's compared with the one in the vault")
    }

    @Test func aCopyThatWaitedForARemovedDocumentIsRead() throws {
        let copy = SourceDocument.pending(fileName: "Copy.pdf", bookmark: Data("copy".utf8))
        context.insert(copy)
        copy.state = .awaitingDecision
        copy.decisionRaw = "duplicate"
        copy.relatedHash = "gone"
        importer.resolve(copy, with: .useNewFile, context: context)
        #expect(copy.state != .ready, "Nothing was read from it yet")
        #expect(copy.decision == nil && copy.relatedHash == nil)
    }

    /// A document can also go without the importer: "Remove document" on one whose file is missing does that.
    @Test func aFileDoesNotWaitForADocumentThatIsGone() throws {
        let old = try lease("old lease", until: "2026-01-31"), new = try lease("new lease", until: "2026-07-31")
        importer.classify(new, among: [old])
        let copy = SourceDocument.pending(fileName: "Copy.pdf", bookmark: Data("copy".utf8))
        context.insert(copy)
        copy.state = .awaitingDecision
        copy.decisionRaw = "duplicate"
        copy.relatedHash = "old lease"
        importer.stopWaitingForRemoved([old, new, copy])
        #expect(new.state == .awaitingDecision && copy.state == .awaitingDecision, "The old one is still there")

        context.delete(old)
        try context.save()
        importer.stopWaitingForRemoved([new, copy])
        #expect(new.state == .ready && new.decision == nil && new.relatedHash == nil)
        #expect(copy.state == .queued && copy.decision == nil)
    }

    /// "Read All Again" reads every document. It must not choose for you between a document and its copy.
    @Test func readingAllAgainLeavesAnOpenQuestionOpen() throws {
        let old = try lease("old lease", until: "2026-01-31")
        old.bookmark = Data("old".utf8)
        let copy = SourceDocument.pending(fileName: "Copy.pdf", bookmark: Data("copy".utf8))
        context.insert(copy)
        copy.state = .awaitingDecision
        copy.decisionRaw = "duplicate"
        copy.relatedHash = "old lease"
        importer.reread([old, copy], context: context, preferPrivateCloud: false)
        importer.cancel()
        #expect(old.state == .queued)
        #expect(copy.state == .awaitingDecision && copy.decision == .duplicate)
        importer.reread([copy], fields: .standard, context: context, preferPrivateCloud: false)
        importer.cancel()
        #expect(copy.state == .awaitingDecision && copy.ownFields == nil)
    }
}
