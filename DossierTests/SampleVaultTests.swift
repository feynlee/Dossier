import Foundation
import Testing
@testable import Dossier

/// The made-up vault that the speed is measured with.
@MainActor
struct SampleVaultTests {
    @Test func theLargeVaultFillsEveryCategory() {
        let samples = SampleVault.large()
        #expect((150...180).contains(samples.count))
        #expect(Set(samples.map(\.placement.category)) == Set(CategoryList.defaults.categories.map(\.name)))
        #expect(Set(samples.map(\.placement.person)) == ["Li", "Mei", "Anna", "Tom", LibraryPlacement.household])
        #expect(Set(samples.map(\.file)).count == samples.count, "Each has a file of its own")
        #expect(Set(samples.map(\.placement.name)).count == samples.count, "The tests find each by its name")
    }

    @Test func theDatesOfTheLargeVaultAreDates() {
        for sample in SampleVault.large() {
            #expect(!sample.facts.isEmpty || !sample.contents.isEmpty)
            #expect(sample.facts.allSatisfy { key, value in !key.isDate || SimpleDate(iso: value) != nil }, "\(sample.file)")
            #expect(sample.trips.allSatisfy { SimpleDate(iso: $0.date) != nil })
        }
    }
}
