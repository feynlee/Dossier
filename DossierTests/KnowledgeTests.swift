import Foundation
import Testing
@testable import Dossier

/// The knowledge layer on the made-up household, read exactly as the answer key says: each of the conflicts
/// the samples were built with is settled the way a careful person would.
struct KnowledgeTests {
    let knowledge: Knowledge

    init() throws {
        knowledge = KnowledgeBuilder.build(try HouseholdFixture.groundTruth(), today: HouseholdFixture.today)
    }

    /// What Siri says without a language model.
    private func siri(_ text: String, _ other: Knowledge? = nil) -> String? {
        let knowledge = other ?? knowledge
        return RuleAnswerer.answer(KnowledgeQuestion(text, knowledge: knowledge), in: knowledge)?.text
    }

    private func document(_ id: String, _ kind: DocumentKind, title: String? = nil, _ fields: [FactKey: String], entries: [(String, String)] = []) -> KnowledgeDocument {
        KnowledgeDocument(id: id, kind: kind, title: title ?? kind.displayName, person: "Li", fields: fields.mapValues { .plain($0) },
                          entries: entries.map { KnowledgeEntry(section: "Record", label: $0.0, value: .plain($0.1)) })
    }

    func topic(_ person: String, _ suffix: String) throws -> KnowledgeTopic {
        try #require(knowledge.topics.first { $0.person == person && $0.id.hasSuffix(suffix) }, "no topic \(person) \(suffix)")
    }

    @Test func findsThePeopleAndHowTheyRelate() {
        #expect(knowledge.owner == "Anna")
        #expect(knowledge.person("David")?.relation == .spouse)
        #expect(knowledge.person("Emma")?.relation == .child)
    }

    @Test func currentPassportIsTheOneInForce() throws {
        let number = try topic("Anna", "passport|documentNumber")
        #expect(number.current?.value.hint == "4821")
        #expect(number.others.first?.value.hint == "8457")
        #expect(try topic("Anna", "passport|expiryDate").current?.value.text == "2029-03-14")
    }

    @Test func currentAddressIsTheNewLeaseNotTheLicence() throws {
        let address = try topic("Anna", "|state|address")
        #expect(address.current?.value.text?.contains("1720 NW Lovejoy") == true)
        #expect(address.note?.contains("88") == true)
    }

    @Test func addendumEndsTheOldLeaseEarly() throws {
        let end = try topic("Anna", "lease|leaseEndDate")
        // The current lease is the Lovejoy one…
        #expect(end.current?.value.text == "2027-06-30")
        // …and the Pine Ave lease's end was moved to the addendum's date.
        let pine = end.others.first { $0.source.title.contains("Pine") }
        #expect(pine?.validUntil == SimpleDate(year: 2026, month: 6, day: 30))
    }

    @Test func birthDateTypoIsOutvoted() throws {
        let birth = try topic("Anna", "identity|dateOfBirth")
        #expect(birth.current?.value.text == "1990-08-12")
        #expect(!birth.isConflict)
        #expect(birth.note?.contains("1990-08-21") == true)
    }

    @Test func marriedNameIsAnotherNameNotAConflict() throws {
        let surname = try topic("Anna", "identity|surname")
        #expect(surname.current?.value.text == "ERIKSSON")
        #expect(!surname.isConflict)
        #expect(try topic("Anna", "identity|otherNames").current?.value.text?.contains("ERIKSSON-CHEN") == true)
        #expect(try topic("Anna", "identity|givenNames").current?.value.text == "ANNA MARIA")
    }

    @Test func placeOfBirthCityAndCountryDontConflict() throws {
        let place = try topic("Anna", "identity|placeOfBirth")
        #expect(place.current?.value.text == "LUMEN CITY")
        #expect(!place.isConflict)
    }

    @Test func newestPhoneWins() throws {
        let phone = try #require(knowledge.topics.first { $0.person == "Anna" && $0.name == "Phone" })
        #expect(phone.current?.value.text == "(503) 555-0188")
    }

    @Test func currentLicenceIsOregon() throws {
        #expect(try topic("Anna", "licence|documentNumber").current?.value.hint == "2345")
        #expect(try topic("Anna", "licence|expiryDate").current?.value.text == "2031-08-12")
    }

    @Test func lastTetanusShotComesFromTheMedicalExam() throws {
        let tetanus = try topic("Anna", "vaccine|tetanus")
        #expect(tetanus.current?.date == SimpleDate(year: 2020, month: 2, day: 20))
        #expect(tetanus.claims.count == 2)
    }

    @Test func immigrationStatusIsTheGreenCard() throws {
        let status = try topic("Anna", "|state|status")
        #expect(status.current?.value.text == "Permanent resident (E21)")
        #expect(status.others.count == 2)
    }

    @Test func emmaHasFourDTaPDoses() throws {
        let answer = RuleAnswerer.answer(KnowledgeQuestion("How many DTaP doses has Emma had?", knowledge: knowledge), in: knowledge)
        #expect(answer?.text.contains("4") == true)
    }

    @Test func rulesAnswerCommonQuestions() throws {
        func ask(_ text: String) -> String { RuleAnswerer.answer(KnowledgeQuestion(text, knowledge: knowledge), in: knowledge)?.text ?? "" }
        #expect(ask("When does my passport expire?").contains("2029"))
        #expect(ask("Where did I live in 2021?").contains("412 Alder"))
        #expect(ask("When was my last tetanus shot?").contains("2020"))
        #expect(ask("When does David's passport expire?").contains("2027"))
        #expect(ask("When was I born?").contains("1990"))
    }

    @Test func birthDateQuestionFindsTheBirthDate() {
        let question = KnowledgeQuestion("When was I born?", knowledge: knowledge)
        let matches = KnowledgeSearch.search(question, in: knowledge, limit: 5)
        let listing = matches.map { "\($0.topic.id) \(String(format: "%.2f", $0.score)) covers=\(RuleAnswerer.covers($0.topic, question)) value=\($0.topic.current?.value.text ?? "nil")" }
            .joined(separator: " | ")
        let answer = RuleAnswerer.answer(question, in: knowledge)?.text ?? "nil"
        #expect(answer.contains("1990"), "words=\(question.words) people=\(question.people) answer=\(answer) matches: \(listing)")
    }

    // Questions the Siri test got wrong, and why.
    @Test func answersFromTheDocumentTheQuestionNames() throws {
        func ask(_ text: String) -> String { RuleAnswerer.answer(KnowledgeQuestion(text, knowledge: knowledge), in: knowledge)?.text ?? "" }
        // Two homes in 2024 for the household; the one that covers most of the year.
        #expect(ask("Where did we live in 2024?").contains("88 Pine"))
        // The old lease's rent, not today's lease.
        #expect(ask("What was my rent at Pine Ave?").contains("2,480"))
        // The termination addendum moved the end forward.
        #expect(ask("When did we move out of Pine Ave?").contains("30 June 2026"))
    }

    /// Someone whose documents aren't here, or a word for a relative that nobody here is: yours don't answer instead.
    @Test func aQuestionAboutSomeoneElseGetsNoAnswer() {
        for text in ["When does my sister's passport expire?", "When does my wife's passport expire?", "When was my son born?", "When does Erik's passport expire?",
                     "When does Annabel's passport expire?", "When was Erik born?", "When does her passport expire?", "When is my friend's birthday?",
                     "Where did Erik live in 2021?", "When did Erik move out of Pine Ave?", "What expires next for Erik?", "How many trips abroad has Erik taken?"] {
            #expect(siri(text) == nil, "\(text)")
        }
    }

    @Test func aRelativesOwnDocumentsAnswerForThem() {
        #expect(siri("When does my husband's passport expire?") == "David’s passport expires 30 June 2027, from Passport 2017.")
        #expect(siri("When was my daughter born?")?.contains("3 November 2021") == true)
        #expect(siri("What expires next for my husband?")?.contains("30 June 2027") == true)
        #expect(siri("What's my mother's name?")?.contains("Ingrid") == true, "She has no documents here, but yours name her")
    }

    @Test func aNameCountsAsAWholeAndTheLongestOneWins() {
        let names = [("Li", "WANG"), ("Li", "WANG"), ("Anna C", "CHEN"), ("Anna E", "ERIKSSON"), ("Will", "CHEN")]
        let knowledge = KnowledgeBuilder.build(names.enumerated().map { index, name in
            KnowledgeDocument(id: "\(index)", kind: .passport, title: "Passport", person: name.0, fields: [.givenNames: .plain(String(name.0.prefix(4))), .surname: .plain(name.1)])
        }, today: HouseholdFixture.today)
        func named(_ text: String) -> [String] { KnowledgeQuestion(text, knowledge: knowledge).named.sorted() }
        #expect(named("Anna's passport") == ["Anna C", "Anna E"])
        #expect(named("Anna C's passport") == ["Anna C"])
        #expect(named("the passport of Anna Eriksson") == ["Anna E"])
        #expect(named("Annabel's passport") == [])
        #expect(named("When will my passport expire?") == [], "Will is a name too")
        #expect(named("Will's passport") == ["Will"])
    }

    /// Words that find a topic together with others, and don't say the same.
    @Test func aWordThatDoesNotFitGetsNoAnswer() {
        #expect(siri("What's my landlord's phone number?") == nil, "Yours is on the lease")
        #expect(siri("What's my doctor's phone number?") == nil)
        let other = KnowledgeBuilder.build([
            document("entry", .other, title: "Global Entry card", [.expiryDate: "2028-03-01"]), document("lease", .lease, title: "Rental agreement", [.leaseEndDate: "2027-06-30"]),
        ], today: HouseholdFixture.today)
        #expect(siri("When does my Global Entry card expire?", other)?.contains("1 March 2028") == true)
        #expect(siri("When does my green card expire?", other) == nil)
        #expect(siri("When does my I-94 expire?", other) == nil)
        #expect(siri("Who is my landlord?", other) == nil)
    }

    // MARK: Documents in use

    /// Two visas, two entries, and a passport that was renewed before it ended.
    @Test func everyDocumentInUseCounts() {
        let knowledge = KnowledgeBuilder.build([
            document("us", .visa, title: "US visa", [.issueDate: "2017-01-10", .expiryDate: "2027-01-09"]),
            document("japan", .visa, title: "Japan visa", [.issueDate: "2026-06-01", .expiryDate: "2031-05-31"]),
            document("old", .passport, [.nationality: "CHN", .issueDate: "2017-03-01", .expiryDate: "2027-02-28"]),
            document("new", .passport, [.nationality: "中国/CHINESE", .issueDate: "2026-05-01", .expiryDate: "2036-04-30"]),
            document("January", .i94, [.admitUntil: "2028-06-01"], entries: [("Date of entry", "2026-01-10")]),
            document("August", .i94, [.admitUntil: "2026-12-15"], entries: [("Port of entry", "SEA"), ("Date of entry", "2026-08-20")]),
        ], today: HouseholdFixture.today)
        let question = KnowledgeQuestion("What expires next?", knowledge: knowledge)
        #expect(RuleAnswerer.upcoming(question, knowledge).map(\.claim.source.documentID) == ["August", "us", "japan", "new"])
        #expect(siri("What expires next?", knowledge) == "Coming up: your i-94 record on 15 December 2026.")
        #expect(siri("When does my I-94 expire?", knowledge)?.contains("15 December 2026") == true, "The last entry counts")
        #expect(siri("When does my US visa expire?", knowledge) == "Your visa expires 9 January 2027, from US visa.")
        #expect(siri("When does my Japanese visa expire?", knowledge) == "Your visa expires 31 May 2031, from Japan visa.")
    }

    @Test func usInCapitalsIsACountry() {
        func isUS(_ text: String) -> Bool { KnowledgeQuestion(text, knowledge: knowledge).isUS }
        for text in ["When does my US visa expire?", "my us visa", "us passport number", "When did I last enter the U.S.?", "How many days was I outside the United States?", "my American passport"] {
            #expect(isUS(text), "\(text)")
        }
        for text in ["Tell us when my passport expires", "show us the lease", "When does my passport expire?", "my bus pass"] { #expect(!isUS(text), "\(text)") }
    }

    /// A passport has to say so. A visa is for the US unless it names another country.
    @Test func aQuestionAboutTheUSIsNotAnsweredWithAnotherCountrysDocument() {
        let passport = document("chinese", .passport, [.nationality: "CHN", .expiryDate: "2034-05-31"]), visa = document("visa", .visa, title: "H-1B visa", [.expiryDate: "2027-01-09"])
        let one = KnowledgeBuilder.build([passport, visa], today: HouseholdFixture.today)
        #expect(siri("When does my US passport expire?", one) == nil)
        #expect(siri("When does my Chinese passport expire?", one)?.contains("31 May 2034") == true)
        #expect(siri("When does my US visa expire?", one)?.contains("9 January 2027") == true)
        let american = document("american", .passport, [.nationality: "UNITED STATES OF AMERICA", .issueDate: "2019-02-01", .expiryDate: "2029-01-31"])
        let two = KnowledgeBuilder.build([passport, american], today: HouseholdFixture.today)
        #expect(siri("When does my US passport expire?", two)?.contains("31 January 2029") == true)
        #expect(siri("When does my Chinese passport expire?", two)?.contains("31 May 2034") == true)
        #expect(siri("When does my old passport expire?", two) == nil, "Both are in use")
    }

    @Test func aStateIDIsNotADriversLicence() {
        let knowledge = KnowledgeBuilder.build([
            document("licence", .driversLicense, [.issueDate: "2022-02-02", .expiryDate: "2027-02-02"]), document("state", .stateID, [.issueDate: "2024-03-03", .expiryDate: "2032-03-03"]),
        ], today: HouseholdFixture.today)
        #expect(siri("When does my license expire?", knowledge) == "Your driver’s licence expires 2 February 2027, from Driver’s licence.")
        #expect(siri("When does my state ID expire?", knowledge) == "Your state id expires 3 March 2032, from State ID.")
    }

    // MARK: A year, and the first one

    /// What held then, or nothing.
    @Test func aYearAsksForThatYear() {
        #expect(siri("How much was my rent in 2021?") == "Your lease monthly rent in 2021 was $2,150.00, from Lease 2020 · 412 Alder St.")
        #expect(siri("What was last year's rent?")?.contains("in 2025 was $2,480.00") == true)
        #expect(siri("How much did I earn last year?")?.contains("148,250.00") == true)
        #expect(siri("What was my passport number in 2012?")?.contains("8457") == true)
        #expect(siri("What was my immigration status in 2022?")?.contains("Permanent resident") == true, "The I-94 was still valid")
        #expect(siri("When did I get a covid shot in 2021?") == "You have 2 on file: 10 April 2021, 8 May 2021.")
        #expect(siri("How many trips did I take in 2024?") == "You’ve taken 1 trip abroad in 2024.")
        #expect(siri("Is my passport valid in 2031?")?.contains("14 March 2029") == true)
        for text in ["How much did I earn in 2024?", "Where did I live in 2012?", "When was my flu shot in 2024?", "How much was my rent from 2021 to 2024?"] {
            #expect(siri(text) == nil, "\(text)")
        }
    }

    @Test func aHouseNumberIsNotAYear() {
        let homes = [("1950 Elm St, Seattle, WA 98101", "2021-07-01", "2023-06-30", "$2,000"), ("2020 NW Main St, Portland, OR 97209", "2023-07-01", "2027-06-30", "$2,950")]
        let knowledge = KnowledgeBuilder.build(homes.map { address, from, until, rent in
            document(address, .lease, title: "Lease · \(address.prefix { $0 != "," })", [.address: address, .leaseStartDate: from, .leaseEndDate: until], entries: [("Monthly rent", rent)])
        }, today: HouseholdFixture.today)
        #expect(siri("What was my rent at 1950 Elm St?", knowledge)?.contains("$2,000") == true)
        #expect(siri("What's my rent at 2020 Main St?", knowledge)?.contains("$2,950") == true)
        #expect(siri("What was my rent in 2022?", knowledge)?.contains("$2,000") == true)
        #expect(siri("What was my rent in 2020?", knowledge) == nil)
    }

    @Test func whatExpiresInAYearOrBeforeIt() {
        let knowledge = KnowledgeBuilder.build([
            document("licence", .driversLicense, [.expiryDate: "2026-12-01"]), document("visa", .visa, [.expiryDate: "2027-05-31"]), document("passport", .passport, [.expiryDate: "2028-03-14"]),
        ], today: HouseholdFixture.today)
        func expiring(_ text: String) -> [String] { RuleAnswerer.upcoming(KnowledgeQuestion(text, knowledge: knowledge), knowledge).map(\.claim.source.documentID) }
        #expect(expiring("Which documents expire before 2027?") == ["licence"])
        #expect(expiring("Which documents expire in 2027?") == ["visa"])
        #expect(expiring("What expires next year?") == ["visa"])
        #expect(expiring("Which documents expire before the end of 2027?") == ["licence", "visa"])
        #expect(siri("What expires first?", knowledge) == "Coming up: your driver’s licence on 1 December 2026.")
        #expect(siri("What expires in 2029?", knowledge) == "Nothing on file expires in 2029.")
        #expect(siri("What expires in 2024?", knowledge) == nil, "Something may have ended then")
    }

    @Test func theFirstIsTheEarliestOnFile() {
        #expect(siri("When did I first enter the US?") == "Your first entry to the US on file was on 2 October 2019, from I-94 travel history.")
        #expect(siri("When did I last enter the US?") == "Your last entry to the US was on 22 March 2025, from I-94 travel history.")
        #expect(siri("When was my first trip abroad?")?.contains("12 June 2021") == true)
        #expect(siri("When was my first covid shot?")?.hasPrefix("Your first covid-19 dose on file was on 10 April 2021") == true)
        #expect(siri("What was my first passport number?") == "Your first passport document number on file was a number ending in 8457, from Passport 2009 (expired).")
        #expect(siri("What's my first name?")?.contains("ANNA MARIA") == true)
        for text in ["When was my first husband born?", "When was my first day at work?", "What was my first nationality?"] { #expect(siri(text) == nil, "\(text)") }
    }

    /// The first one on file says itself that it isn't the first.
    @Test func aSecondDoseIsNotTheFirst() {
        let doses = [("COVID-19 dose 2", "2021-04-22"), ("COVID-19 booster", "2022-01-15")].map { KnowledgeEntry(section: "Vaccinations", label: $0.0, value: .plain($0.1)) }
        let knowledge = KnowledgeBuilder.build([
            KnowledgeDocument(id: "record", kind: .other, title: "Vaccination record", person: "Li", fields: [:], entries: doses),
            document("entry", .i94, [.admitUntil: "2027-06-01"], entries: [("Most recent date of entry", "2026-08-20")]),
        ], today: HouseholdFixture.today)
        #expect(siri("When was my first covid shot?", knowledge) == nil)
        #expect(siri("When was my last covid shot?", knowledge)?.contains("15 January 2022") == true)
        #expect(siri("When was my first entry to the US?", knowledge) == nil)
    }

    @Test func rulesLeaveQuestionsTheyDoNotCoverToTheModel() {
        let question = KnowledgeQuestion("When was my I-485 approved?", knowledge: knowledge)
        let answer = RuleAnswerer.answer(question, in: knowledge)
        #expect(answer.map { !$0.text.contains("born") } ?? true)
    }

    @Test func modelAnswersMustRestOnTheirFacts() {
        let facts = ["F1 · Anna · Lease · Rent: $2,480.00 (Lease for 88 Pine Ave, 1 July 2023 to 30 June 2026)"]
        #expect(ModelAnswerer.isGrounded("Your rent at Pine Ave was $2,480 a month.", in: facts))
        #expect(!ModelAnswerer.isGrounded("Your rent was $1,200.", in: facts))
        #expect(!ModelAnswerer.isGrounded("Your lease ended on 30 April 2026.", in: facts))
        #expect(ModelAnswerer.isGrounded("Your lease ends on 30 June 2026.", in: facts))
        let people = ["People: Anna (the person asking), David (spouse), Emma (child)."]
        #expect(!ModelAnswerer.isGrounded("Linda Chen, born Wu.", in: people))
        #expect(ModelAnswerer.isGrounded("Your husband is David.", in: people))
        #expect(ModelAnswerer.isGrounded("Emma's birth certificate number ends in 7182.",
                                         in: people + ["F1 · Emma · Birth certificate number: [hidden number ending 7182] (Birth certificate)"]))
    }

    @Test func modelAnswersAboutARelativeMustCiteThatRelative() throws {
        let question = KnowledgeQuestion("What's my father's name?", knowledge: knowledge)
        let father = try #require(knowledge.topics.first { $0.person == "Anna" && $0.id.contains("|detail|father|") })
        #expect(ModelAnswerer.fitsRelation([father], question))
        let spouse = knowledge.topics.filter { $0.person == "David" }
        #expect(!ModelAnswerer.fitsRelation(spouse, question))
        let other = KnowledgeQuestion("When does my passport expire?", knowledge: knowledge)
        #expect(ModelAnswerer.fitsRelation(spouse, other))
        let husband = KnowledgeQuestion("When does my husband's passport expire?", knowledge: knowledge), mine = try topic("Anna", "passport|expiryDate")
        #expect(ModelAnswerer.fitsRelation(spouse, husband) && !ModelAnswerer.fitsRelation([mine], husband))
        for text in ["When does my sister's passport expire?", "When does Erik's passport expire?", "When does her passport expire?"] {
            #expect(!ModelAnswerer.fitsRelation([mine], KnowledgeQuestion(text, knowledge: knowledge)), "\(text)")
        }
    }

    @Test func modelAnswersAboutAYearMustCiteThatYear() throws {
        let rent = try topic("Anna", "monthly rent")
        #expect(ModelAnswerer.fitsRelation([rent], KnowledgeQuestion("What was my rent in 2021?", knowledge: knowledge)))
        #expect(!ModelAnswerer.fitsRelation([rent], KnowledgeQuestion("What was my rent in 2012?", knowledge: knowledge)))
    }

    @Test func daysAbroadCountsWholeDaysAway() {
        let trip = KnowledgeTrip(person: "Anna", departure: SimpleDate(year: 2024, month: 8, day: 9)!, arrival: SimpleDate(year: 2024, month: 8, day: 25)!,
                                 departurePort: "SEA", arrivalPort: "SEA")
        #expect(trip.daysAbroad(in: 2024, today: HouseholdFixture.today) == 15)
        #expect(trip.daysAbroad(in: 2023, today: HouseholdFixture.today) == 0)
    }

    @Test func readsDatesInEverySpelling() {
        let expected = SimpleDate(year: 2020, month: 2, day: 20)
        for text in ["2020-02-20", "02/20/2020", "20 FEB 2020", "February 20, 2020", "Td · 2020-02-20 · Lot X"] {
            #expect(KnowledgeText.date(text) == expected, "\(text)")
        }
    }
}
