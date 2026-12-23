import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What Siri calls the documents of a household: whose each one is, and which passport "my passport" is.
struct DocumentNamingTests {
    typealias Source = DocumentNaming.Source
    let today = day("2026-12-22")

    static func day(_ iso: String) -> SimpleDate { SimpleDate(iso: iso)! }

    func source(
        _ id: String, _ kind: DocumentKind = .passport, title: String = "", person: String? = "Li", until: String? = nil,
        ended: String? = nil, hint: String? = nil, file: String = ""
    ) -> Source {
        Source(
            id: id, kind: kind, title: title, person: person,
            status: ended.map { .renewed(ended: Self.day($0)) } ?? .current,
            period: DocumentPeriod(until: until.map(Self.day)), hint: hint, fileName: file
        )
    }

    func names(_ sources: Source...) -> [NamedDocument] { DocumentNaming.names(sources, owner: "Li") }

    // MARK: Whose it is

    @Test func onlyYourOwnAndTheHouseholdsAreYours() {
        let named = names(
            source("mine"), source("hers", person: "Mei"), source("ours", .lease, person: LibraryPlacement.household), source("new", .visa, person: nil)
        )
        let titles = Dictionary(uniqueKeysWithValues: named.map { ($0.id, $0.title) })
        let phrases = Dictionary(uniqueKeysWithValues: named.map { ($0.id, $0.phrase) })
        #expect(titles == ["mine": "Passport", "hers": "Mei’s passport", "ours": "Lease", "new": "Visa"])
        #expect(phrases == ["mine": "your passport", "hers": "Mei’s passport", "ours": "your lease", "new": "your visa"], "Not sorted yet: yours until it is")
    }

    @Test func yoursInUseComeFirstAndEndedOnesLast() {
        let named = names(
            source("her old", person: "Mei", ended: "2020-01-01"), source("hers", person: "Mei", until: "2030-01-01"),
            source("my old", ended: "2019-03-14"), source("ours", .lease, person: LibraryPlacement.household), source("card", .driversLicense), source("mine")
        )
        #expect(named.map(\.id) == ["mine", "card", "ours", "hers", "my old", "her old"])
    }

    // MARK: Which one

    @Test func myPassportIsTheOneYouUse() {
        let named = names(source("2009", ended: "2019-03-14"), source("2019", until: "2029-03-14"))
        #expect(named.map(\.title) == ["Passport", "Old passport"])
        #expect(named[0].id == "2019" && named[0].synonyms.contains("my passport"))
        #expect(named[1].phrase == "your old passport" && named[1].synonyms.contains("my old passport"))
        #expect(!named[1].synonyms.contains("my passport"))
    }

    @Test func withNoneInUseItIsTheLastOneThatEnded() {
        let named = names(source("2009", ended: "2019-03-14"), source("2015", person: "Mei", ended: "2025-01-01"), source("2016", ended: "2026-03-14"))
        #expect(named.map(\.title) == ["Passport", "Old passport", "Mei’s passport"])
        #expect(named[0].id == "2016" && named[0].detail == "Ended 14 Mar 2026")
    }

    @Test func documentsWithTheSameNameAreToldApart() {
        let named = names(
            source("us", .visa, until: "2028-01-01"), source("eu", .visa, until: "2027-05-01"),
            source("a", .uscisNotice, hint: "4821"), source("b", .uscisNotice, hint: "7003"),
            source("front", .stateID, until: "2030-02-01", file: "front.pdf"), source("back", .stateID, until: "2030-02-01", file: "back.pdf")
        )
        let details = Dictionary(uniqueKeysWithValues: named.map { ($0.id, $0.detail) })
        #expect(details["us"] == "Expires 1 Jan 2028" && details["eu"] == "Expires 1 May 2027")
        #expect(details["a"] == "Number ends in 4821" && details["b"] == "Number ends in 7003")
        #expect(details["front"] == "Expires 1 Feb 2030 · front.pdf" && details["back"] == "Expires 1 Feb 2030 · back.pdf")
        #expect(Set(named.map { [$0.title, $0.detail ?? ""] }).count == named.count)
    }

    @Test func aTitleThatSaysWhoseItIsSaysItOnce() {
        let named = names(
            source("mine", .other, title: "Li’s birth certificate"), source("hers", .other, title: "Mei’s school record", person: "Mei"),
            source("card", .other, title: "Health insurance card", person: "Mei")
        )
        #expect(named.map(\.phrase) == ["your birth certificate", "Mei’s health insurance card", "Mei’s school record"])
        #expect(named.map(\.title) == ["Birth certificate", "Mei’s health insurance card", "Mei’s school record"])
    }

    // MARK: What Siri says

    @Test func saysWhoseNumberAndExpiryItIs() {
        let mine = names(source("mine"))[0], hers = names(source("hers", person: "Mei"))[0]
        #expect(mine.expiry(Self.day("2029-03-14"), today: today) == "Your passport expires 14 March 2029.")
        #expect(hers.expiry(Self.day("2020-03-14"), today: today) == "Mei’s passport expired 14 March 2020.")
        #expect(hers.expiry(today, today: today) == "Mei’s passport expires 22 December 2026.", "The last day counts")
        #expect(hers.number(endingIn: "4821", expiry: Self.day("2029-03-14"), today: today) == "Mei’s passport number ends in 4 8 2 1 and it expires 14 March 2029.")
        #expect(mine.number(endingIn: "", expiry: nil, today: today) == "Your passport number is in Dossier.")
    }

    @Test func shortNamesKeepTheirCapitals() {
        #expect(names(source("ead", .employmentAuthorization, person: "Mei"))[0].phrase == "Mei’s EAD card")
        #expect(names(source("i94", .i94))[0].phrase == "your I-94 record")
        #expect(names(source("card", .greenCard))[0].phrase == "your green card")
        #expect(names(source("card", .greenCard))[0].title == "Green card")
    }

    // MARK: Finding one by name

    @Test func findsTheClosestNameFirst() {
        let named = names(
            source("mine", until: "2029-03-14"), source("old", ended: "2019-03-14"), source("hers", person: "Mei"),
            source("ead", .employmentAuthorization, person: "Mei"), source("licence", .driversLicense)
        )
        let found = { (text: String) in DocumentNaming.matching(text, in: named).map(\.id) }
        #expect(found("passport") == ["mine", "hers", "old"])
        #expect(found("my passport") == ["mine", "hers", "old"])
        #expect(found("Mei's passport") == ["hers"] && found("mei passport") == ["hers"])
        #expect(found("old passport") == ["old"])
        #expect(found("work permit") == ["ead"] && found("driver’s license") == ["licence"])
        #expect(found("birth certificate").isEmpty)
        #expect(found("").count == named.count)
    }

    @Test func aDocumentsNumberIsItsOwn() {
        #expect(DocumentNaming.numberKeys(of: .i94) == [.i94Number], "An I-94 also shows the passport's number")
        #expect(DocumentNaming.numberKeys(of: .uscisNotice).first == .receiptNumber)
        #expect(DocumentNaming.numberKeys(of: .passport).first == .documentNumber)
    }

    // MARK: From the vault

    @MainActor @Test func readsTheNamesFromTheVault() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = ModelContext(container)
        func add(_ hash: String, _ kind: DocumentKind, person: String, folder: String, from: (FactKey, String), until: (FactKey, String)) {
            let document = SourceDocument(contentHash: hash, fileName: "\(hash).pdf", kind: kind, title: kind.displayName, engine: .onDevice, pageCount: 1)
            document.placement = LibraryPlacement(person: person, category: "Immigration", folder: folder, name: hash)
            context.insert(document)
            for (key, value) in [from, until] {
                let fact = Fact(key: key, sealedValue: Data(), sealedHint: nil, status: .verified, check: .pageText, page: 1)
                fact.plainDate = SimpleDate(iso: value)?.date
                fact.document = document
                context.insert(fact)
            }
        }
        add("mine", .passport, person: "Li", folder: "Passports", from: (.issueDate, "2019-03-14"), until: (.expiryDate, "2029-03-14"))
        add("licence", .driversLicense, person: "Li", folder: "Licences", from: (.issueDate, "2023-02-11"), until: (.expiryDate, "2027-02-11"))
        add("2022", .employmentAuthorization, person: "Mei", folder: "EAD cards", from: (.validFrom, "2022-05-01"), until: (.validUntil, "2024-04-30"))
        add("2024", .employmentAuthorization, person: "Mei", folder: "EAD cards", from: (.validFrom, "2024-05-01"), until: (.validUntil, "2028-04-30"))
        try context.save()

        let sources = VaultIntentData.namingSources(try context.fetch(FetchDescriptor<SourceDocument>()), today: today)
        let named = DocumentNaming.names(sources, owner: "Li")
        #expect(named.map(\.title) == ["Passport", "Driver’s licence", "Mei’s EAD card", "Mei’s old EAD card"])
        #expect(named.map(\.detail) == ["Expires 14 Mar 2029", "Expires 11 Feb 2027", "Expires 30 Apr 2028", "Ended 30 Apr 2024"])
    }
}

/// Siri takes ten shortcuts and 1,000 phrases from an app, and counts each phrase once for every name it can hold.
struct SiriPhrasesTests {
    static let source = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Dossier/Intents/DossierIntents.swift")

    // A test on an iPhone can't read the source.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: source.path))) func everyPhraseFits() throws {
        let code = try String(contentsOf: Self.source, encoding: .utf8)
        let phrases = code.components(separatedBy: "\n").flatMap { line in
            line.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 && $0.element.contains("\\(.applicationName)") }.map(\.element)
        }
        let facts = phrases.count { $0.contains("\\(\\.$fact)") }, documents = phrases.count { $0.contains("\\(\\.$document)") }
        #expect(facts > 0 && documents > 0 && phrases.count > facts + documents)
        let total = facts * SiriPhrases.facts + documents * SiriPhrases.documents + phrases.count - facts - documents
        #expect(total <= SiriPhrases.limit, "\(total) phrases")
        #expect(code.components(separatedBy: "AppShortcut(\n").count - 1 <= 10)
    }
}

/// Everybody who can read the iPhone's log can read what is public in it.
struct SiriLogTests {
    static let source = SiriPhrasesTests.source.deletingLastPathComponent().appending(path: "KnowledgeIntents.swift")

    // A test on an iPhone can't read the source.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: source.path))) func nothingFromTheDocumentsIsPublic() throws {
        let code = try String(contentsOf: Self.source, encoding: .utf8)
        let shown = code.components(separatedBy: "\\(").dropFirst().compactMap { part in
            part.range(of: ", privacy: .public)").map { String(part[..<$0.lowerBound]) }
        }
        #expect(Set(shown) == ["route", "answer.method.rawValue", "error.localizedDescription"])
    }
}

/// The knowledge layer says whose trips and facts it talks about.
struct KnowledgeSubjectTests {
    static func traveller(_ person: String, _ days: (String, String)...) -> KnowledgeDocument {
        KnowledgeDocument(
            id: "i94-\(person)", kind: .i94, title: "I-94 travel history", person: person,
            fields: [.surname: .plain("SAMPLE")], entries: [],
            travel: days.flatMap { out, back in
                [KnowledgeTravelRow(date: SimpleDate(iso: out)!, isArrival: false, port: "SEA"), KnowledgeTravelRow(date: SimpleDate(iso: back)!, isArrival: true, port: "SEA")]
            }
        )
    }

    static func passport(_ person: String) -> KnowledgeDocument {
        KnowledgeDocument(id: "passport-\(person)", kind: .passport, title: "Passport", person: person,
                          fields: [.expiryDate: .plain("2029-03-14")], entries: [], travel: [])
    }

    let knowledge = KnowledgeBuilder.build(
        [
            traveller("Li", ("2024-08-09", "2024-08-25")), passport("Li"),
            traveller("Mei", ("2024-01-10", "2024-01-15"), ("2024-03-01", "2024-03-03")),
        ],
        today: DocumentNamingTests.day("2026-12-22")
    )

    func answer(_ text: String) -> String? { RuleAnswerer.answer(KnowledgeQuestion(text, knowledge: knowledge), in: knowledge)?.text }

    @Test func daysAbroadAreEachPersonsOwn() {
        #expect(answer("How many days was I outside the US in 2024?") == "In 2024 you spent 15 days outside the US, over 1 trip.")
        #expect(answer("How many days was Mei outside the US in 2024?") == "In 2024 Mei spent 5 days outside the US, over 2 trips.")
        #expect(answer("How many trips has Mei taken?") == "Mei has taken 2 trips abroad.")
        #expect(answer("How many trips have I taken since 2025?") == "You’ve taken 0 trips abroad since 2025.")
    }

    @Test func aFactIsAnsweredToYou() throws {
        let topic = try #require(knowledge.topics.first { $0.person == "Li" && $0.id.hasSuffix("expiryDate") })
        let claim = try #require(topic.current)
        #expect(KnowledgeSpeech.sentence(topic, claim, knowledge: knowledge) == "Your passport expires 14 March 2029")
    }
}
