import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What the Vault shows for a small made-up vault.
@MainActor
struct VaultLibraryTests {
    private let context: ModelContext

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    /// A date this many days from now.
    private func day(_ offset: Int) -> SimpleDate { SimpleDate(utc: .now.addingTimeInterval(Double(offset) * 86_400)) }

    @discardableResult
    private func add(
        _ hash: String, _ kind: DocumentKind, title: String? = nil, person: String = "Li", in place: (String, String)? = nil,
        dates: [FactKey: SimpleDate] = [:], text: [FactKey: String] = [:], status: FactStatus = .verified
    ) throws -> SourceDocument {
        let title = title ?? kind.displayName
        let document = SourceDocument(contentHash: hash, fileName: "\(hash).pdf", kind: kind, title: title, engine: .privateCloudCompute, pageCount: 1)
        context.insert(document)
        if let place { document.placement = LibraryPlacement(person: person, category: place.0, folder: place.1, name: "\(person) · \(title) \(hash)") }
        for (key, value) in dates.map({ ($0, $1.iso) }) + text.map({ ($0, $1) }) {
            // Sealed with the ordinary key, numbers too: nothing here opens them, and a test has no Face ID.
            let fact = Fact(
                key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false),
                sealedHint: key.isSensitive ? try Sealer.shared.seal(String(value.suffix(4)), sensitive: false) : nil,
                status: status, check: .pageText, page: 1
            )
            fact.plainDate = dates[key]?.date
            fact.document = document
            context.insert(fact)
        }
        return document
    }

    private func library(_ documents: [SourceDocument], keys: KeyDocuments = KeyDocuments()) -> VaultLibrary {
        VaultLibraryMaker().library(of: documents, keys: keys.json, categories: "")
    }

    @Test func aRenewedPassportLeavesTheWalletAndGoesLast() throws {
        let old = try add("old", .passport, in: ("Identity", "Passports"), dates: [.issueDate: day(-4000), .expiryDate: day(400)])
        let new = try add("new", .passport, in: ("Identity", "Passports"), dates: [.issueDate: day(-30), .expiryDate: day(3600)])
        let library = library([old, new])
        #expect(library.cards.map(\.hash) == ["new"])
        #expect(library.current.map(\.hash) == ["new"] && library.ended.map(\.hash) == ["old"])
        #expect(library.ended[0].subtitle == "Renewed · ended \(day(-30).display)" && library.ended[0].tone == .renewed)

        let folder = try #require(library.folders.first)
        #expect(folder.category == "Identity" && folder.count == 2)
        #expect(folder.papers.map(\.hash) == ["new", "old"], "The one in use comes first")
        #expect(folder.papers.map(\.subtitle) == ["Li · Until \(day(3600).display)", "Li · Renewed"])
        #expect(folder.papers.map(\.badge) == [.verified, .renewed])
        #expect(folder.ends == nil, "The new one has years to go")
        #expect(VaultPaper.hashes(inPayload: ["new\nold", "new"]) == ["new", "old", "new"])
    }

    @Test func factsThatWereReadBeforeGiveTheSameLibrary() async throws {
        let documents = [
            try add("passport", .passport, in: ("Identity", "Passports"), dates: [.expiryDate: day(60)], text: [.surname: "LI", .documentNumber: "X1"]),
            try add("lease", .lease, person: LibraryPlacement.household, in: ("Home", "Leases"), dates: [.leaseEndDate: day(-30)], status: .needsReview),
        ]
        try context.save()
        VaultFacts.forget()
        let alone = library(documents)
        for _ in 0..<5 {
            _ = await VaultFacts.read(documents)
            #expect(library(documents) == alone)
        }
        #expect(alone.cards.map(\.holder) == ["LI"])
        #expect(alone.folders.map(\.category) == ["Identity", "Home"] && alone.folders[1].papers[0].badge == .review)
    }

    @Test func aFolderSaysWhenTheNextOfItsDocumentsEnds() throws {
        let lease = try add("lease", .lease, person: LibraryPlacement.household, in: ("Home", "Leases"), dates: [.leaseStartDate: day(-800), .leaseEndDate: day(-430)])
        let visa = try add("visa", .visa, in: ("Immigration", "Visas"), dates: [.expiryDate: day(60)])
        let card = try add("card", .employmentAuthorization, in: ("Immigration", "EAD cards"), dates: [.expiryDate: day(20)])
        let library = library([lease, visa, card])
        #expect(library.folders.map(\.category) == ["Immigration", "Home"], "Folders go in the order of your categories")
        #expect(library.folders.map(\.ends) == [day(20).dayAndMonth, nil], "The first one that ends. One that ended doesn't count")
        let papers = library.folders[0].papers
        let paper = try #require(papers.first { $0.hash == "visa" })
        #expect(paper.badge == .expiring && paper.tone == .warning && paper.subtitle == "Li · Until \(day(60).display)")
        #expect(library.folders[1].papers[0].subtitle == "Expired", "The household's documents don't say whose they are")
        #expect(library.folder(with: visa.persistentModelID)?.category == "Immigration")
    }

    @Test func aFullFolderHasHeadings() throws {
        let cards = try (0..<4).map { try add("card\($0)", .employmentAuthorization, in: ("Immigration", "EAD cards"), dates: [.expiryDate: day(400 * $0 - 500)]) }
        let visas = try (0..<2).map { try add("visa\($0)", .visa, in: ("Immigration", "Visas"), dates: [.expiryDate: day(900 + $0)]) }
        let few = try #require(library(cards + visas).folders.first)
        #expect(few.parts.map(\.name) == [""], "Headings only take room when you see all papers at once")
        let ended = few.papers.map(\.badge.isEnded)
        #expect(ended == [false, false, false, false, true, true], "The ended ones go last, whatever kind they are")

        let last = try add("visa2", .visa, in: ("Immigration", "Visas"))
        let more = try #require(library(cards + visas + [last]).folders.first)
        #expect(Set(more.parts.map(\.name)) == ["EAD cards", "Visas"] && more.parts.map(\.papers.count).sorted() == [3, 4])
        #expect(more.papers == more.parts.flatMap(\.papers), "The papers go in the order of the headings")
        let found = more.showing(Set(visas.map(\.persistentModelID)))
        #expect(Set(found.papers.map(\.hash)) == ["visa0", "visa1"] && found.count == 2)
    }

    @Test func documentsThatNeedYouAreListed() throws {
        let copy = try add("copy", .passport)
        copy.state = .awaitingDecision
        copy.decisionRaw = "duplicate"
        let gone = try add("gone", .visa, in: ("Immigration", "Visas"))
        gone.sourceMissing = true
        let kept = try add("kept", .visa, in: ("Immigration", "Visas"))
        kept.sourceMissing = true
        kept.missingAcknowledged = true
        let unsure = try add("unsure", .lease, in: ("Home", "Leases"), text: [.address: "88 Pine Ave"], status: .needsReview)
        let library = library([gone, copy, kept, unsure])
        #expect(library.notices.map(\.title) == ["Two files for the same passport", "File removed: Visa"])
        #expect(library.unplaced.map(\.hash) == ["copy"])
        let withoutFile = try #require(library.folder(with: gone.persistentModelID)?.papers.first { $0.hash == "gone" })
        #expect(withoutFile.bookmark == nil && withoutFile.subtitle == "Li · File removed")
        #expect(library.current.last?.subtitle == "1 field needs a look")
    }

    @Test func cardsKeepNumbersSealed() throws {
        let passport = try add("p", .passport, in: ("Identity", "Passports"), dates: [.expiryDate: day(900)], text: [.documentNumber: "X00004821", .givenNames: "LI", .surname: "SAMPLE"])
        let exam = try add("exam", .other, title: "Medical exam", in: ("Health", "Exams"))
        var keys = KeyDocuments()
        keys.add("exam")
        let library = library([passport, exam], keys: keys)
        #expect(library.cards.map(\.title) == ["Medical exam · Li", "Passport · Li"])
        let card = try #require(library.cards.last)
        #expect(card.holder == "LI SAMPLE" && card.expires == day(900).display && !card.isExpiring)
        let sealed = try #require(passport.fact(.documentNumber)?.sealedValue)
        guard case .number(let number) = try #require(card.number) else { Issue.record("The number is open"); return }
        #expect(number.sealed == sealed)
        #expect(VaultReader.shown(number) == "•••• •• 4821", "No Face ID check is in use, so only its end shows")
    }

    @Test func aCopySaysTheSameAsItsDocument() throws {
        for (index, kind) in DocumentKind.allCases.enumerated() {
            let dates: [FactKey: SimpleDate] = [
                .issueDate: day(-900), .validFrom: day(-800), .leaseStartDate: day(-700), .residentSince: day(-600), .noticeDate: day(-500),
                .expiryDate: day(100 * index - 300), .validUntil: day(-10), .leaseEndDate: day(20), .admitUntil: day(30),
            ]
            let document = try add("d\(index)", kind, in: ("Other", "All"), dates: index == 3 ? [.noticeDate: day(-5)] : dates)
            let item = VaultItem(document)
            let facts = document.libraryFacts
            #expect(item.badge == document.badge)
            #expect(item.hasBeenRead == document.hasBeenRead)
            #expect(item.entry == document.lifecycleEntry)
            #expect([item.period.from, item.period.until, item.period.single] == [facts.from, facts.until, facts.date])
        }
    }

    @Test func theLibraryIsMadeAgainOnlyAfterAChange() throws {
        let documents = [try add("a", .visa, in: ("Immigration", "Visas")), try add("b", .lease)]
        let maker = VaultLibraryMaker()
        let first = maker.library(of: documents, keys: "", categories: "")
        #expect(maker.library(of: documents, keys: "", categories: "") == first)
        documents[1].state = .reading
        #expect(maker.library(of: documents, keys: "", categories: "").unplaced.first?.subtitle == "Reading…")
    }
}
