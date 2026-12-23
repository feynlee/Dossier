import Foundation
import SwiftData
import Testing
@testable import Dossier

/// Values as documents print them: addresses written in many ways, and passports in two languages.
@MainActor
struct PrintedValueTests {
    private let box = FieldDescriptor(id: "box", memoryKey: "box", label: "Box")

    // MARK: Addresses

    private func parts(_ address: String) -> [String?] {
        let parts = AddressParts(address)
        return [parts.street, parts.unit, parts.city, parts.state, parts.postalCode]
    }

    @Test func splitsAddressesHoweverTheyAreWritten() {
        #expect(parts("350 5th Ave, New York, New York 10118") == ["350 5th Ave", nil, "New York", "NY", "10118"])
        #expect(parts("88 Pine Ave, Seattle WA 98101") == ["88 Pine Ave", nil, "Seattle", "WA", "98101"])
        #expect(parts("88 Pine Ave Apt 12, New York NY 10001") == ["88 Pine Ave", "12", "New York", "NY", "10001"])
        #expect(parts("88 Pine Ave, Seattle, WA, 98101") == ["88 Pine Ave", nil, "Seattle", "WA", "98101"])
        #expect(parts("88 Pine Ave, Unit 3, Charleston, West Virginia 25301") == ["88 Pine Ave", "3", "Charleston", "WV", "25301"])
        #expect(parts("88 Pine Ave, Washington, District of Columbia 20001-1234") == ["88 Pine Ave", nil, "Washington", "DC", "20001"])
        #expect(parts("88 PINE AVE\nSEATTLE, WA 98101") == ["88 PINE AVE", nil, "SEATTLE", "WA", "98101"])
        #expect(parts("88 Pine Ave, Atlanta, Georgia") == ["88 Pine Ave", nil, "Atlanta", "GA", nil])
        #expect(parts("88 Pine Ave, Washington") == ["88 Pine Ave", nil, "Washington", nil, nil])
        #expect(parts("88 Pine Ave, Seattle 98101") == ["88 Pine Ave", nil, "Seattle", nil, "98101"])
    }

    /// "Ste" is a suite, and "Sterling" is a city.
    @Test func aCityIsNotAUnit() {
        #expect(parts("88 Pine Ave, Sterling Heights, MI 48310") == ["88 Pine Ave", nil, "Sterling Heights", "MI", "48310"])
        #expect(parts("88 Pine Ave, Apartment 4, Aptos, CA 95003") == ["88 Pine Ave", "4", "Aptos", "CA", "95003"])
        #expect(parts("45 Stevens, Sterling, VA 20164") == ["45 Stevens", nil, "Sterling", "VA", "20164"])
        #expect(parts("88 Pine Ave Ste.200, Unity, ME 04988") == ["88 Pine Ave", "200", "Unity", "ME", "04988"])
        #expect(AddressParts.lines("88 Pine Ave, Sterling, VA 20164").street == "88 Pine Ave")
    }

    @Test func aCountryAtTheEndIsNotTheCity() {
        for country in ["USA", "US", "United States", "U.S.A."] {
            #expect(parts("88 Pine Ave, Seattle, WA 98101, \(country)") == ["88 Pine Ave", nil, "Seattle", "WA", "98101"], "\(country)")
        }
        #expect(AddressParts("88 Pine Ave, Seattle, WA 98101").country == "United States")
        let abroad = AddressParts("Av. Reforma 1, Ciudad de Mexico, CDMX 06600, Mexico")
        #expect(abroad.country == "Mexico" && abroad.city == "Ciudad de Mexico" && abroad.postalCode == "06600")
    }

    // MARK: Two languages

    @Test func aPassportInTwoLanguagesSaysTheSame() {
        #expect(Reconciler.normalize("女/F", for: .sex) == Reconciler.normalize("Female", for: .sex))
        #expect(Reconciler.normalize("男 / M", for: .sex) == "M")
        #expect(Reconciler.normalize("四川/SICHUAN", for: .placeOfBirth) == Reconciler.normalize("Sichuan", for: .placeOfBirth))
        #expect(Reconciler.equivalent(Reconciler.normalize("雷/LEI", for: .givenNames), Reconciler.normalize("LEI", for: .givenNames), key: .givenNames))
        #expect(Verifier.matches("李/LI", "LI", key: .surname) && !Verifier.matches("李/LI", "LIU", key: .surname))
        #expect(Verifier.matches("女/F", "F", key: .sex) && Verifier.matches("Female", "F", key: .sex) && !Verifier.matches("男/M", "F", key: .sex))
        #expect(Countries.names(for: "中国/CHINESE")?.first == "China")
        #expect(Countries.names(for: "대한민국 REPUBLIC OF KOREA")?.first == "South Korea")
    }

    @Test func aPassportInTwoLanguagesFillsForms() {
        var list = box
        list.options = ["Male", "Female", "X"]
        #expect(FormMatcher.shown(FormMatcher.candidates(for: "女/F", kind: .sex, part: nil, field: list), in: list) == "Female")
        #expect(FormMatcher.candidates(for: "中国/CHINESE", kind: .country, part: nil, field: box) == ["CHINESE"])
        #expect(TwoScripts.latin("四川省 (SICHUAN)") == "SICHUAN")
        #expect(TwoScripts.latin("Zoë Ström") == "Zoë Ström" && TwoScripts.latin("CONGO (BRAZZAVILLE)") == "CONGO (BRAZZAVILLE)")
        #expect(TwoScripts.latin("李") == "李", "There’s nothing else to write")
    }

    // MARK: One confirmation for the same person

    @Test func aConfirmationIsNotSharedWithAFamilyMember() throws {
        let context = ModelContext(try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ))
        func passport(of name: String, person: String?) throws -> (document: SourceDocument, sex: Fact) {
            let document = SourceDocument(contentHash: "\(name)\(UUID())", fileName: "\(name).pdf", kind: .passport, title: "\(name)’s passport", engine: .onDevice, pageCount: 1)
            document.state = .ready
            document.placement = person.map { LibraryPlacement(person: $0, category: "Travel", folder: "Passports", name: name) }
            context.insert(document)
            func fact(_ key: FactKey, _ value: String, _ status: FactStatus) throws -> Fact {
                let fact = Fact(key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false), sealedHint: nil, status: status, check: .model, page: 1)
                fact.document = document
                context.insert(fact)
                return fact
            }
            _ = try fact(.givenNames, name, .verified)
            let sex = try fact(.sex, "F", .needsReview)
            try context.save()
            return (document, sex)
        }
        let mine = try passport(of: "ANNA MARIA", person: "Anna"), older = try passport(of: "ANNA", person: "Anna")
        let theirs = try passport(of: "LUCAS", person: "Lucas")

        FactEditor.confirm(mine.sex, value: nil, context: context)
        #expect(older.sex.status == .verified)
        #expect(theirs.sex.status == .needsReview, "The page may say something else")

        // The same for a document that's read later, also with a value you typed in Personal information.
        context.insert(ProfileOverride(key: ProfileKey.sex.rawValue, sealedValue: try Sealer.shared.seal("F", sensitive: false), isSensitive: false))
        let later = try passport(of: "LUCAS", person: nil), renewed = try passport(of: "ANNA MARIA", person: nil)
        SharedConfirmation.apply(to: later.document, context: context)
        SharedConfirmation.apply(to: renewed.document, context: context)
        #expect(later.sex.status == .needsReview)
        #expect(renewed.sex.status == .verified)
    }
}
