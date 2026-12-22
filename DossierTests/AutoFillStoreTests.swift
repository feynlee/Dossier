import Foundation
import SwiftData
import Testing
@testable import Dossier

@Suite(.serialized)
struct AutoFillStoreTests {
    /// The list AutoFill reads keeps values sealed, and opens to the same values with the vault key.
    @Test func keepsSealedValuesForTheExtension() throws {
        let entry = FormEntry(slot: "you.familyName", label: "Family name", group: "You", kind: .text, isSensitive: false, sealed: try Sealer.shared.seal("ERIKSSON", sensitive: false))
        AutoFillStore.save([entry])
        defer { AutoFillStore.clear() }
        let snapshot = try #require(AutoFillStore.load())
        #expect(snapshot.entries.count == 1)
        #expect(snapshot.entries[0].sealed != Data("ERIKSSON".utf8))
        #expect(try Sealer.shared.open(snapshot.entries[0].sealed) == "ERIKSSON")
    }

    /// Your family's values are kept apart from yours, and go when you stop sharing them or delete everything.
    @Test func keepsYourFamilyApart() throws {
        defer { AutoFillStore.clear() }
        let family = AutoFillStore.Family(owner: "Anna", people: [.init(name: "Jon", entries: try SamplePerson.spouse(isGated: false))])
        AutoFillStore.save([])
        AutoFillStore.save(family)
        #expect(AutoFillStore.load()?.entries.isEmpty == true)
        let loaded = try #require(AutoFillStore.loadFamily())
        #expect(loaded.owner == "Anna" && loaded.people.map(\.name) == ["Jon"])
        #expect(loaded.people[0].entries.map(\.sealed) == family.people[0].entries.map(\.sealed))

        AutoFillStore.save(nil as AutoFillStore.Family?)
        #expect(AutoFillStore.loadFamily() == nil && AutoFillStore.load() != nil)
        AutoFillStore.save(family)
        AutoFillStore.clear()
        #expect(AutoFillStore.loadFamily() == nil && AutoFillStore.load() == nil)
    }

    /// Off removes your family's copy at once. On again writes it again, even before anything else changed.
    @MainActor
    @Test func writesYourFamilyAgainWhenSharedAgain() async throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = ModelContext(container)
        let before = SafariSharing.sharesFamily
        defer {
            SafariSharing.sharesFamily = before
            AutoFillStore.clear()
        }
        SafariSharing.sharesFamily = true
        let publisher = VaultPublisher()
        /// Another test can save while the vault is being read, and the update then stops.
        func update() async {
            for _ in 0..<50 where AutoFillStore.loadFamily() == nil { await publisher.updateAutoFill(in: context, sharesFamily: true) }
        }
        await update()
        #expect(AutoFillStore.loadFamily() != nil)
        AutoFillStore.save(nil as AutoFillStore.Family?)
        await update()
        #expect(AutoFillStore.loadFamily() != nil)
    }
}
