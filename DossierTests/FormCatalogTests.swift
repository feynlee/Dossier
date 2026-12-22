import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What Dossier offers to fill is yours: a family member's documents never fill your form.
@MainActor
struct FormCatalogTests {
    private let context: ModelContext

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    /// An I-94 with its number, or a travel history without one, added on a day in September.
    private func i94(_ number: String?, of person: String, added day: Int) throws -> SourceDocument {
        let document = SourceDocument(contentHash: "\(person)-\(day)", fileName: "I-94.pdf", kind: .i94, title: "I-94", engine: .onDevice, pageCount: 1)
        document.placement = LibraryPlacement(person: person, category: "Immigration", folder: "I-94 records", name: "I-94 \(day)")
        document.ingestedAt = SimpleDate(year: 2026, month: 9, day: day)!.date
        context.insert(document)
        if let number {
            let fact = Fact(key: .i94Number, sealedValue: Data(number.utf8), sealedHint: nil, status: .verified, check: .pageText, page: 1)
            fact.document = document
            context.insert(fact)
        }
        try context.save()
        return document
    }

    private func number(_ documents: [SourceDocument]) -> String? {
        FormCatalog.build(documents: documents, overrides: []).entries.first { $0.slot == "i94.number" }.map { String(decoding: $0.sealed, as: UTF8.self) }
    }

    @Test func theI94IsYours() throws {
        let hers = try i94("hers", of: "Mei", added: 20)
        let old = try i94("mine, before the last trip", of: "Li", added: 2)
        let mine = try i94("mine", of: "Li", added: 10)
        let history = try i94(nil, of: "Li", added: 12)
        #expect(number([hers, old, mine, history]) == "mine")
        #expect(number([history, mine, old, hers]) == "mine", "In any order")
        #expect(number([hers, history, try i94(nil, of: "Li", added: 13)]) == nil, "Better none than hers")
    }
}
