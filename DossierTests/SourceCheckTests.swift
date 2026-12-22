import Foundation
import SwiftData
import Testing
@testable import Dossier

/// What Dossier notices about the files behind your documents each time it opens.
@MainActor
struct SourceCheckTests {
    private let context: ModelContext
    private let document: SourceDocument
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
        document = SourceDocument(contentHash: "passport", fileName: "passport.pdf", kind: .passport, title: "Passport", engine: .privateCloudCompute, pageCount: 1)
        document.bookmark = Data("passport".utf8)
        document.fileModifiedAt = day
        document.fileSize = 100
        context.insert(document)
        try context.save()
    }

    @Test func nothingIsWrittenWhenNothingChanged() {
        SourceCheck(isMissing: false, refreshed: document.bookmark, modified: day.addingTimeInterval(0.4), size: 100).apply(to: document)
        #expect(!context.hasChanges, "A write would draw the Vault again")
        #expect(document.state == .ready && !document.sourceMissing)
    }

    @Test func aFileThatIsGoneIsNoticedAndSoIsItsReturn() {
        SourceCheck(isMissing: true).apply(to: document)
        #expect(document.sourceMissing && document.state == .ready)
        document.missingAcknowledged = true
        SourceCheck(isMissing: true).apply(to: document)
        #expect(document.missingAcknowledged, "You said it's fine, so it doesn't ask again")
        SourceCheck(isMissing: false, refreshed: Data("new place".utf8), modified: day, size: 100).apply(to: document)
        #expect(!document.sourceMissing && !document.missingAcknowledged)
        #expect(document.bookmark == Data("new place".utf8), "Follows the file")
        #expect(document.state == .ready, "Its contents are the same")
    }

    @Test(arguments: [(3.0, 100, true), (0.5, 100, false), (-3.0, 100, true), (0.0, 120, true), (0.0, 100, false)])
    func anEditedFileIsReadAgain(later: TimeInterval, size: Int, isRead: Bool) {
        SourceCheck(isMissing: false, modified: day.addingTimeInterval(later), size: size).apply(to: document)
        #expect((document.state == .queued) == isRead)
    }

    @Test func aFileWithoutADateOrSizeToCompareIsLeftAlone() {
        document.fileSize = 0
        SourceCheck(isMissing: false, modified: day, size: 120).apply(to: document)
        #expect(document.state == .ready, "Its size wasn't kept by earlier versions")
        document.fileModifiedAt = nil
        SourceCheck(isMissing: false, modified: day.addingTimeInterval(60), size: 120).apply(to: document)
        #expect(document.state == .ready)
        document.fileModifiedAt = day
        document.state = .failed
        SourceCheck(isMissing: false, modified: day.addingTimeInterval(60), size: 120).apply(to: document)
        #expect(document.state == .failed, "Only a document that was read")
    }

    @Test func looksAtTheFileBehindABookmark() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        try Data("%PDF-1.4".utf8).write(to: file)
        let bookmark = try FileAccess.bookmark(for: file)
        let check = await SourceCheck.of(bookmark)
        #expect(!check.isMissing && check.size == 8 && check.modified != nil)
        try FileManager.default.removeItem(at: file)
        #expect(await SourceCheck.of(bookmark).isMissing)
    }
}
