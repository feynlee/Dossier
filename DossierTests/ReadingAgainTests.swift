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
        let lines = reading.fields.map(\.value) + reading.details.map(\.value) + reading.contents.map(\.value) + reading.travel.map { "\($0.date) \($0.kind) \($0.port)" }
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

    private func detail(_ label: String, of document: SourceDocument) -> Fact? { document.facts.first { $0.label == label } }

    /// The reading, with your own value next to it: "2027-01-31, yours 2026-06-30".
    private func question(_ fact: Fact?) -> String? {
        guard let fact, fact.status == .needsReview, fact.check == .differsFromYours else { return nil }
        return "\(VaultReader.value(of: fact) ?? "-"), yours \(VaultReader.alternate(of: fact, context: nil) ?? "-")"
    }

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

    /// A lease whose end date and landlord were read wrong, and that you corrected.
    private func correctedLease() throws -> SourceDocument {
        let document = try read(reading(.lease, lease, details: ["Landlord": "Uma Olsen"]), as: "lease")
        FactEditor.confirm(try #require(document.fact(.leaseEndDate)), value: "2026-06-30", context: context)
        FactEditor.confirm(try #require(detail("Landlord", of: document)), value: "Uma Olson", context: context)
        return document
    }

    @Test func aCorrectionThatIsNotFoundOnAnEditedFileStaysForYouToCheck() throws {
        let document = try correctedLease()
        document.fact(.leaseEndDate)?.setCrop(page: 1, rect: CGRect(x: 0, y: 0.4, width: 1, height: 0.1))
        try read(reading(.lease, [.address: "88 Pine Ave, Seattle, WA 98101"]), as: "lease, a page removed", into: document)

        let end = try #require(document.fact(.leaseEndDate)), landlord = try #require(detail("Landlord", of: document))
        #expect(VaultReader.value(of: end) == "2026-06-30" && VaultReader.value(of: landlord) == "Uma Olson")
        #expect(end.status == .needsReview && landlord.status == .needsReview)
        #expect(end.cropPage == nil, "Something else can be in that place now")
        #expect(document.fact(.leaseStartDate) == nil, "You didn't confirm it")

        FactEditor.confirm(end, value: nil, context: context)
        #expect(end.status == .verified && end.check == .userConfirmed)
    }

    @Test func aCorrectionStaysWhenTheEditedPagesSayWhatTheySaid() throws {
        let document = try correctedLease()
        try read(reading(.lease, lease, details: ["Landlord": "Uma Olsen"]), as: "lease, a page turned", into: document)
        let end = try #require(document.fact(.leaseEndDate))
        #expect(VaultReader.value(of: end) == "2026-06-30" && end.status == .verified && end.check == .userConfirmed)
        #expect(end.plainDate == SimpleDate(iso: "2026-06-30")?.date)
        #expect(question(detail("Landlord", of: document)) == "Uma Olsen, yours Uma Olson", "What isn't among the main facts is compared one by one")
    }

    @Test func yourValueStaysNextToWhatTheEditedFileSays() throws {
        let document = try correctedLease()
        var other = lease
        func edit(_ hash: String, end: String?) throws {
            other[.leaseEndDate] = end
            try read(reading(.lease, other), as: hash, into: document)
        }
        try edit("second", end: "2027-01-31")
        #expect(question(document.fact(.leaseEndDate)) == "2027-01-31, yours 2026-06-30")
        #expect(document.fact(.leaseEndDate)?.plainDate == SimpleDate(iso: "2027-01-31")?.date)
        try edit("second", end: "2027-01-31")
        #expect(question(document.fact(.leaseEndDate)) == "2027-01-31, yours 2026-06-30", "The same file again")
        try edit("third", end: "2028-01-31")
        #expect(question(document.fact(.leaseEndDate)) == "2028-01-31, yours 2026-06-30", "You haven't chosen yet")
        try edit("fourth", end: nil)
        #expect(question(document.fact(.leaseEndDate)) == "2028-01-31, yours 2026-06-30")

        try edit("fifth", end: "2026-06-30")
        let end = try #require(document.fact(.leaseEndDate))
        #expect(end.check == .userConfirmed && end.status == .verified && end.sealedAlternate == nil, "It says what you said")
        #expect(end.plainDate == SimpleDate(iso: "2026-06-30")?.date)
    }

    @Test func yourSpellingStays() throws {
        let document = try read(reading(.other, [.surname: "OLSEN", .address: "88 PINE AVE, SEATTLE"]), as: "card")
        FactEditor.confirm(try #require(document.fact(.address)), value: "88 Pine Ave, Seattle", context: context)
        try read(reading(.other, [.surname: "OLSEN", .givenNames: "UMA", .address: "88 PINE AVE, SEATTLE"]), as: "card, sharper", into: document)
        #expect(value(.address, of: document) == "88 Pine Ave, Seattle" && document.fact(.address)?.check == .userConfirmed)
    }

    @Test func aNewNameIsNotReplacedByTheOneOnYourOtherDocuments() throws {
        let card = try read(reading(.other, [.surname: "OLSEN", .givenNames: "UMA"]), as: "card")
        let permit = try read(reading(.other, [.surname: "OLSEN", .givenNames: "UMA", .formType: "Permit"]), as: "permit")
        for document in [card, permit] { FactEditor.confirm(try #require(document.fact(.surname)), value: nil, context: context) }

        try read(reading(.other, [.surname: "BERG", .givenNames: "UMA"]), as: "card, new name", into: card)
        SharedConfirmation.apply(to: card, context: context)
        #expect(question(card.fact(.surname)) == "BERG, yours OLSEN")
        FactEditor.confirm(try #require(permit.fact(.surname)), value: "BERG", context: context)
        #expect(value(.surname, of: card) == "BERG" && card.fact(.surname)?.check == .userConfirmed, "You say it's the new name")
    }

    @Test(.enabled(if: sealsNumbers)) func aNumberYouConfirmedIsCheckedAgainOnANewFile() throws {
        var passport: [FactKey: String] = [.surname: "OLSEN", .documentNumber: "X1234567", .expiryDate: "2031-05-01"]
        let document = try read(reading(.passport, passport), as: "passport")
        FactEditor.confirm(try #require(document.fact(.documentNumber)), value: "X7234567", context: context)
        let yours = try #require(document.fact(.documentNumber)?.sealedValue)

        try read(reading(.passport, passport), as: "passport", into: document)
        #expect(document.fact(.documentNumber)?.check == .userConfirmed, "The same pages")
        try read(reading(.passport, passport), as: "passport, turned", into: document)
        #expect(document.fact(.documentNumber)?.sealedValue == yours && document.fact(.documentNumber)?.status == .verified, "They still say what you corrected")

        passport[.issueDate] = "2021-05-02"
        try read(reading(.passport, passport), as: "passport, scanned again", into: document)
        let number = try #require(document.fact(.documentNumber))
        #expect(number.sealedValue == yours && number.status == .needsReview, "Whether it's the number you corrected can't be seen without Face ID")

        passport[.documentNumber] = "X7654321"
        try read(reading(.passport, passport), as: "another passport", into: document)
        let other = try #require(document.fact(.documentNumber))
        #expect(other.check == .differsFromYours && other.sealedAlternate == yours && VaultReader.masked(other) == "•••• •• 4321")
    }

    @Test(.enabled(if: sealsNumbers)) func checkDigitsSayThatANumberIsRightButNotAName() throws {
        let zone = ["P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", "L898902C36UTO7408122F1204159ZE184226B<<<<<10"]
        func scan(_ hash: String, issued: String, into existing: SourceDocument? = nil) throws -> SourceDocument {
            let document = existing ?? SourceDocument.pending(fileName: hash, bookmark: Data())
            if existing == nil { context.insert(document) }
            let reading = reading(.passport, [.surname: "ERIKSSON", .documentNumber: "L898902C3", .expiryDate: "2012-04-15", .issueDate: issued])
            let pages = [ReadPage(image: nil, lines: reading.fields.map(\.value) + zone, boxes: [], barcodes: [])]
            try importer.save(reading, engine: .privateCloudCompute, pages: pages, hash: hash, info: nil, into: document, context: context)
            return document
        }
        let document = try scan("passport", issued: "2002-04-16")
        for (key, value) in [(FactKey.surname, "Eriksson-Ek"), (.expiryDate, "2013-04-15"), (.documentNumber, "L898902C8")] {
            FactEditor.confirm(try #require(document.fact(key)), value: value, context: context)
        }
        _ = try scan("new scan", issued: "2002-04-15", into: document)
        #expect(question(document.fact(.surname)) == "ERIKSSON, yours Eriksson-Ek")
        #expect(document.fact(.documentNumber)?.check == .mrz && document.fact(.documentNumber)?.status == .verified)
        #expect(value(.expiryDate, of: document) == "2012-04-15" && document.fact(.expiryDate)?.status == .verified)
    }

    @Test(.enabled(if: sealsNumbers)) func yourValueIsAsProtectedAsTheNewOne() throws {
        func policy(_ hash: String, _ value: String, isNumber: Bool, into existing: SourceDocument? = nil) throws -> SourceDocument {
            var reading = reading(.other, [:], details: ["Policy": value])
            if isNumber { reading.details[0].isNumber = "yes" }
            return try read(reading, as: hash, into: existing)
        }
        let document = try policy("policy", "PX 441 209", isNumber: false)
        FactEditor.confirm(try #require(detail("Policy", of: document)), value: "PX 441 208", context: context)
        _ = try policy("second", "PX 441 209", isNumber: true, into: document)
        let number = try #require(detail("Policy", of: document))
        #expect(number.isSensitive && number.check == .differsFromYours && VaultReader.masked(number) == "•••• •• 1209")
        #expect(number.sealedAlternate.map { VaultReader.open($0) == nil } == true, "Yours needs Face ID now")

        FactEditor.confirm(number, value: "PX 441 208", context: context)
        _ = try policy("third", "PX 441 200", isNumber: false, into: document)
        let later = try #require(detail("Policy", of: document))
        #expect(later.isSensitive && VaultReader.masked(later) == "•••• •• 1200" && later.sealedAlternate != nil)
    }

    @Test(.enabled(if: sealsNumbers)) func aNumberInARowIsSealed() throws {
        func row(_ section: String, _ label: String, _ value: String) -> ReadEntry {
            ReadEntry(section: section, label: label, value: value, page: 1, confidence: "high", isNumber: "no")
        }
        var record = reading(.other, [.surname: "OLSEN"], details: ["Phone": "206-555-0134", "Bank": "Olympic Bank, account 4821 9930 1123"])
        record.contents = [
            row("Family", "Ella", "987-65-4321 · Daughter"), row("Card 4111 1111 1111 1234", "Limit", "$2,480.00"),
            row("Vaccinations", "MMR", "2019-04-02 · Lot 1805029 · King County clinic"),
        ]
        let document = try read(record, as: "record")

        for (label, end) in [("Ella", "4321"), ("Bank", "1123")] {
            let number = try #require(detail(label, of: document))
            #expect(number.isSensitive && VaultReader.open(number.sealedValue) == nil && number.sealedContext == nil, "\(label)")
            #expect(VaultReader.masked(number) == "•••• •• \(end)")
        }
        for label in ["Phone", "Limit", "MMR"] { #expect(detail(label, of: document).flatMap { VaultReader.value(of: $0) } != nil, "\(label)") }
        #expect(detail("Limit", of: document)?.section == "Card •••• 1234", "Names of rows are plain text")
    }

    @Test func aLineThatShowsANumberIsNotKept() throws {
        let document = SourceDocument.pending(fileName: "Family.pdf", bookmark: Data())
        context.insert(document)
        let page = ReadPage(image: nil, lines: ["Ella Olsen  987-65-4321", "Phone 206-555-0134"], boxes: [], barcodes: [])
        try importer.save(
            reading(.other, [:], details: ["Daughter": "Ella Olsen", "Phone": "206-555-0134"]), engine: .privateCloudCompute,
            pages: [page], hash: "family", info: nil, into: document, context: context
        )
        let daughter = try #require(detail("Daughter", of: document)), phone = try #require(detail("Phone", of: document))
        #expect(daughter.sealedContext == nil && daughter.cropRevealsNumber)
        #expect(VaultReader.context(of: phone) == "Phone 206-555-0134" && !phone.cropRevealsNumber)
    }

    @Test(.enabled(if: sealsNumbers)) func numbersFromAnEarlierVersionAreSealed() async throws {
        let document = try read(reading(.other, [.surname: "OLSEN"], details: ["Ella": "Daughter", "Phone": "206-555-0134"]), as: "record")
        document.title = "Statement for account 4821 9930 1123"
        document.dismissedFields = [Fact.entryID(section: "Card 4111 1111 1111 1234", label: "Limit")]
        let ella = try #require(detail("Ella", of: document)), phone = try #require(detail("Phone", of: document))
        ella.sealedValue = try Sealer.shared.seal("987-65-4321 · Daughter", sensitive: false)
        ella.section = "Card 4111 1111 1111 1234"
        document.fact(.surname)?.sealedContext = try Sealer.shared.seal("OLSEN 987-65-4321", sensitive: false)
        FactEditor.markConfirmed(ella)

        try await importer.sealNumbers(context: context)
        #expect(ella.isSensitive && VaultReader.open(ella.sealedValue) == nil && VaultReader.masked(ella) == "•••• •• 4321")
        #expect(ella.check == .userConfirmed && ella.status == .verified)
        #expect(!phone.isSensitive && VaultReader.value(of: phone) == "206-555-0134")
        #expect(document.fact(.surname)?.sealedContext == nil && document.fact(.surname)?.cropNeedsFaceID == true)
        #expect(document.title == "Statement for account" && ella.section == "Card •••• 1234")
        #expect(document.dismissedFields == [Fact.entryID(section: "Card •••• 1234", label: "Limit")], "What you removed stays away")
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

    @Test func aNumberInTheTitleIsNotKept() throws {
        var statement = reading(.other, [.surname: "OLSEN"])
        statement.title = "Statement for account 4821 9930 1123"
        #expect(try read(statement, as: "statement").title == "Statement for account")
        statement.title = "4821 9930 1123"
        #expect(try read(statement, as: "another statement").title == DocumentKind.other.displayName)
    }

    @Test func aReadingThatFailsKeepsTheOneBefore() throws {
        let document = try read(reading(.lease, lease), as: "lease")
        document.state = .reading
        importer.couldNotRead(document, hash: "lease", wasAsked: false, "Reading stopped.")
        #expect(document.state == .ready && document.facts.count == 3)
        document.state = .reading
        importer.couldNotRead(document, hash: nil, wasAsked: false, "The file doesn’t open.")
        #expect(document.state == .ready, "Nothing says that the file changed")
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

    @Test func anEmptyReadingKeepsTheOneBefore() throws {
        let document = try read(reading(.lease, lease), as: "lease")
        let empty = reading(.other, [:])
        func keeps(_ reading: DocumentReading, hash: String = "lease", wasAsked: Bool = false) -> Bool {
            document.state = .reading
            return importer.keepsReading(of: document, insteadOf: reading, engine: .privateCloudCompute, hash: hash, wasAsked: wasAsked)
        }
        document.readVersion = 0
        #expect(keeps(empty) && document.state == .ready && document.facts.count == 3)
        #expect(document.readVersion == DocumentExtractor.readingVersion, "It isn't read again at each launch")
        #expect(!keeps(empty, wasAsked: true), "You asked for a new reading")
        #expect(!keeps(empty, hash: "edited"), "The file says something else now")
        #expect(!keeps(reading(.lease, [.leaseStartDate: "2023-06-01"])))
    }

    @Test func aDocumentStaysInUseUntilICloudDeliversItsFile() throws {
        let document = try read(reading(.lease, lease), as: "lease")
        #expect(importer.waitForFile(of: document, isOwnIdea: true, error: nil) && document.state == .ready)
        #expect(!importer.waitForFile(of: document, isOwnIdea: true, error: "No connection.") && document.state == .ready, "Not again before the next pass")

        importer.reread(document, context: context, preferPrivateCloud: false)
        importer.cancel()
        #expect(importer.waitForFile(of: document, isOwnIdea: false, error: nil) && document.state == .downloading)
        #expect(!importer.waitForFile(of: document, isOwnIdea: false, error: "No connection.") && document.state == .failed, "You asked, so you're told")
        #expect(document.failureReason == "iCloud couldn’t download it: No connection.")

        let new = SourceDocument.pending(fileName: "New.pdf", bookmark: Data())
        context.insert(new)
        #expect(importer.waitForFile(of: new, isOwnIdea: false, error: nil) && new.state == .downloading)
        #expect(!importer.waitForFile(of: new, isOwnIdea: false, error: "No connection.") && new.state == .failed)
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
