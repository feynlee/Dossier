import Foundation
import PDFKit
import Synchronization
import Testing
import UIKit
@testable import Dossier

/// Pictures of first pages: where they come from, and what is left of them.
struct PagePicturesTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "PagePictures-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let sealer = Sealer(keys: VaultKeys())
    private let passport = PagePictures.Source(hash: "hash-of-the-passport", bookmark: Data("passport".utf8), fileName: "passport.pdf")
    private let lease = PagePictures.Source(hash: "hash-of-the-lease", bookmark: Data("lease".utf8), fileName: "lease.pdf")

    /// A store that is open, and draws pages with `maker`.
    private func store(limit: Int = PictureCopies.limit, maker: Maker) -> PagePictures {
        let pictures = PagePictures(folder: folder, sealer: sealer, limit: limit) { await maker.make($0, $1, waits: $2) }
        pictures.open()
        return pictures
    }

    /// The files in the store's folder.
    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
    }

    /// Only finished files: one that is being written has another name.
    private var pictureFiles: [URL] { files.filter { $0.lastPathComponent.allSatisfy(\.isHexDigit) } }

    /// The aspects and this many pictures are written.
    private func hasCopies(_ count: Int) -> Bool {
        pictureFiles.count == count && files.contains { $0.lastPathComponent == "aspects" }
    }

    // MARK: Memory and copies

    @Test func aPictureIsMadeOnceAndThenComesFromMemory() async {
        let maker = Maker()
        let pictures = store(maker: maker)
        #expect(pictures.cached(passport.hash, .paper) == nil)
        #expect(pictures.aspect(of: passport.hash) == nil)
        let picture = await pictures.picture(of: passport, .paper)
        #expect(picture?.size.width == 492)
        #expect(pictures.cached(passport.hash, .paper) === picture)
        #expect(await pictures.picture(of: passport, .paper) === picture)
        #expect(maker.made == ["hash-of-the-passport 492"])
        #expect(pictures.closest(passport.hash, .page) === picture, "the paper, until the page is there")
    }

    @Test func afterARelaunchItComesFromItsCopy() async {
        let first = Maker()
        let before = store(maker: first)
        _ = await before.picture(of: passport, .paper)
        #expect(await eventually { hasCopies(1) }, "the picture and the aspects")

        let second = Maker()
        let after = store(maker: second)
        let aspect = after.aspect(of: passport.hash)
        #expect(aspect.map { abs($0 - 0.8) < 0.01 } == true, "known at once, before any picture is read")
        #expect(after.cached(passport.hash, .paper) == nil)
        #expect(await after.picture(of: passport, .paper)?.size.width == 492)
        #expect(second.made.isEmpty)
    }

    @Test func nothingReadableIsOnTheDisk() async throws {
        let pictures = store(maker: Maker())
        let picture = try #require(await pictures.picture(of: passport, .card))
        let plain = try #require(picture.jpegData(compressionQuality: 0.8))
        #expect(await eventually { hasCopies(1) })
        for file in files {
            let data = try Data(contentsOf: file)
            #expect(data.range(of: plain.prefix(8)) == nil && data.range(of: Data(passport.hash.utf8)) == nil)
            #expect(!file.lastPathComponent.contains(passport.hash))
        }
        let other = PagePictures(folder: folder.appending(path: "none"), sealer: sealer) { _, _, _ in nil }
        #expect(other.aspect(of: passport.hash) == nil)
    }

    @Test func aDamagedCopyIsMadeAgain() async throws {
        _ = await store(maker: Maker()).picture(of: passport, .paper)
        #expect(await eventually { pictureFiles.count == 1 })
        try Data("damaged".utf8).write(to: try #require(pictureFiles.first))
        let maker = Maker()
        #expect(await store(maker: maker).picture(of: passport, .paper) != nil)
        #expect(maker.made.count == 1)
    }

    @Test func theOldestCopiesGoWhenThereAreTooMany() throws {
        let picture = page(CGSize(width: 40, height: 50))
        PictureCopies(folder: folder, sealer: sealer, limit: .max).save(picture, "document 0", .paper) { true }
        let bytes = try Data(contentsOf: try #require(pictureFiles.first)).count
        let copies = PictureCopies(folder: folder, sealer: sealer, limit: bytes * 10)
        for index in 1...10 {
            // Written at the same moment, their order would be a guess.
            for file in pictureFiles where date(file) > Date(timeIntervalSince1970: 1000) {
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index))], ofItemAtPath: file.path)
            }
            copies.save(picture, "document \(index)", .paper) { true }
        }
        #expect(pictureFiles.count == 8, "a fifth of the room is free again")
        #expect((0...10).filter { copies.isMissing("document \($0)", .paper) } == [0, 1, 2], "the oldest went")
    }

    private func date(_ file: URL) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? .distantPast
    }

    // MARK: Lock

    @Test func whileDossierIsLockedNothingIsReadAndNothingStays() async {
        let maker = Maker()
        let pictures = store(maker: maker)
        _ = await pictures.picture(of: passport, .paper)
        pictures.close()
        #expect(pictures.cached(passport.hash, .paper) == nil)
        let asked = Task { await pictures.picture(of: lease, .paper) }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(maker.made.count == 1, "waits until Dossier is open")
        #expect(pictures.aspect(of: passport.hash) != nil, "the layout stays")
        pictures.open()
        #expect(await asked.value?.size.width == 492)
    }

    @Test func aPictureThatWasBeingMadeWhenDossierLockedIsNotKept() async {
        let maker = Maker(isHeld: true)
        let pictures = store(maker: maker)
        let asked = Task { await pictures.picture(of: passport, .paper) }
        #expect(await eventually { maker.made.count == 1 })
        pictures.close()
        maker.release()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(pictures.cached(passport.hash, .paper) == nil)
        #expect(pictureFiles.isEmpty)
        pictures.open()
        #expect(await asked.value != nil, "the screen gets it once Dossier is open again")
        #expect(maker.made.count == 2)
    }

    @Test func aCallerThatStopsWaitingForTheUnlockGoesOn() async {
        let pictures = store(maker: Maker())
        pictures.close()
        let asked = Task { await pictures.picture(of: passport, .paper) }
        try? await Task.sleep(for: .milliseconds(20))
        asked.cancel()
        #expect(await asked.value == nil)
    }

    // MARK: Sharing work

    @Test func twoCallersGetOnePicture() async {
        let maker = Maker(isHeld: true)
        let pictures = store(maker: maker)
        let first = Task { await pictures.picture(of: passport, .page) }
        let second = Task { await pictures.picture(of: passport, .page) }
        #expect(await eventually { maker.made.count == 1 })
        // The first one goes: the other still gets it.
        first.cancel()
        try? await Task.sleep(for: .milliseconds(20))
        maker.release()
        #expect(await second.value?.size.width == 1122)
        #expect(maker.made.count == 1 && !maker.wasCancelled)
    }

    @Test func workThatNobodyWaitsForStops() async {
        let maker = Maker(isHeld: true)
        let pictures = store(maker: maker)
        let asked = Task { await pictures.picture(of: passport, .page) }
        #expect(await eventually { maker.made.count == 1 })
        asked.cancel()
        #expect(await eventually { maker.wasCancelled })
        maker.release()
        _ = await asked.value
        #expect(pictures.cached(passport.hash, .page) == nil)
    }

    @Test func onlyAFewAreMadeAtTheSameTime() async {
        let maker = Maker(isHeld: true)
        let pictures = store(maker: maker)
        let asked = (0..<8).map { index in
            Task { await pictures.picture(of: PagePictures.Source(hash: "document \(index)", bookmark: nil, fileName: ""), .card) }
        }
        #expect(await eventually { maker.made.count == 3 })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(maker.made.count == 3)
        maker.release()
        for task in asked { #expect(await task.value != nil) }
        #expect(maker.made.count == 8)
    }

    // MARK: Ahead

    @Test func onlyMissingPicturesAreMadeAhead() async {
        let maker = Maker()
        let pictures = store(maker: maker)
        _ = await pictures.picture(of: passport, .paper)
        await pictures.prepare([passport, lease], .paper)
        #expect(maker.made == ["hash-of-the-passport 492", "hash-of-the-lease 492"])
        #expect(maker.waits == [true, false], "a file in iCloud isn't downloaded for a picture made ahead")
        #expect(pictures.cached(lease.hash, .paper) != nil, "a short list is ready to show")
    }

    @Test func makingAheadStopsWithItsTask() async {
        let maker = Maker(isHeld: true)
        let pictures = store(maker: maker)
        let ahead = Task { await pictures.prepare([passport, lease], .paper) }
        #expect(await eventually { maker.made.count == 1 })
        ahead.cancel()
        maker.release()
        await ahead.value
        #expect(maker.made.count == 1)
    }

    @Test func aPictureThatCannotBeMadeIsTriedOnceAhead() async {
        let maker = Maker(fails: true)
        let pictures = store(maker: maker)
        await pictures.prepare([passport], .paper)
        await pictures.prepare([passport], .paper)
        #expect(maker.made.count == 1)
        #expect(await pictures.picture(of: passport, .paper) == nil)
        #expect(maker.made.count == 2, "the screen asks again")
        pictures.close()
        pictures.open()
        await pictures.prepare([passport], .paper)
        #expect(maker.made.count == 3, "the file may be back")
    }

    // MARK: Forgetting

    @Test func aDocumentRemovedWhileItsPictureIsMadeLeavesNothing() async {
        let maker = Maker(isHeld: true)
        let pictures = store(maker: maker)
        let asked = Task { await pictures.picture(of: passport, .paper) }
        #expect(await eventually { maker.made.count == 1 })
        pictures.forget(passport.hash)
        maker.release()
        _ = await asked.value
        #expect(pictures.cached(passport.hash, .paper) == nil)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(pictureFiles.isEmpty)
        #expect(await pictures.picture(of: passport, .paper) != nil, "added again")
        #expect(await eventually { pictureFiles.count == 1 })
    }

    @Test func nobodyGetsAPictureAfterEverythingWasDeleted() async {
        let maker = Maker(isHeld: true)
        let pictures = store(maker: maker)
        let asked = Task { await pictures.picture(of: passport, .paper) }
        #expect(await eventually { maker.made.count == 1 })
        pictures.forgetAll()
        maker.release()
        #expect(await asked.value == nil)
        #expect(maker.made.count == 1 && pictureFiles.isEmpty)
    }

    @Test func aRemovedDocumentLeavesNothing() async {
        let pictures = store(maker: Maker())
        _ = await pictures.picture(of: passport, .paper)
        _ = await pictures.picture(of: passport, .page)
        _ = await pictures.picture(of: lease, .paper)
        #expect(await eventually { hasCopies(3) })
        pictures.forget(passport.hash)
        #expect(pictures.cached(passport.hash, .paper) == nil && pictures.aspect(of: passport.hash) == nil)
        #expect(await eventually { pictureFiles.count == 1 })
        #expect(pictures.cached(lease.hash, .paper) != nil)
        let maker = Maker()
        #expect(await eventually { store(maker: maker).aspect(of: passport.hash) == nil })
        #expect(store(maker: maker).aspect(of: lease.hash) != nil)
    }

    @Test func picturesOfDocumentsThatAreGoneAreCleanedUp() async {
        let pictures = store(maker: Maker())
        _ = await pictures.picture(of: passport, .paper)
        _ = await pictures.picture(of: lease, .paper)
        #expect(await eventually { hasCopies(2) })
        pictures.keepOnly([lease.hash])
        #expect(pictureFiles.count == 1)
        #expect(pictures.aspect(of: passport.hash) == nil && pictures.aspect(of: lease.hash) != nil)
    }

    @Test func deletingEverythingRemovesTheFolderAtOnce() async {
        let pictures = store(maker: Maker())
        _ = await pictures.picture(of: passport, .paper)
        #expect(await eventually { hasCopies(1) })
        pictures.forgetAll()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(pictures.cached(passport.hash, .paper) == nil && pictures.aspect(of: passport.hash) == nil)
        try? await Task.sleep(for: .milliseconds(600))
        #expect(pictureFiles.isEmpty, "a copy that was still being written doesn't come back")
    }

    @Test func aFileKeepsItsPictureWhenItIsRead() async {
        let maker = Maker()
        let pictures = store(maker: maker)
        let added = PagePictures.Source(hash: "\(SourceDocument.pendingPrefix)1", bookmark: nil, fileName: "")
        let picture = await pictures.picture(of: added, .paper)
        pictures.rename(added.hash, to: passport.hash)
        #expect(pictures.cached(passport.hash, .paper) === picture)
        #expect(pictures.aspect(of: passport.hash) != nil && pictures.aspect(of: added.hash) == nil)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(pictureFiles.isEmpty, "a file that waits to be read gets no copy")
    }

    // MARK: Sizes

    @Test func aPictureIsAsWideAsItIsShown() {
        #expect(PagePictures.Size.paper.pixels(for: CGSize(width: 612, height: 792)) == CGSize(width: 492, height: 637))
        #expect(PagePictures.Size.card.pixels(for: CGSize(width: 1586, height: 1000)) == CGSize(width: 320, height: 202))
        #expect(PagePictures.Size.page.pixels(for: CGSize(width: 200, height: 2000)) == CGSize(width: 224, height: 2244), "a receipt")
        #expect(PagePictures.Size.page.pixels(for: .zero) == .zero)
    }

    @Test func drawsThePagesOfFiles() throws {
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            UIColor.black.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 612, height: 396))
        }
        let upright = try #require(PageDrawing.picture(pdf, fileName: "a.pdf", .paper))
        #expect(upright.cgImage?.width == 492 && upright.cgImage?.height == 637)

        let document = try #require(PDFDocument(data: pdf))
        document.page(at: 0)?.rotation = 90
        let turnedPDF = try #require(document.dataRepresentation())
        let turned = try #require(PageDrawing.picture(turnedPDF, fileName: "a.pdf", .paper))
        #expect(turned.cgImage?.width == 492 && turned.cgImage?.height == 380)

        let photo = page(CGSize(width: 900, height: 600))
        let sideways = UIImage(cgImage: try #require(photo.cgImage), scale: 1, orientation: .right)
        let png = try #require(UIGraphicsImageRenderer(size: photo.size).image { _ in photo.draw(at: .zero) }.pngData())
        let picture = try #require(PageDrawing.picture(png, fileName: "a.png", .card))
        #expect(picture.cgImage?.width == 320)
        let jpeg = try #require(sideways.jpegData(compressionQuality: 1))
        let upright2 = try #require(PageDrawing.picture(jpeg, fileName: "a.jpg", .card))
        #expect(upright2.cgImage?.width == 320 && upright2.cgImage?.height == 480)
    }
}

/// Draws white pages and counts them. Held, it waits until you let it go on.
private nonisolated final class Maker: Sendable {
    private struct State {
        var made: [String] = []
        var waits: [Bool] = []
        var isHeld: Bool
        var wasCancelled = false
    }

    private let state: Mutex<State>
    private let fails: Bool

    init(isHeld: Bool = false, fails: Bool = false) {
        state = Mutex(State(isHeld: isHeld))
        self.fails = fails
    }

    var made: [String] { state.withLock { $0.made } }
    var waits: [Bool] { state.withLock { $0.waits } }
    var wasCancelled: Bool { state.withLock { $0.wasCancelled } }

    func release() { state.withLock { $0.isHeld = false } }

    @concurrent
    func make(_ source: PagePictures.Source, _ size: PagePictures.Size, waits: Bool) async -> UIImage? {
        state.withLock { state in
            state.made.append("\(source.hash) \(size.rawValue)")
            state.waits.append(waits)
        }
        while state.withLock({ $0.isHeld }) {
            if Task.isCancelled { state.withLock { $0.wasCancelled = true } }
            // Not `Task.sleep`, which ends at once in a cancelled task.
            await Task.yield()
        }
        return fails || Task.isCancelled ? nil : page(CGSize(width: size.rawValue, height: size.rawValue * 5 / 4))
    }
}

private nonisolated func page(_ size: CGSize) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { $0.fill(CGRect(origin: .zero, size: size)) }
}

/// Waits for something that happens in the background, for five seconds at most.
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
