import Foundation
import SwiftData
import Testing
@testable import Dossier

/// The free documents, and what happens to the files past them.
@MainActor
struct UnlimitedTests {
    private let context: ModelContext
    private let unlimited: Unlimited

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
        let name = "UnlimitedTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        unlimited = Unlimited(defaults: defaults)
        unlimited.hasLimit = true
    }

    private func files(_ count: Int) throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try (0..<count).map { index in
            let url = folder.appending(path: "File \(index).pdf")
            try Data("file \(index)".utf8).write(to: url)
            return url
        }
    }

    private var count: Int { (try? context.fetchCount(FetchDescriptor<SourceDocument>())) ?? 0 }

    @Test func fiveDocumentsAreFree() {
        #expect(Unlimited.freeDocuments == 5)
        #expect(unlimited.room(for: 0) == 5 && unlimited.room(for: 4) == 1 && unlimited.room(for: 5) == 0)
        #expect(unlimited.room(for: 40) == 0, "A vault from before the limit, or after a refund")
        unlimited.set(isBought: true)
        #expect(unlimited.room(for: 40) > 1000)
    }

    @Test func filesPastTheFreeOnesWait() throws {
        let importer = ImportCoordinator(unlimited: unlimited)
        #expect(importer.add(try files(7), context: context, preferPrivateCloud: false) == 5)
        importer.cancel()
        #expect(count == 5 && importer.held.count == 2)

        importer.dropHeld()
        #expect(importer.held.isEmpty && count == 5, "Not now: nothing is saved of them")
        #expect(importer.add(try files(1), context: context, preferPrivateCloud: false) == 0)
        unlimited.set(isBought: true)
        importer.addHeld(context: context, preferPrivateCloud: false)
        importer.cancel()
        #expect(count == 6 && importer.held.isEmpty, "After the purchase it's added without picking it again")
    }

    @Test func removingADocumentMakesRoom() throws {
        let importer = ImportCoordinator(unlimited: unlimited)
        importer.add(try files(5), context: context, preferPrivateCloud: false)
        importer.cancel()
        #expect(!unlimited.hasRoom(in: context))
        var isRun = false
        unlimited.ifRoom(in: context) { isRun = true }
        #expect(!isRun && unlimited.isOffered)
        if let first = try context.fetch(FetchDescriptor<SourceDocument>()).first { context.delete(first) }
        try context.save()
        #expect(unlimited.hasRoom(in: context))
    }

    @Test func anAddressThatYouTypedInIsNotADocument() throws {
        for index in 0..<5 {
            context.insert(SourceDocument(contentHash: "added-\(index)", fileName: "", kind: .addedByYou, title: "Home", engine: .onDevice, pageCount: 0))
        }
        try context.save()
        #expect(unlimited.room(in: context) == 5)
        let importer = ImportCoordinator(unlimited: unlimited)
        #expect(importer.add(try files(6), context: context, preferPrivateCloud: false) == 5)
        importer.cancel()
        #expect(importer.held.count == 1)
    }

    @Test func aRefundBringsTheLimitBackAndKeepsTheDocuments() throws {
        unlimited.set(isBought: true)
        let importer = ImportCoordinator(unlimited: unlimited)
        importer.add(try files(8), context: context, preferPrivateCloud: false)
        importer.cancel()
        unlimited.set(isBought: false)
        #expect(count == 8 && !unlimited.hasRoom(in: context))
    }
}
