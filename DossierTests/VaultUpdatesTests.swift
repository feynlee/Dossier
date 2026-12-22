import Foundation
import Observation
import SwiftData
import Synchronization
import Testing
@testable import Dossier

/// What AutoFill, Files and Siri have of the vault: written again when it would change, and only then.
@MainActor
@Suite(.serialized)
struct VaultUpdatesTests {
    private let context: ModelContext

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
    private func add(_ key: FactKey, _ value: String, to document: SourceDocument) throws -> Fact {
        let fact = Fact(key: key, sealedValue: try sealed(value), sealedHint: nil, status: .verified, check: .pageText, page: 1)
        fact.document = document
        context.insert(fact)
        return fact
    }

    private func sealed(_ value: String) throws -> Data { try Sealer.shared.seal(value, sensitive: false) }

    /// Another test can save a vault of its own while this one is being read, and the read then stops.
    private func untilDone<Result>(_ read: () async -> Result?) async -> Result {
        while true {
            if let result = await read() { return result }
        }
    }

    // MARK: The signature

    @Test func aChangeThatAutoFillOrSiriShowsChangesTheSignature() async throws {
        let passport = add("passport", .passport, title: "Passport"), lease = add("lease", .lease, title: "Lease")
        let surname = try add(.surname, "LI", to: passport)
        try add(.address, "88 Pine Ave", to: lease)
        var overrides: [ProfileOverride] = []
        let day = SimpleDate(iso: "2026-05-04")!
        func signature(_ documents: [SourceDocument]? = nil, on other: SimpleDate? = nil) async -> Int {
            await untilDone { await VaultPublisher.signature(of: documents ?? [passport, lease], overrides: overrides, day: other ?? day) }
        }

        var last = await signature()
        #expect(await signature() == last)
        #expect(await signature([lease, passport]) == last, "The order of the documents says nothing")
        passport.sourceMissing = true
        passport.bookmark = Data([1])
        passport.fileModifiedAt = .now
        #expect(await signature() == last, "Nor does where the file is")

        func changes(_ what: Comment, _ change: () throws -> Void) async throws {
            try change()
            let now = await signature()
            #expect(now != last, what)
            last = now
        }
        try await changes("A corrected value") { surname.sealedValue = try sealed("LEE") }
        try await changes("A value to check") { surname.status = .needsReview }
        try await changes("A confirmed one") {
            surname.status = .verified
            surname.check = .userConfirmed
        }
        try await changes("Whose document it is") {
            passport.placement = LibraryPlacement(person: "Mei", category: "Identity", folder: "Passports", name: "Mei · Passport")
        }
        try await changes("A document that is being read again") { lease.state = .reading }
        try await changes("A new fact") { try add(.givenNames, "WEI", to: passport) }
        try await changes("A trip") {
            let trip = TravelEvent(sealedDate: try sealed("2024-02-03"), isArrival: true, sealedPort: try sealed("SEA"))
            trip.document = passport
            context.insert(trip)
        }
        try await changes("A value you edited") {
            overrides = [ProfileOverride(key: ProfileKey.surname.rawValue, sealedValue: try sealed("LI"), isSensitive: false)]
        }
        #expect(await signature([passport]) != last, "A removed document")
        #expect(await signature(on: SimpleDate(iso: "2026-05-05")) != last, "Another day: a trip you're on got longer")
    }

    // MARK: Facts read before

    @Test func theProfileUsesTheFactsThatWereRead() async throws {
        let passport = add("passport", .passport, title: "Passport")
        let surname = try add(.surname, "LI", to: passport)
        try add(.expiryDate, "2029-03-14", to: passport)
        let facts = await untilDone { await VaultFacts.read([passport]) }
        let names = { Profile.build(documents: [passport], overrides: []).entry(.surname)?.value }
        #expect(facts.use(names) == "LI")

        surname.status = .superseded
        #expect(facts.use(names) == "LI", "They were read once, before this")
        #expect(names() == nil, "And serve nothing else")

        NotificationCenter.default.post(name: ModelContext.didSave, object: context)
        #expect(facts.use(names) == nil, "After a save, a fact that was read can be gone")
    }

    @Test func oneReadServesWhatComesNextUntilSomethingIsSaved() async throws {
        let passport = add("passport", .passport, title: "Passport"), lease = add("lease", .lease, title: "Lease")
        let surname = try add(.surname, "LI", to: passport)
        func save() throws {
            try context.save()
            NotificationCenter.default.post(name: ModelContext.didSave, object: context)
        }
        func isReused(for documents: [SourceDocument]) -> Bool { VaultFacts.reuse(for: documents) { VaultFacts.inUse != nil } }
        /// Another test can save between the read and the use, so this tries more than once.
        func isReusedAfterARead(of documents: [SourceDocument]) async -> Bool {
            for _ in 0..<50 {
                _ = await VaultFacts.read(documents)
                if isReused(for: documents) { return true }
            }
            return false
        }

        try save()
        #expect(!isReused(for: [passport, lease]))
        #expect(await isReusedAfterARead(of: [passport, lease]))
        #expect(VaultFacts.inUse == nil, "Only inside")

        surname.status = .needsReview
        try save()
        #expect(!isReused(for: [passport, lease]), "A fact changed")

        #expect(await isReusedAfterARead(of: [passport]))
        #expect(!isReused(for: [passport, lease]), "The lease wasn't read")

        #expect(await isReusedAfterARead(of: [passport, lease]))
        VaultReader.memoryWarning()
        #expect(!isReused(for: [passport, lease]))
    }

    /// A view that gets facts that were read before doesn't see one of them change by itself.
    @Test func aViewIsDrawnAgainAfterASave() async throws {
        let passport = add("passport", .passport, title: "Passport")
        try add(.surname, "LI", to: passport)
        try context.save()
        let isDrawnAgain = Mutex(false)
        for _ in 0..<50 where !isDrawnAgain.withLock({ $0 }) {
            _ = await VaultFacts.read([passport])
            withObservationTracking {
                _ = VaultLibraryMaker().library(of: [passport], keys: "", categories: "")
            } onChange: {
                isDrawnAgain.withLock { $0 = true }
            }
            NotificationCenter.default.post(name: ModelContext.didSave, object: context)
            await Task.yield()
        }
        #expect(isDrawnAgain.withLock { $0 })
    }

    @Test func aStoppedReadGivesNothing() async {
        let passport = add("passport", .passport, title: "Passport")
        let read = Task { await VaultFacts.read([passport]) == nil }
        read.cancel()
        #expect(await read.value)
    }

    // MARK: Siri

    @Test func theFactsForSiriStayOnlyWhileTheyAreRight() async throws {
        let passport = add("passport", .passport, title: "Passport")
        let nationality = try add(.nationality, "CHN", to: passport)
        try context.save()
        func says(_ value: String, _ knowledge: Knowledge) -> Bool {
            knowledge.topics.contains { $0.current?.value.text == value }
        }
        defer { VaultReader.stopKeepingValues() }

        VaultReader.stopKeepingValues()
        let locked = await untilDone { await KnowledgeSnapshot.prepare(in: context) }
        #expect(says("CHN", locked))
        #expect(VaultReader.knowledge == nil, "Nothing stays while Dossier is locked")

        VaultReader.startKeepingValues()
        _ = await untilDone { await KnowledgeSnapshot.prepare(in: context) }
        #expect(VaultReader.knowledge != nil)
        #expect(says("CHN", try KnowledgeSnapshot.knowledge(in: context)))

        nationality.sealedValue = try sealed("SWE")
        try context.save()
        NotificationCenter.default.post(name: ModelContext.didSave, object: context)
        let changed = try KnowledgeSnapshot.knowledge(in: context)
        #expect(says("SWE", changed) && !says("CHN", changed), "A question after a save gets the new value")

        VaultReader.memoryWarning()
        #expect(VaultReader.knowledge == nil)
        _ = try KnowledgeSnapshot.knowledge(in: context)
        #expect(VaultReader.knowledge != nil)
        VaultReader.stopKeepingValues()
        #expect(VaultReader.knowledge == nil, "And it goes when Dossier locks")
    }

    // MARK: Files

    @Test func filesShowsPlacedDocumentsWithAFile() {
        let day = Date(timeIntervalSince1970: 1_700_000_000), later = day.addingTimeInterval(60)
        let place = { LibraryPlacement(person: "Mei", category: "Immigration", folder: "EAD cards", name: $0) }
        let sources = LibraryPublisher.sources([
            .init(hash: "a", fileName: "scan.PDF", placement: place("EAD card"), added: day, modified: later, bookmark: Data([1])),
            .init(hash: "b", fileName: "scan", placement: place("Old card"), added: day, modified: nil, bookmark: Data([2])),
            .init(hash: "c", fileName: "gone.pdf", placement: place("Gone"), added: day, modified: nil, bookmark: nil),
        ])
        #expect(sources.map(\.entry.name) == ["EAD card.pdf", "Old card"])
        #expect(sources.map(\.entry.path) == Array(repeating: ["Mei", "Immigration", "EAD cards"], count: 2))
        #expect(sources.map(\.entry.modified) == [later, day])
        #expect(sources.map(\.bookmark) == [Data([1]), Data([2])])
    }
}
