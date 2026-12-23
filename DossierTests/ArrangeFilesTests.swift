import Foundation
import Testing
@testable import Dossier

/// Where the files of the library go, in iCloud Drive › Dossier.
@MainActor
struct ArrangeFilesTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func eachFileGoesWhereTheLibraryHasIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = folder.appending(path: "Dossier"), inbox = root.appending(path: "Inbox"), own = folder.appending(path: "My files")
        for url in [inbox, own] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let scan = inbox.appending(path: "Scan 1.pdf"), lease = own.appending(path: "lease-final.PDF")
        try Data("scan".utf8).write(to: scan)
        try Data("lease".utf8).write(to: lease)
        func arrange(_ url: URL, as name: String) async throws -> LibraryOrganizer.ArrangedFile? {
            let place = LibraryPlacement(person: "Mei", category: "Identity", folder: "Passports", name: name)
            return await LibraryOrganizer.arrange(try FileAccess.bookmark(for: url), at: place, showingPerson: true, modified: day, root: root)
        }
        func url(of file: LibraryOrganizer.ArrangedFile) -> URL? { FileAccess.resolve(file.bookmark)?.url }

        let moved = try #require(try await arrange(scan, as: "Mei · Passport"))
        #expect(moved.name == "Mei · Passport.pdf" && !moved.isCopy)
        #expect(!FileManager.default.fileExists(atPath: scan.path), "A file Dossier keeps is moved")
        let place = try #require(url(of: moved))
        #expect(Array(place.pathComponents.suffix(4)) == ["Mei", "Identity", "Passports", "Mei · Passport.pdf"])
        #expect(try await arrange(place, as: "Mei · Passport") == nil, "It's there already")

        let copied = try #require(try await arrange(lease, as: "Mei · Lease"))
        #expect(copied.name == "Mei · Lease.pdf" && copied.isCopy && copied.info?.size == 5)
        #expect(try Data(contentsOf: lease) == Data("lease".utf8), "Yours stays where it is")
        #expect(await LibraryOrganizer.arrange(Data("no file".utf8), at: .init(person: "Mei", category: "Identity", folder: "Passports", name: "X"), showingPerson: true, modified: nil, root: root) == nil)
    }
}
