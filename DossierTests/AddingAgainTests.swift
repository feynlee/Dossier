import Foundation
import SwiftData
import Testing
@testable import Dossier

/// Adding a file that's already in the vault, byte for byte: nothing to read, and nothing to ask.
@MainActor
struct AddingAgainTests {
    private let context: ModelContext
    private let passport: SourceDocument
    private let importer = ImportCoordinator()
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
        passport = SourceDocument(contentHash: "abc", fileName: "Passport.pdf", kind: .passport, title: "Passport", engine: .privateCloudCompute, pageCount: 1)
        passport.bookmark = Data("in the vault".utf8)
        passport.fileSize = 42
        passport.fileModifiedAt = day
        context.insert(passport)
        let fact = Fact(key: .expiryDate, sealedValue: Data([1]), sealedHint: nil, status: .verified, check: .userConfirmed, page: 1)
        fact.document = passport
        context.insert(fact)
        try context.save()
    }

    private func added(_ name: String) throws -> SourceDocument {
        let copy = SourceDocument.pending(fileName: name, bookmark: Data("just added".utf8))
        context.insert(copy)
        copy.state = .reading
        try context.save()
        return copy
    }

    private var info: FileAccess.Info { FileAccess.Info(isDownloaded: true, size: 42, modified: day.addingTimeInterval(500)) }

    private func hashes() throws -> [String] { try context.fetch(FetchDescriptor<SourceDocument>()).map(\.contentHash) }

    @Test func aFileInTheVaultIsNotAddedAgain() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let known = folder.appending(path: "Passport.pdf"), other = folder.appending(path: "Lease.pdf")
        for file in [known, other] { try Data(file.path.utf8).write(to: file) }
        passport.bookmark = try FileAccess.bookmark(for: known)

        #expect(importer.add([known, other], context: context, preferPrivateCloud: false) == 1)
        importer.cancel()
        #expect(importer.duplicates.map(\.name) == ["Passport"])
        #expect(try context.fetch(FetchDescriptor<SourceDocument>()).map(\.fileName).sorted() == ["Lease.pdf", "Passport.pdf"])
    }

    @Test func aCopyIsLetGo() throws {
        let readAgain = importer.settle(try added("Copy.pdf"), sameAs: passport, info: info, context: context)
        #expect(try hashes() == ["abc"])
        #expect(!readAgain && passport.state == .ready && passport.facts.count == 1)
        #expect(passport.fileName == "Passport.pdf" && passport.bookmark == Data("in the vault".utf8), "Its own file is still there")
        #expect(importer.duplicates.map(\.file) == ["Copy.pdf"] && importer.duplicates.map(\.name) == ["Passport"])
    }

    @Test func aDocumentWhoseFileIsGoneGetsTheNewOne() throws {
        passport.sourceMissing = true
        passport.missingAcknowledged = true
        let readAgain = importer.settle(try added("Copy.pdf"), sameAs: passport, info: info, context: context)
        #expect(try hashes() == ["abc"])
        #expect(!readAgain && passport.state == .ready && passport.facts.count == 1, "Same pages: what you confirmed stays")
        #expect(passport.fileName == "Copy.pdf" && passport.bookmark == Data("just added".utf8))
        #expect(!passport.sourceMissing && !passport.missingAcknowledged)
        SourceCheck(isMissing: false, modified: info.modified, size: info.size).apply(to: passport)
        #expect(passport.state == .ready, "The new file isn't an edited one")
    }

    @Test func aDocumentThatFailedIsReadAgain() throws {
        passport.state = .failed
        passport.failureReason = ImportCoordinator.fileNotFound
        #expect(importer.settle(try added("Copy.pdf"), sameAs: passport, info: info, context: context))
        #expect(passport.state == .queued && passport.failureReason == nil)
        #expect(passport.bookmark == Data("just added".utf8), "Its file couldn't be found")

        passport.state = .failed
        passport.failureReason = "Reading stopped."
        #expect(importer.settle(try added("Another copy.pdf"), sameAs: passport, info: info, context: context))
        #expect(passport.state == .queued && passport.fileName == "Copy.pdf", "Its file is fine")
        #expect(try hashes() == ["abc"])
    }

    @Test func aDocumentWhoseFileBecameAnothersStillAsks() throws {
        let lease = SourceDocument(contentHash: "lease", fileName: "Lease.pdf", kind: .lease, title: "Lease", engine: .privateCloudCompute, pageCount: 1)
        lease.bookmark = Data("lease".utf8)
        context.insert(lease)
        try context.save()
        #expect(!importer.settle(lease, sameAs: passport, info: info, context: context))
        #expect(lease.state == .awaitingDecision && lease.decision == .duplicate && lease.relatedHash == "abc")
        #expect(importer.duplicates.isEmpty, "You didn't add it now")
        importer.resolve(lease, with: .useNewFile, context: context)
        #expect(try hashes() == ["abc"], "The hash of the pages that were read, not of the ones that are gone")
        #expect(passport.fileName == "Lease.pdf")
    }

    @Test func theMessageCanBeClosed() throws {
        _ = importer.settle(try added("Copy.pdf"), sameAs: passport, info: info, context: context)
        _ = importer.settle(try added("Copy 2.pdf"), sameAs: passport, info: info, context: context)
        #expect(importer.copiesFound == 2)
        importer.dismissDuplicates()
        #expect(importer.duplicates.isEmpty && importer.copiesFound == 0)
    }

    @Test func saysWhatItIsInYourVault() {
        passport.libraryName = "Passport 2019"
        let known = { ImportCoordinator.KnownFile($0, as: passport) }
        #expect(ImportMessage.known([known("IMG_2041.pdf")]) == "IMG_2041.pdf is Passport 2019")
        #expect(ImportMessage.known([known("Passport 2019.pdf")]) == "Passport 2019.pdf")
        #expect(ImportMessage.known(["A.pdf", "B.pdf", "C.pdf", "D.pdf", "E.pdf"].map(known)) == "A.pdf, B.pdf, C.pdf and 2 more")
        #expect(IncomingFiles.notice(copies: [known("Passport.pdf")], found: 1) == "Passport.pdf is already in Dossier")
        #expect(IncomingFiles.notice(copies: ["A.pdf", "B.pdf"].map(known), found: 2) == "2 files are already in Dossier")
        #expect(IncomingFiles.notice(copies: [], found: 0) == nil, "The message was closed")
    }

    @Test func aFileYouHaveIsRecognisedBeforeItIsSaved() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        let data = Data("%PDF-1.4 the same pages".utf8)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await !importer.hasFile(file, context: context))
        passport.contentHash = FileAccess.contentHash(data)
        try context.save()
        #expect(await importer.hasFile(file, context: context))
        passport.sourceMissing = true
        #expect(await !importer.hasFile(file, context: context), "The document needs this file")
    }
}
