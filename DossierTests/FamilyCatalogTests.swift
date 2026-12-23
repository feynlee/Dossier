import Foundation
import SwiftData
import Testing
@testable import Dossier

/// Filling a form for someone else in the vault: each field gets that person's own value or stays empty. No field ever
/// gets another person's.
@MainActor
struct FamilyCatalogTests {
    private let context: ModelContext

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    // MARK: Vaults

    private typealias Relative = (relation: Relation, name: String, details: [String: String])

    /// A document that was read. Numbers aren't sealed for real, so a test can read them without Face ID.
    @discardableResult
    private func add(_ id: String, _ kind: DocumentKind, of person: String?, _ fields: [FactKey: String], details: [String: String] = [:], family: [Relative] = []) throws -> SourceDocument {
        let document = SourceDocument(contentHash: id, fileName: id + ".pdf", kind: kind, title: id, engine: .onDevice, pageCount: 1)
        document.placement = person.map { LibraryPlacement(person: $0, category: "Identity", folder: "Folder", name: id) }
        context.insert(document)
        func insert(_ key: FactKey, _ value: String, label: String? = nil, of relative: Relative? = nil) throws {
            let isNumber = key.isSensitive || label?.lowercased().contains("number") == true
            let fact = Fact(key: key, sealedValue: try isNumber ? Data(value.utf8) : Sealer.shared.seal(value, sensitive: false), sealedHint: nil, status: .verified, check: .pageText, page: 1)
            fact.isSensitive = isNumber
            fact.fingerprint = isNumber ? Data(value.utf8) : nil
            if key != .dateOfBirth { fact.plainDate = SimpleDate(iso: value)?.date }
            fact.label = label
            fact.relationRaw = relative?.relation.rawValue
            fact.sealedPersonName = try relative.map { try Sealer.shared.seal($0.name, sensitive: false) }
            fact.document = document
            context.insert(fact)
        }
        for (key, value) in fields { try insert(key, value) }
        for (label, value) in details { try insert(.detail, value, label: label) }
        for relative in family { for (label, value) in relative.details { try insert(.detail, value, label: label, of: relative) } }
        return document
    }

    /// The made-up household in SampleDocuments: Anna, whose vault it is, David, her spouse, and Emma, their child.
    private func household(_ key: HouseholdFixture.Key) throws -> [SourceDocument] {
        try key.documents.map { document in
            let kind = DocumentKind(rawValue: document.kind) ?? .other
            let fields = Dictionary(uniqueKeysWithValues: document.fields.compactMap { name, value in FactKey(rawValue: name).map { ($0, value) } })
            let relatives = Dictionary(grouping: document.details.filter { $0.person != "holder" }) { $0.person + $0.personName }.values.compactMap { details in
                Relation(rawValue: details[0].person).map { Relative($0, details[0].personName, Dictionary(details.map { ($0.label, $0.value) }) { first, _ in first }) }
            }
            let own = Dictionary(document.details.filter { $0.person == "holder" }.map { ($0.label, $0.value) }) { first, _ in first }
            let person = kind == .lease ? LibraryPlacement.household : HouseholdFixture.firstName(document.holder, key)
            let made = try add(document.id, kind, of: person, fields, details: own, family: relatives)
            for row in document.travel {
                let event = TravelEvent(sealedDate: try Sealer.shared.seal(row.date, sensitive: false), isArrival: row.kind == "arrival", sealedPort: try Sealer.shared.seal(row.port, sensitive: false))
                event.document = made
                context.insert(event)
            }
            return made
        }
    }

    private func people(_ documents: [SourceDocument]) -> VaultPeople {
        VaultPeople(documents: documents, overrides: [], today: HouseholdFixture.today)
    }

    private func text(_ entry: FormEntry) -> String {
        entry.isSensitive ? String(decoding: entry.sealed, as: UTF8.self) : (try? Sealer.shared.open(entry.sealed)) ?? ""
    }

    /// A catalog's values by their name: "family.child.fullName#0" → "EMMA LIN CHEN".
    private func values(_ catalog: FormCatalog, _ prefix: String = "") -> [String: String] {
        Dictionary(catalog.entries.filter { $0.id.hasPrefix(prefix) }.map { ($0.id, text($0)) }) { first, _ in first }
    }

    private func words(_ text: String) -> Set<String> { Set(text.uppercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }

    // MARK: Whose values

    @Test func everyValueIsFromTheirOwnDocuments() throws {
        let key = try HouseholdFixture.key(), vault = people(try household(key))
        #expect(vault.people.map(\.name) == ["Anna", "David", "Emma"])
        let numbers: Set<String> = [FactKey.documentNumber, .alienNumber, .i94Number].reduce(into: []) { names, key in names.insert(key.rawValue) }
        for (id, name) in [("david", "David"), ("emma", "Emma")] {
            let catalog = vault.catalog(for: name)
            let own = key.documents.filter { $0.holder == id }, others = key.documents.filter { $0.holder != id }
            let said = words(own.flatMap { Array($0.fields.values) + $0.details.map(\.value) }.joined(separator: " "))
            for entry in catalog.entries where !entry.slot.hasPrefix("address.") && !entry.slot.hasPrefix("family.") {
                #expect(words(text(entry)).isSubset(of: said), "\(name)’s \(entry.id) is \(text(entry))")
            }
            let theirs = Set(own.flatMap { document in document.fields.filter { numbers.contains($0.key) }.values })
            for entry in catalog.entries where entry.isSensitive { #expect(theirs.contains(text(entry)), "\(name)’s \(entry.id)") }
            for number in others.flatMap({ document in document.fields.filter { numbers.contains($0.key) }.values }) {
                #expect(!catalog.entries.contains { text($0) == number }, "\(name) has a number of someone else")
            }
        }
        let david = values(vault.catalog(for: "David"))
        #expect(david["you.fullName"] == "DAVID LEE CHEN" && david["you.dateOfBirth"] == "1988-03-05" && david["you.sex"] == "M")
        #expect(david["passport.number"] != nil && david["licence.number"] != nil && david["you.alienNumber"] != nil)
        #expect(david["you.detail.phone"] == nil && david["you.detail.email"] == nil && david["i94.number"] == nil, "Anna’s, or on a lease")
        // Emma has no ID yet: a birth certificate and a vaccination record.
        let emma = values(vault.catalog(for: "Emma"))
        #expect(emma["you.fullName"] == "EMMA LIN CHEN" && emma["you.givenName"] == "EMMA" && emma["you.dateOfBirth"] == "2021-11-03")
        #expect(emma["passport.number"] == nil && emma["you.alienNumber"] == nil)
    }

    /// Yours stays as it was before there were others.
    @Test func yoursHasNothingOfTheirs() throws {
        let key = try HouseholdFixture.key()
        let anna = values(FormCatalog.build(documents: try household(key), overrides: []))
        #expect(anna["you.fullName"] == "ANNA MARIA ERIKSSON" && anna["family.spouse.fullName"] == "David Lee Chen")
        let theirs = key.documents.filter { $0.holder != "anna" }.compactMap { $0.fields["documentNumber"] }
        #expect(!theirs.isEmpty && !theirs.contains { anna.values.contains($0) })
    }

    @Test func relativesAreTurnedAround() throws {
        let vault = people(try household(try HouseholdFixture.key()))
        let david = values(vault.catalog(for: "David"), "family."), emma = values(vault.catalog(for: "Emma"), "family.")
        // Anna's marriage certificate names David, and Emma's birth certificate names both.
        #expect(david["family.spouse.fullName"] == "ANNA MARIA ERIKSSON" && david["family.spouse.dateOfBirth"] == "1990-08-12")
        #expect(david["family.child.fullName#0"] == "EMMA LIN CHEN" && david["family.child.dateOfBirth#0"] == "2021-11-03")
        #expect(!david.keys.contains { $0.contains("mother") || $0.contains("father") || $0.hasSuffix("#1") }, "Lars and Ingrid are Anna’s parents")
        #expect(emma["family.mother.fullName"] == "Anna Maria Eriksson" && emma["family.father.fullName"] == "David Lee Chen")
        #expect(emma["family.mother.nationality"] != nil, "Her certificate doesn’t say it, Anna’s passport does")
        #expect(!emma.keys.contains { $0.contains("spouse") || $0.contains("child") || $0.contains("sibling") })
        for name in ["David", "Emma"] { #expect(!vault.catalog(for: name).entries.contains { $0.slot.hasPrefix("family.") && $0.isSensitive }) }
    }

    /// Their addresses: the lease is everyone's. It doesn't say since when each of you lives there.
    @Test func theHouseholdsAddressIsTheirs() throws {
        let vault = people(try household(try HouseholdFixture.key()))
        for name in ["David", "Emma"] {
            let address = values(vault.catalog(for: name), "address.")
            #expect(address["address.street"] == "88 Pine Ave" && address["address.city"] == "Portland" && address["address.from"] == nil)
        }
        #expect(values(vault.catalog(for: "Emma"), "previousAddress.").isEmpty)
        #expect(vault.catalog(for: "Household").entries.isEmpty && vault.catalog(for: "Anna").entries.isEmpty && vault.catalog(for: "Lars").entries.isEmpty)
    }

    // MARK: Forms

    /// The same form for all three. A field without a value of that person stays empty.
    @Test func aFormGetsOnePersonsValues() throws {
        let documents = try household(try HouseholdFixture.key()), vault = people(documents)
        let labels = ["Family name", "Given names", "Date of birth", "Sex", "Nationality", "Passport number", "A-Number", "Driver’s license number", "Social Security number", "I-94 number",
                      "Email", "Phone", "City", "Date you moved to this address", "Spouse’s full name", "Spouse’s date of birth", "Mother’s full name", "Father’s full name", "Father’s date of birth"]
        let fields = labels.map { FieldDescriptor(id: $0, memoryKey: $0, label: $0, context: "", name: "", autocomplete: nil, inputType: "text", options: [], placeholder: nil, maxLength: nil) }
        func filled(_ catalog: FormCatalog) -> [String: String] {
            let matches = FormMatcher.matches(fields, slots: Set(catalog.slots.map(\.slot)))
            return FormMatcher.assign(fields, matches: matches, catalog: catalog).entries.compactMapValues { catalog.entry($0).map(text) }
        }
        let anna = filled(FormCatalog.build(documents: documents, overrides: [])), david = filled(vault.catalog(for: "David")), emma = filled(vault.catalog(for: "Emma"))
        #expect([anna, david, emma].map { $0["Family name"] } == ["ERIKSSON", "CHEN", "CHEN"])
        #expect([anna, david, emma].map { $0["Given names"] } == ["ANNA MARIA", "DAVID LEE", "EMMA LIN"])
        #expect([anna, david, emma].map { $0["Date of birth"] } == ["1990-08-12", "1988-03-05", "2021-11-03"])
        #expect(Set([anna, david].map { $0["Passport number"] }).count == 2 && emma["Passport number"] == nil)
        #expect([anna, david, emma].map { $0["Spouse’s full name"] } == ["David Lee Chen", "ANNA MARIA ERIKSSON", nil])
        #expect([anna, david, emma].map { $0["Father’s full name"] } == ["Lars Eriksson", nil, "David Lee Chen"])
        #expect([anna, david, emma].map { $0["Mother’s full name"] } == ["Ingrid Eriksson (born Holm)", nil, "Anna Maria Eriksson"])
        #expect(anna["Phone"] != nil && david["Phone"] == nil && emma["Phone"] == nil)
        // The only values that two of you share.
        for (label, value) in david.merging(emma, uniquingKeysWith: { first, _ in first }) where anna[label] == value { #expect(["City", "Nationality"].contains(label), "\(label): \(value)") }
    }

    /// What Safari gets of your family: each of the others with their own catalog, and your name to choose yourself by.
    @Test func sharesEachPersonsOwnValuesWithSafari() async throws {
        let documents = try household(try HouseholdFixture.key())
        var family: AutoFillStore.Family?
        // Another test can save while the vault is being read, and the read then stops.
        for _ in 0..<50 where family == nil {
            guard let facts = await VaultFacts.read(documents) else { continue }
            family = await VaultPublisher.family(in: documents, overrides: [], facts: facts)
        }
        let found = try #require(family)
        #expect(found.owner == "Anna" && found.people.map(\.name) == ["David", "Emma"])
        let vault = VaultPeople(documents: documents, overrides: [])
        for person in found.people {
            #expect(person.entries.map(\.id) == vault.catalog(for: person.name).entries.map(\.id))
        }
    }

    /// A form with fields of every kind. What one person's gets is never what only another of you has.
    @Test func noPlanHoldsAnotherPersonsValue() throws {
        let documents = try household(try HouseholdFixture.key()), vault = people(documents)
        let catalogs = [FormCatalog.build(documents: documents, overrides: [])] + ["David", "Emma"].map(vault.catalog(for:))
        // A field for every value that any of the three has.
        let labels = Set(catalogs.flatMap { $0.slots.map(\.label) })
        let fields = labels.sorted().map { FieldDescriptor(id: $0, memoryKey: $0, label: $0, context: "", name: "", autocomplete: nil, inputType: "text", options: [], placeholder: nil, maxLength: nil) }
        let filled = catalogs.map { catalog in
            WebFillPlan(site: "", fields: fields, matches: FormMatcher.matches(fields, slots: Set(catalog.slots.map(\.slot)))).items(in: catalog)
        }
        // The address and the relatives that a form asks for by relation are about more than one of you.
        func isOwn(_ entry: FormEntry) -> Bool { !["address.", "previousAddress.", "family."].contains { entry.slot.hasPrefix($0) } }
        for (index, items) in filled.enumerated() {
            #expect(!items.isEmpty)
            let own = Set(catalogs[index].entries.map(text))
            let others = Set(catalogs.indices.filter { $0 != index }.flatMap { catalogs[$0].entries.filter(isOwn).map(text) }).subtracting(own)
            for item in items where isOwn(item.entry) {
                #expect(own.contains(text(item.entry)) && !others.contains(text(item.entry)), "\(item.field.label): \(item.entry.id)")
            }
            // Every entry is from this person's catalog, never another's.
            #expect(items.allSatisfy { catalogs[index].entry($0.entry.id)?.sealed == $0.entry.sealed })
        }
        // Numbers are never shared.
        let numbers = filled.map { Set($0.filter(\.entry.isSensitive).map { text($0.entry) }) }
        #expect(numbers[0].isDisjoint(with: numbers[1]) && numbers[0].isDisjoint(with: numbers[2]) && numbers[1].isDisjoint(with: numbers[2]))
    }

    // MARK: When it isn't sure

    @Test func leavesARelativeOutWhenUnsure() throws {
        let you = try add("you", .passport, of: "Li", [.givenNames: "LI", .surname: "WANG", .dateOfBirth: "1990-02-03", .sex: "M"])
        try add("you too", .visa, of: "Li", [.givenNames: "LI", .surname: "WANG", .dateOfBirth: "1990-02-03"])
        var documents = [you]
        func relatives(of name: String = "Mei") -> Set<String> { Set(people(documents + [you]).catalog(for: name).entries.filter { $0.slot.hasPrefix("family.") }.map { text($0) }) }
        let mei = try add("mei", .passport, of: "Mei", [.givenNames: "MEI LING", .surname: "CHEN", .dateOfBirth: "1991-05-06", .sex: "F"])
        documents.append(mei)
        #expect(relatives().isEmpty, "No document says what you are to each other")

        func certificate(_ id: String, _ relation: Relation, _ name: String, born: String? = nil) throws -> SourceDocument {
            var details = ["Name": name]
            details["Date of birth"] = born
            return try add(id, .other, of: "Li", [:], family: [(relation, name, details)])
        }
        documents.append(try certificate("marriage", .spouse, "Mei Chen"))
        #expect(relatives().contains("LI WANG"))
        documents[2] = try certificate("other birthday", .spouse, "Mei Chen", born: "1985-01-01")
        #expect(relatives().isEmpty, "Another Mei Chen")
        documents[2] = try certificate("other surname", .spouse, "Mei Wang")
        #expect(relatives().isEmpty, "It may be someone else")
        documents[2] = try certificate("new surname", .spouse, "Mei Wang", born: "1991-05-06")
        #expect(relatives().contains("LI WANG"), "The birth date says it’s her")
        documents.append(try certificate("earlier marriage", .spouse, "Ana Silva"))
        #expect(relatives().isEmpty, "One of them is in the past")
        documents = [you, mei, try certificate("mother", .mother, "Mei Ling Chen")]
        #expect(relatives().isEmpty, "A mother isn’t younger than her child")
        documents = [you, mei, try certificate("friend", .other, "Mei Ling Chen")]
        #expect(relatives().isEmpty)
        // Her own document names someone else.
        documents = [you, mei, try certificate("married", .spouse, "Mei Chen"), try add("hers", .other, of: "Mei", [:], family: [(.spouse, "Jon Berg", ["Name": "Jon Berg"])])]
        #expect(relatives() == ["Jon Berg", "Berg", "Jon"])
    }

    @Test func turnsAroundOnlyWhatIsSure() {
        #expect(VaultPeople.turned(.spouse, sex: nil) == .spouse && VaultPeople.turned(.sibling, sex: "F") == .sibling)
        #expect(VaultPeople.turned(.mother, sex: "M") == .child && VaultPeople.turned(.father, sex: nil) == .child)
        #expect(VaultPeople.turned(.child, sex: "F") == .mother && VaultPeople.turned(.child, sex: "Male") == .father)
        #expect(VaultPeople.turned(.child, sex: nil) == nil && VaultPeople.turned(.child, sex: "X") == nil && VaultPeople.turned(.other, sex: "F") == nil)
    }

    /// Someone who lives elsewhere keeps their own address. One who moved with you has yours.
    @Test func anAddressIsTheirsOrTheHouseholds() throws {
        let you = try ["a", "b", "c"].map { try add($0, .visa, of: "Li", [.givenNames: "LI", .surname: "WANG"]) }
        let leases = [
            try add("old", .lease, of: "Household", [.address: "412 Alder St, Apt 3B, Seattle, WA 98101", .leaseStartDate: "2020-08-01", .leaseEndDate: "2022-07-31"]),
            try add("new", .lease, of: "Household", [.address: "88 Pine Ave, Portland, OR 97205", .leaseStartDate: "2022-08-01", .leaseEndDate: "2027-07-31"]),
        ]
        func licence(_ address: String, issued: String) throws -> SourceDocument {
            try add("licence " + address, .driversLicense, of: "Mei", [.givenNames: "MEI", .surname: "CHEN", .address: address, .issueDate: issued])
        }
        func address(_ documents: [SourceDocument]) -> [String?] {
            let found = values(people(you + documents).catalog(for: "Mei"))
            return ["address.street", "address.from", "previousAddress.street#0", "previousAddress.to#0"].map { found[$0] }
        }
        let old = try licence("412 ALDER STREET APT 3B, SEATTLE, WA 98101", issued: "2021-01-10"), same = try licence("88 PINE AVE, PORTLAND, OR 97205", issued: "2023-02-01")
        let elsewhere = try licence("5 Elm Rd, Austin, TX 78701", issued: "2021-03-01")
        #expect(address(leases + [old]) == ["88 Pine Ave", nil, "412 ALDER STREET", nil], "She moved with you")
        #expect(address(leases + [same]) == ["88 Pine Ave", nil, nil, nil])
        #expect(address(leases + [elsewhere]) == ["5 Elm Rd", "2021-03-01", nil, nil], "She lives elsewhere")
        #expect(address([leases[0], elsewhere]) == ["5 Elm Rd", "2021-03-01", nil, nil])
        #expect(address([leases[0], try add("visa", .visa, of: "Mei", [.givenNames: "MEI"])]) == [nil, nil, nil, nil], "Nobody lives at an address you left")
    }

    // MARK: Who to choose from

    @Test func offersPeopleWithDocumentsThatNameThem() throws {
        let you = try add("you", .passport, of: "Li", [.givenNames: "LI"]), new = try add("new", .other, of: nil, [.givenNames: "NOAH"]), lease = try add("lease", .lease, of: "Household", [:])
        #expect(VaultPeople.names(in: [you, new, lease]) == ["Li"])
        #expect(VaultPeople.names(in: []).isEmpty && VaultPeople.names(in: [new, lease]).isEmpty)
        let zoe = try add("zoe", .passport, of: "Zoe", [.givenNames: "ZOE"]), mei = try add("mei", .passport, of: "Mei", [.surname: "CHEN"]), blank = try add("blank", .other, of: "Kai", [.issueDate: "2024-01-01"])
        let second = try add("second", .visa, of: "Li", [:])
        #expect(VaultPeople.names(in: [zoe, you, blank, mei, lease, second]) == ["Li", "Mei", "Zoe"], "You first, and nobody without a name")
        mei.state = .reading
        #expect(VaultPeople.names(in: [zoe, you, mei, second]) == ["Li", "Zoe"])
    }
}
