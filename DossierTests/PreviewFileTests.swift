import Foundation
import PDFKit
import Testing
@testable import Dossier

/// The file above the fields of a document: which pages it shows, and when they go.
@MainActor
struct PreviewFileTests {
    private let files = SlowFiles()
    private let old = PreviewFile.Version(bookmark: Data("a file".utf8), hash: "one")
    private let new = PreviewFile.Version(bookmark: Data("another file".utf8), hash: "two")

    private func preview() -> PreviewFile { PreviewFile { [files] bookmark, _ in try await files.load(bookmark) } }

    @Test func anOlderFileNeverComesOverANewerOne() async {
        let preview = preview(), newPages = PDFDocument()
        let first = Task { await preview.open(old, fileName: "old.pdf") }
        await files.wasAsked(for: old)
        // You chose another file while the first one was still coming from iCloud.
        let second = Task { await preview.open(new, fileName: "new.pdf") }
        await files.wasAsked(for: new)
        files.open(new, with: newPages)
        await second.value
        files.open(old, with: PDFDocument())
        await first.value
        #expect(preview.pdf === newPages)
    }

    @Test func aFileThatCantBeOpenedDoesntShowTheOneBefore() async {
        let preview = preview()
        await open(old, with: PDFDocument(), in: preview)
        await open(new, with: nil, in: preview)
        #expect(preview.pdf == nil && preview.errorMessage != nil, "Not the pages of the file before it")
        let pages = PDFDocument()
        await open(old, with: pages, in: preview)
        #expect(preview.pdf === pages && preview.errorMessage == nil, "It can be opened now")
    }

    @Test func pagesThatDidntChangeStayOpen() async {
        let preview = preview(), pages = PDFDocument()
        let waiting = PreviewFile.Version(bookmark: old.bookmark, hash: "\(SourceDocument.pendingPrefix)1")
        await open(waiting, with: pages, in: preview)
        await preview.open(old, fileName: "old.pdf")
        #expect(preview.pdf === pages && files.asked == 1, "Reading a new file doesn't change it")
    }

    @Test func pagesWithANumberGoWhenDossierLocks() async {
        let preview = preview()
        await open(old, with: PDFDocument(), in: preview)
        preview.close()
        #expect(preview.pdf == nil)

        // It locks again while the file opens.
        let opening = Task { await preview.open(old, fileName: "old.pdf") }
        await files.wasAsked(for: old)
        preview.close()
        files.open(old, with: PDFDocument())
        await opening.value
        #expect(preview.pdf == nil)
    }

    private func open(_ version: PreviewFile.Version, with pages: PDFDocument?, in preview: PreviewFile) async {
        let opening = Task { await preview.open(version, fileName: "file.pdf") }
        await files.wasAsked(for: version)
        files.open(version, with: pages)
        await opening.value
    }
}

/// Files that open when a test says so.
@MainActor
private final class SlowFiles {
    private var waiting: [Data: CheckedContinuation<PDFDocument, any Error>] = [:]
    /// How many times a file was asked for.
    private(set) var asked = 0

    func load(_ bookmark: Data?) async throws -> PDFDocument {
        asked += 1
        return try await withCheckedThrowingContinuation { waiting[bookmark ?? Data()] = $0 }
    }

    /// Waits until the preview opens this file. A preview that never does fails its test, so this doesn't wait for ever.
    func wasAsked(for version: PreviewFile.Version) async {
        for _ in 0..<10_000 where waiting[version.bookmark ?? Data()] == nil { await Task.yield() }
    }

    func open(_ version: PreviewFile.Version, with pages: PDFDocument?) {
        let opening = waiting.removeValue(forKey: version.bookmark ?? Data())
        if let pages { opening?.resume(returning: pages) } else { opening?.resume(throwing: CocoaError(.fileNoSuchFile)) }
    }
}
