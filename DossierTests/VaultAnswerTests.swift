import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What the Vault's search answers, on the made-up household. A number is found by its fact: the answer never has it.
struct VaultAnswerTests {
    private let knowledge: Knowledge

    init() throws {
        knowledge = KnowledgeBuilder.build(try HouseholdFixture.groundTruth(), today: HouseholdFixture.today)
    }

    /// "Passport number · Anna = PX7204821".
    private func answer(_ text: String) -> String? {
        VaultAnswer.find(text, in: knowledge).map { Self.written($0.main) }
    }

    private static func written(_ fact: VaultFact) -> String { "\(fact.label) = \(fact.text ?? fact.factID ?? "")" }

    private func documents(_ text: String) -> Set<String> { VaultAnswer.documents(named: text, in: knowledge) }

    // MARK: Asking

    @Test func answersWhatPeopleType() {
        #expect(answer("my passport number") == "Passport number · Anna = PX7204821")
        #expect(answer("Passport numb") == "Passport number · Anna = PX7204821", "While you type")
        #expect(answer("when does david’s passport expire") == "Passport expires · David = 30 Jun 2027", "iOS types a curly apostrophe")
        #expect(answer("my husband's passport number") == "Passport number · David = PY5512093")
        #expect(answer("rent") == "Monthly rent = $2,950.00")
        #expect(answer("rent at pine") == "Monthly rent = $2,480.00")
        #expect(answer("lease ends") == "Lease ends = 30 Jun 2027")
        #expect(answer("ssn") == "Social Security number · Anna = 987-65-4321")
        #expect(answer("my social") == "Social Security number · Anna = 987-65-4321")
        #expect(answer("old passport number") == "Passport number · Anna = PX1938457")
        #expect(answer("my address") == "Address = 1720 NW Lovejoy St, Apt 210, Portland, OR 97209")
        #expect(answer("where did I live in 2021") == "Address in 2021 = 412 Alder St, Apt 3B, Seattle, WA 98101")
        #expect(answer("birth certificate number") == "Certificate number · Emma = 2021-0047182", "Not a birth date, and hers is the only one")
        #expect(answer("david's name") == "Full name · David = DAVID LEE CHEN")
        #expect(answer("how much rent do I pay each month") == "Monthly rent = $2,950.00", "Words that say nothing")
        #expect(answer("when exactly should I renew my passport") == "Passport expires · Anna = 14 Mar 2029")
    }

    @Test func saysMoreAboutADate() throws {
        let age = try #require(VaultAnswer.find("how old is emma", in: knowledge)).main
        #expect(Self.written(age) == "Date of birth · Emma = 3 Nov 2021" && age.detail == "4 years old")
        let passport = try #require(VaultAnswer.find("passport expires", in: knowledge)).main
        #expect(passport.detail == "In 2 years" && passport.isCode && passport.ended == nil)
        let old = try #require(VaultAnswer.find("old passport number", in: knowledge)).main
        #expect(old.ended == "Expired 15 Mar 2019" && old.source.documentID == "anna-passport-2009")
        let doses = try #require(VaultAnswer.find("how many hepatitis b doses have I had", in: knowledge)).main
        #expect(doses.text == "3" && doses.detail == "15 Jan 2008, 19 Feb 2008 and 14 Jul 2008")
    }

    @Test func otherGoodFactsGoUnderIt() throws {
        func others(_ text: String) -> [String] { VaultAnswer.find(text, in: knowledge)?.others.map(Self.written) ?? [] }
        #expect(others("passport number") == ["Passport number · David = PY5512093"], "The same of the rest of the family")
        #expect(others("my passport number").isEmpty, "You said whose")
        #expect(others("birthday") == ["Date of birth · David = 5 Mar 1988", "Date of birth · Emma = 3 Nov 2021"])
        #expect(others("my address") == ["Employer address · Anna = 500 SW Morrison St, Suite 900, Portland, OR 97204"], "An old address isn't one")
        #expect(others("phone").isEmpty, "A passport number isn't about a phone")
        let coming = try #require(VaultAnswer.find("what expires next", in: knowledge))
        #expect(coming.facts.map(\.label) == ["Lease ends", "Passport expires · David", "Passport expires · Anna", "Green card expires · Anna"])
        #expect(coming.main.text == "30 Jun 2027" && coming.main.detail == "In 7 months")
    }

    @Test func staysWhileYouTypeAWord() {
        #expect(answer("rent at p") == answer("rent"))
        #expect(answer("passport number d") == answer("passport number"), "On the way to David")
        #expect(answer("passport number david") == "Passport number · David = PY5512093")
    }

    // MARK: No answer

    @Test func aDocumentsNameOnlyFindsTheDocument() {
        for text in ["passport", "my passport", "david’s passport", "green card", "driver's license", "lease", "birth certificate", "insurance", "social security", "w-2", "EAD", "i-94"] {
            #expect(answer(text) == nil, "\(text)")
            #expect(!documents(text).isEmpty, "\(text)")
        }
        #expect(documents("where is my passport") == ["anna-passport-2009", "anna-passport-2019"])
        #expect(documents("David’s passport") == ["david-passport-2017"])
        #expect(documents("emma") == ["emma-birth-certificate", "emma-immunizations"], "Everything of hers")
        #expect(documents("rent").isEmpty && documents("my").isEmpty && documents("card").isEmpty)
    }

    @Test func saysNothingWhenItIsntClear() {
        for text in ["", " ", "x", "my", "what is my", "number", "id", "date", "when", "2021", "tax", "copay", "wifi", "blood type", "rent due", "when do I pay rent"] {
            #expect(answer(text) == nil, "\(text)")
        }
        #expect(answer("when does david's ead expire") == nil, "Only Anna has one")
        #expect(answer("david's ssn") == nil)
        #expect(answer("old lease number") == nil)
    }

    /// Your document is never the answer about someone else, not even about someone who isn't in the vault.
    @Test func someoneElsesQuestionIsntAnsweredWithYours() throws {
        for text in ["my sister's passport number", "passport number of my sister", "my wife's passport number", "my son's birthday", "erik's passport number", "erik passport number",
                     "annabel's passport number", "her passport number", "my friend's address", "erik's rent", "what expires next for erik", "trips erik took since 2020",
                     "my landlord's phone number"] {
            #expect(answer(text) == nil, "\(text)")
        }
        #expect(answer("my daughter's birthday") == "Date of birth · Emma = 3 Nov 2021")
        let his = try #require(VaultAnswer.find("what expires next for my husband", in: knowledge))
        #expect(his.main.label == "Passport expires · David" && his.facts.allSatisfy { $0.person == "David" })
    }

    @Test func aNameThatTwoPeopleHaveIsForBoth() throws {
        let passports = [("Li", "2030-01-01"), ("Li", "2020-01-01"), ("Anna C", "2031-02-02"), ("Anna E", "2032-03-03")].map { person, until in
            KnowledgeDocument(id: until, kind: .passport, title: "Passport", person: person, fields: [.expiryDate: .plain(until)])
        }
        let knowledge = KnowledgeBuilder.build(passports, today: HouseholdFixture.today)
        func facts(_ text: String) -> [String] { VaultAnswer.find(text, in: knowledge)?.facts.map(Self.written).sorted() ?? [] }
        #expect(facts("when does anna's passport expire") == ["Passport expires · Anna C = 2 Feb 2031", "Passport expires · Anna E = 3 Mar 2032"])
        #expect(facts("when does anna e's passport expire") == ["Passport expires · Anna E = 3 Mar 2032"])
        #expect(facts("when does danna's passport expire") == [])
    }

    /// A visa for each country, and a state ID next to the driver's licence.
    @Test func everyDocumentInUseCounts() {
        func document(_ id: String, _ kind: DocumentKind, title: String? = nil, _ issued: String, _ until: String, _ nationality: String? = nil) -> KnowledgeDocument {
            var fields: [FactKey: KnowledgeValue] = [.issueDate: .plain(issued), .expiryDate: .plain(until), .documentNumber: KnowledgeValue(text: nil, isSensitive: true, factID: id, fingerprint: id)]
            fields[.nationality] = nationality.map { .plain($0) }
            return KnowledgeDocument(id: id, kind: kind, title: title ?? kind.displayName, person: "Li", fields: fields)
        }
        let knowledge = KnowledgeBuilder.build([
            document("us", .visa, title: "US visa", "2017-01-10", "2027-01-09"), document("japan", .visa, title: "Japan visa", "2026-06-01", "2031-05-31"),
            document("licence", .driversLicense, "2022-02-02", "2027-02-02"), document("state", .stateID, "2024-03-03", "2032-03-03"),
            document("old", .passport, "2017-03-01", "2027-02-28", "CHN"), document("chinese", .passport, "2026-05-01", "2036-04-30", "CHINESE"), document("american", .passport, "2019-02-01", "2029-01-31", "USA"),
        ], today: HouseholdFixture.today)
        func facts(_ text: String) -> [String] { VaultAnswer.find(text, in: knowledge)?.facts.map(Self.written) ?? [] }
        #expect(facts("what expires next") == ["Visa expires = 9 Jan 2027", "Driver’s licence expires = 2 Feb 2027", "Passport expires = 31 Jan 2029", "Visa expires = 31 May 2031"], "Not the renewed passport")
        #expect(facts("when does my US visa expire") == ["Visa expires = 9 Jan 2027"])
        #expect(facts("when does my japan visa expire") == ["Visa expires = 31 May 2031"])
        #expect(facts("when does my visa expire") == ["Visa expires = 31 May 2031", "Visa expires = 9 Jan 2027"], "Both, when you don't say which")
        #expect(facts("my passport number") == ["Passport number = chinese", "Passport number = american"])
        #expect(facts("my us passport number") == ["Passport number = american"])
        #expect(facts("my old passport number") == ["Passport number = old"])
        #expect(facts("my license number") == ["Driver’s licence number = licence"])
        #expect(facts("my state id number") == ["State ID number = state"])
        #expect(VaultAnswer.documents(named: "US visa", in: knowledge) == ["us"] && VaultAnswer.documents(named: "chinese passport", in: knowledge) == ["old", "chinese"])
    }

    @Test func twoPeopleBornInOneCountryAreTwoAnswers() {
        #expect(VaultAnswer.find("place of birth", in: knowledge)?.facts.map(\.person) == ["Anna", "David", "Emma"])
        #expect(answer("landlord phone number") == nil, "The phone on the lease is yours")
    }

    /// The label says the year, or that it's the first one: the document may not.
    @Test func aYearAsksForThatYear() throws {
        #expect(answer("rent in 2021") == "Monthly rent in 2021 = $2,150.00")
        #expect(answer("my passport number in 2012") == "Passport number in 2012 · Anna = PX1938457")
        #expect(answer("how many covid shots in 2021") == "COVID-19 doses in 2021 · Anna = 2")
        #expect(answer("how many trips in 2024") == "Trips abroad in 2024 · Anna = 1")
        let doses = try #require(VaultAnswer.find("covid shots in 2021", in: knowledge)).facts
        #expect(doses.map(\.label) == ["COVID-19 dose · Anna", "COVID-19 dose · Anna"] && doses[0].id != doses[1].id)
        #expect(documents("my 2025 W-2") == ["anna-w2-2025"] && documents("my 2023 W-2").isEmpty)
        #expect(documents("2019 passport") == ["anna-passport-2019"])
        #expect(try #require(VaultAnswer.find("how old was emma in 2023", in: knowledge)).main.detail == nil, "Her age is today's")
        for text in ["wages 2024", "my address in 2012", "flu shot 2024", "rent 2010", "rent from 2021 to 2024", "which documents expired in 2024"] { #expect(answer(text) == nil, "\(text)") }
    }

    @Test func theFirstIsTheEarliestOnFile() throws {
        #expect(answer("when did I first enter the US") == "First entry to the US on file · Anna = 2 Oct 2019 · SEA")
        #expect(answer("my first trip abroad") == "First trip abroad on file · Anna = 12 Jun 2021 · SEA")
        #expect(answer("when did I last enter the states") == "Last entry to the US · Anna = 22 Mar 2025 · SEA")
        #expect(answer("when did I get my state ID") == nil, "She has none")
        #expect(answer("last trip abroad") == "Last trip abroad · Anna = 10 Mar 2025 · PDX")
        #expect(answer("first covid shot")?.hasPrefix("COVID-19, first on file · Anna = 10 Apr 2021") == true)
        let passport = try #require(VaultAnswer.find("my first passport number", in: knowledge))
        #expect(passport.facts.map(Self.written) == ["Passport number, first on file · Anna = PX1938457"], "Without today's")
        #expect(answer("my first name") == "Given names · Anna = ANNA MARIA")
        #expect(answer("first") == nil && answer("my first husband's birthday") == nil)
        #expect(answer("when does my I-94") == nil, "While you type")
    }

    /// Every question about the household: the right answer, or none.
    @Test func neverAnswersASampleQuestionWrong() throws {
        var unanswered: [String] = []
        for question in try HouseholdFixture.questions() {
            guard let answer = VaultAnswer.find(question.question, in: knowledge) else { unanswered.append(question.question); continue }
            let texts = answer.facts.map { "\($0.text ?? $0.factID ?? "") \($0.detail ?? "") \($0.source.title)" }
            let isRight = question.accept.contains { accepted in
                texts.contains { text in
                    if let date = KnowledgeText.date(accepted) { return KnowledgeText.dates(in: text).contains(date) }
                    return KnowledgeText.compact(text).contains(KnowledgeText.compact(accepted))
                }
            }
            #expect(isRight, "\(question.question) → \(texts)")
        }
        #expect(unanswered == ["When did I become a permanent resident?", "Who did my immigration medical exam?", "Has Emma had her second MMR?"])
    }

    // MARK: One person

    @Test func aVaultOfOnePersonNamesNobody() throws {
        let documents = try HouseholdFixture.groundTruth().filter { $0.id == "anna-passport-2019" }
        let alone = KnowledgeBuilder.build(documents, today: HouseholdFixture.today)
        let answer = try #require(VaultAnswer.find("passport number", in: alone))
        #expect(answer.main.label == "Passport number" && answer.main.sourceLabel == "Passport 2019" && answer.others.isEmpty)
        #expect(VaultAnswer.examples(in: alone).contains("My passport number"))
        #expect(VaultAnswer.find("passport number", in: KnowledgeBuilder.build([], today: HouseholdFixture.today)) == nil)
    }

    /// A detail of any document, by its own name.
    @Test func answersWithADetailOfAnyDocument() throws {
        let note = KnowledgeDocument(
            id: "note", kind: .other, title: "House notes", person: "Li",
            fields: [:], entries: [
                KnowledgeEntry(section: "Internet", label: "Wi-Fi password", value: .plain("blue-kettle-42")),
                KnowledgeEntry(section: "Internet", label: "Wi-Fi name", value: .plain("Kettle")),
                KnowledgeEntry(section: "Alarm", label: "Alarm code", value: KnowledgeValue(text: nil, hint: "4821", isSensitive: true, factID: "note|alarm")),
            ]
        )
        let knowledge = KnowledgeBuilder.build([note], today: HouseholdFixture.today)
        #expect(VaultAnswer.find("wifi password", in: knowledge)?.main.text == "blue-kettle-42")
        #expect(VaultAnswer.find("what's the wi-fi password?", in: knowledge)?.main.text == "blue-kettle-42")
        let code = try #require(VaultAnswer.find("alarm code", in: knowledge)).main
        #expect(code.isNumber && code.text == nil && code.factID == "note|alarm", "A number stays sealed")
    }
}

/// The answers while you search: from the vault, with their numbers sealed. In the suite of what else reads the vault:
/// they share what `VaultReader` keeps, so they take turns.
extension VaultUpdatesTests {
    @MainActor
    @Suite(.serialized)
    struct Answers {
        private let context: ModelContext

        init() throws {
            let container = try ModelContainer(
                for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            )
            context = ModelContext(container)
        }

        private func addPassport(_ hash: String, of person: String, number: String, until: String = "2031-03-14") throws -> SourceDocument {
            let document = SourceDocument(contentHash: hash, fileName: "\(hash).pdf", kind: .passport, title: "Passport", engine: .privateCloudCompute, pageCount: 1)
            context.insert(document)
            document.state = .ready
            document.placement = LibraryPlacement(person: person, category: "Identity", folder: "Passports", name: "\(person) · Passport")
            for (key, value) in [(FactKey.documentNumber, number), (.givenNames, person.uppercased()), (.expiryDate, until)] {
                // Sealed with the ordinary key, numbers too: a test has no Face ID.
                let fact = Fact(
                    key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false),
                    sealedHint: key.isSensitive ? try Sealer.shared.seal(String(value.suffix(4)), sensitive: false) : nil, status: .verified, check: .pageText, page: 1
                )
                fact.document = document
                context.insert(fact)
            }
            return document
        }

        /// What `query` finds, once the documents are read. Another test can save a vault of its own meanwhile, and they
        /// are then read again.
        private func find(_ query: String, _ answers: VaultAnswers) async -> VaultAnswers.Found {
            while true {
                _ = await KnowledgeSnapshot.prepare(in: context)
                let saves = VaultSaves.count
                guard KnowledgeSnapshot.ready(in: context) != nil else { continue }
                let found = await answers.find(query)
                if saves == VaultSaves.count { return found }
            }
        }

        @Test func theNumberComesSealedAndATapOpensItsField() async throws {
            VaultReader.startKeepingValues()
            defer { VaultReader.stopKeepingValues() }
            let mine = try addPassport("mine", of: "Li", number: "X1234821"), hers = try addPassport("hers", of: "Mei", number: "Y7654377")
            let second = try addPassport("second", of: "Li", number: "X1234821")
            try context.save()
            let answers = VaultAnswers()
            answers.read([mine, hers, second]) {}

            let found = await find("passport number", answers)
            let main = try #require(found.answer?.main)
            let source = try #require([mine, second].first { $0.contentHash == main.source.documentID })
            let fact = try #require(source.facts.first { $0.key == .documentNumber })
            #expect(main.label == "Passport number · Li")
            #expect(main.text == nil && main.number == SealedNumber(sealed: fact.sealedValue, hint: fact.sealedHint))
            #expect(found.answer?.others.map(\.label) == ["Passport number · Mei"])
            #expect(found.documents == [source.persistentModelID, hers.persistentModelID], "The list has the documents of the answer")
            answers.show(found)
            #expect(answers.answer == found.answer)
            #expect(answers.route(to: main) == .field(document: source.persistentModelID, fact: fact.persistentModelID))

            #expect(await find("where is mei's passport", answers) == VaultAnswers.Found(documents: [hers.persistentModelID]))
            #expect(await find("dentist", answers) == VaultAnswers.Found())
            answers.end()
            #expect(answers.answer == nil && answers.examples == nil)
            #expect(await find("passport number", answers) == VaultAnswers.Found(), "Nothing stays after the search")
        }

        /// Personal information shows the number you typed, so the answers have it too, sealed as you saved it.
        @Test func aNumberThatYouCorrectedWins() async throws {
            VaultReader.startKeepingValues()
            defer { VaultReader.stopKeepingValues() }
            let old = try addPassport("old", of: "Li", number: "X0000001", until: "2021-03-14"), mine = try addPassport("mine", of: "Li", number: "X1234821")
            let scan = try addPassport("scan", of: "Li", number: "X1234827"), hers = try addPassport("hers", of: "Mei", number: "Y7654377")
            let sealed = try Sealer.shared.seal("X1234829", sensitive: false)
            context.insert(ProfileOverride(key: ProfileKey.passportNumber.rawValue, sealedValue: sealed, isSensitive: true))
            try context.save()
            let answers = VaultAnswers()
            answers.read([old, mine, scan, hers]) {}
            for query in ["my passport number", "li's passport number"] {
                let answer = try #require(await find(query, answers).answer)
                #expect(answer.main.text == nil && answer.main.number == SealedNumber(sealed: sealed, hint: nil), "\(query)")
                #expect(answer.main.sourceLabel == "Edited by you" && answer.main.source.kind == .addedByYou && answer.others.isEmpty)
                #expect(answers.route(to: answer.main) == .document(mine.persistentModelID) || answers.route(to: answer.main) == .document(scan.persistentModelID))
            }
            #expect(await find("mei's passport number", answers).answer?.main.source.documentID == "hers", "The correction is yours")
            #expect(await find("my old passport number", answers).answer?.main.source.documentID == "old")
            #expect(await find("when does my passport expire", answers).answer?.main.sourceLabel.hasPrefix("Passport") == true)
            answers.end()

            let siri = RuleAnswerer.answer(KnowledgeQuestion("What's my passport number?", knowledge: try KnowledgeSnapshot.knowledge(in: context)), in: try KnowledgeSnapshot.knowledge(in: context))
            #expect(siri?.text == "Your passport document number is a hidden number, edited by you.")
            #expect(siri?.sources.map(\.title) == ["Edited by you"] && siri?.hiddenFactID != nil)
        }

        /// Two documents that agree don't win over what you typed. Without a document, it still answers.
        @Test func whatYouTypedWinsOverEveryDocument() throws {
            func edit(_ key: ProfileKey, _ value: String) throws -> ProfileOverride {
                ProfileOverride(key: key.rawValue, sealedValue: try Sealer.shared.seal(value, sensitive: false), isSensitive: key.isSensitive)
            }
            func document(_ id: String, _ kind: DocumentKind) -> SourceDocument {
                let document = SourceDocument(contentHash: id, fileName: "\(id).pdf", kind: kind, title: kind.displayName, engine: .privateCloudCompute, pageCount: 1)
                context.insert(document)
                document.state = .ready
                document.placement = LibraryPlacement(person: "Li", category: "Identity", folder: "Cards", name: id)
                return document
            }
            let sources = [document("card", .greenCard), document("permit", .employmentAuthorization)]
            for source in sources {
                for (key, value) in [(FactKey.surname, "CHEN"), (.givenNames, "LI"), (.alienNumber, "A111111111")] {
                    let fact = Fact(key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false), sealedHint: nil, status: .verified, check: .mrz, page: 1)
                    if key.isSensitive { fact.fingerprint = Data("same".utf8) }
                    fact.document = source
                    context.insert(fact)
                }
            }
            let edits = [try edit(.surname, "CHAN"), try edit(.alienNumber, "A222222222"), try edit(.licenceNumber, "WDL123")]
            for edit in edits { context.insert(edit) }
            try context.save()
            let knowledge = KnowledgeBuilder.build(KnowledgeSnapshot.documents(sources, overrides: edits), today: .today)
            func fact(_ query: String) -> VaultFact? { VaultAnswer.find(query, in: knowledge)?.main }
            #expect(fact("my surname")?.text == "CHAN" && fact("my full name")?.text == "LI CHAN")
            #expect(RuleAnswerer.answer(KnowledgeQuestion("What's my full name?", knowledge: knowledge), in: knowledge)?.text == "Your full name is LI CHAN, edited by you.")
            #expect(fact("my a-number")?.factID == "edited-by-you|alienNumber" && fact("green card a-number")?.factID == "edited-by-you|alienNumber")
            #expect(fact("my driver's license number")?.factID == "edited-by-you|licenceNumber")
            #expect(!knowledge.topics.contains { $0.isConflict } && !knowledge.topics.flatMap(\.claims).contains { $0.value.isSensitive && $0.value.text != nil })
        }

        /// An answer never comes from what was read before a change.
        @Test func aChangeIsReadAgain() async throws {
            VaultReader.startKeepingValues()
            defer { VaultReader.stopKeepingValues() }
            let passport = try addPassport("mine", of: "Li", number: "X1234821")
            try context.save()
            let answers = VaultAnswers()
            answers.read([passport]) {}
            #expect(await find("passport expires", answers).answer?.main.text == "14 Mar 2031")
            try #require(passport.facts.first { $0.key == .expiryDate }).sealedValue = try Sealer.shared.seal("2036-03-14", sensitive: false)
            try context.save()
            NotificationCenter.default.post(name: ModelContext.didSave, object: context)
            #expect(await answers.find("passport expires") == VaultAnswers.Found(), "The old one is gone at once")
            #expect(await find("passport expires", answers).answer?.main.text == "14 Mar 2036")
            answers.end()
        }

        /// A new version of Dossier reads the documents again, one after the other.
        @Test(arguments: [DocumentState.queued, .downloading, .reading])
        func aDocumentThatIsReadAgainAnswersMeanwhile(_ state: DocumentState) async throws {
            VaultReader.startKeepingValues()
            defer { VaultReader.stopKeepingValues() }
            let old = try addPassport("old", of: "Li", number: "X1234821", until: "2021-03-14"), new = try addPassport("new", of: "Li", number: "Y7654377")
            let added = SourceDocument(contentHash: "added", fileName: "added.pdf", kind: .passport, title: "Passport", engine: .privateCloudCompute, pageCount: 1)
            context.insert(added)
            (new.state, added.state) = (state, state)
            try context.save()
            let answers = VaultAnswers()
            answers.read([old, new, added]) {}
            #expect(await find("my passport number", answers).answer?.main.source.documentID == "new", "Not the passport before it")
            answers.end()
            #expect(KnowledgeSnapshot.documents([old, new, added]).map(\.id) == ["old", "new"], "Siri's too, and nothing is known of a new file")
            new.state = .failed
            #expect(KnowledgeSnapshot.documents([old, new]).map(\.id) == ["old"], "This one is for you to check")
        }

        @Test func theSearchShowsTheAnswerWithItsDocument() async throws {
            VaultReader.startKeepingValues()
            defer { VaultReader.stopKeepingValues() }
            let passport = try addPassport("mine", of: "Li", number: "X1234821")
            try context.save()
            let search = VaultSearch()
            search.update([passport])
            search.begin()
            for _ in 0..<100 where search.answers.answer == nil {
                _ = await KnowledgeSnapshot.prepare(in: context)
                await search.find("my passport number")
            }
            #expect(search.found == [passport.persistentModelID], "Its text doesn't have these words")
            #expect(search.answers.answer?.main.label == "Passport number")
            for _ in 0..<100 where search.answers.examples == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(search.answers.examples?.contains("My passport number") == true, "Questions to try")
            await search.find("")
            #expect(search.found == nil && search.answers.answer == nil)
            search.end()
        }
    }
}
