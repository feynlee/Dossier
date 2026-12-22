import Foundation
import Synchronization
import UIKit

/// The sealed copies of the page pictures: one file for each picture, so a document's file is opened once and not at
/// every launch.
///
/// Without the vault key, the folder says only how many pictures there are and how large they are. iOS may empty it.
nonisolated final class PictureCopies: Sendable {
    /// Past this, the oldest pictures go.
    static let limit = 80 * 1024 * 1024
    private static let quality: CGFloat = 0.8

    private let folder: URL
    private let sealer: Sealer
    private let limit: Int
    /// What the pictures take on the disk. Nil until counted. The lock also keeps a picture that is being written from
    /// coming back after everything was removed.
    private let total = Mutex<Int?>(nil)

    init(folder: URL, sealer: Sealer, limit: Int) {
        self.folder = folder
        self.sealer = sealer
        self.limit = limit
    }

    // MARK: Pictures

    /// There is no copy yet, and there can be one.
    func isMissing(_ hash: String, _ size: PagePictures.Size) -> Bool {
        !hash.hasPrefix(Self.pending) && file(hash, size).map { !FileManager.default.fileExists(atPath: $0.path) } == true
    }

    /// Opens a copy, ready to draw.
    func picture(_ hash: String, _ size: PagePictures.Size) -> UIImage? {
        guard let file = file(hash, size), let key = try? sealer.keys.standardKey(), let sealed = try? Data(contentsOf: file) else { return nil }
        guard let data = try? Sealer.open(sealed, with: key), let image = UIImage(data: data) else {
            // Damaged, or sealed with a key that is gone.
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return image.preparingForDisplay() ?? image
    }

    /// Writes a copy, unless `isWanted` says at the last moment that it isn't.
    func save(_ image: UIImage, _ hash: String, _ size: PagePictures.Size, if isWanted: () -> Bool) {
        guard isWanted(), !hash.hasPrefix(Self.pending), let file = file(hash, size),
              let data = image.jpegData(compressionQuality: Self.quality),
              let sealed = try? Sealer.seal(data, with: sealer.keys.standardKey()) else { return }
        total.withLock { total in
            guard isWanted(), write(sealed, to: file) else { return }
            total = total.map { $0 + sealed.count } ?? bytes(of: files())
            if let now = total, now > limit { total = trim() }
        }
    }

    /// The hash of a file that hasn't been read yet starts like this. It gets another one soon, so nothing is written.
    private static let pending = "pending-"

    // MARK: Aspects

    /// Width divided by height of the first pages. Empty when nothing was saved, nil when it can't be read now.
    func aspects() -> [String: Double]? {
        guard FileManager.default.fileExists(atPath: aspectFile.path) else { return [:] }
        guard let key = try? sealer.keys.standardKey(), let sealed = try? Data(contentsOf: aspectFile) else { return nil }
        // Damaged, or sealed with a key that is gone: the pictures tell them again.
        return (try? JSONDecoder().decode([String: Double].self, from: Sealer.open(sealed, with: key))) ?? [:]
    }

    func save(_ aspects: [String: Double]) {
        let kept = aspects.filter { !$0.key.hasPrefix(Self.pending) }
        guard let data = try? JSONEncoder().encode(kept), let sealed = try? Sealer.seal(data, with: sealer.keys.standardKey()) else { return }
        total.withLock { _ in _ = write(sealed, to: aspectFile) }
    }

    private var aspectFile: URL { folder.appending(path: "aspects") }

    // MARK: Removing

    func remove(_ hash: String) {
        let files = PagePictures.Size.allCases.compactMap { file(hash, $0) }
        total.withLock { total in
            let before = bytes(of: files)
            for file in files { try? FileManager.default.removeItem(at: file) }
            if let now = total { total = max(now - before, 0) }
        }
    }

    func removeAll() {
        total.withLock { total in
            try? FileManager.default.removeItem(at: folder)
            total = nil
        }
    }

    /// Removes the pictures of every other document.
    func keepOnly(_ hashes: Set<String>) {
        guard (try? sealer.keys.standardKey()) != nil else { return }
        let names = Set(hashes.flatMap { hash in PagePictures.Size.allCases.compactMap { name(hash, $0) } })
        total.withLock { total in
            for file in files() where !names.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
            total = nil
        }
    }

    /// Removes the oldest pictures until a fifth of the room is free again. Returns what the others take.
    private func trim() -> Int {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let all = files().compactMap { file -> (file: URL, date: Date, size: Int)? in
            guard let values = try? file.resourceValues(forKeys: keys) else { return nil }
            return (file, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
        }.sorted { $0.date < $1.date }
        var left = all.reduce(0) { $0 + $1.size }
        for old in all where left > limit * 4 / 5 {
            try? FileManager.default.removeItem(at: old.file)
            left -= old.size
        }
        return left
    }

    // MARK: Files

    /// A hash with the vault key in it: the plain one could tell that you have a certain file.
    private func name(_ hash: String, _ size: PagePictures.Size) -> String? {
        try? sealer.fingerprint("page picture \(hash) \(size.rawValue)").map { String(format: "%02x", $0) }.joined()
    }

    private func file(_ hash: String, _ size: PagePictures.Size) -> URL? {
        name(hash, size).map { folder.appending(path: $0) }
    }

    /// Every picture, without the aspects.
    private func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != aspectFile.lastPathComponent }
    }

    private func bytes(of files: [URL]) -> Int {
        files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Like the vault: unreadable while the iPhone is locked, and in no backup.
    private func write(_ sealed: Data, to file: URL) -> Bool {
        let manager = FileManager.default
        if !manager.fileExists(atPath: folder.path) {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = folder
            try? folder.setResourceValues(values)
        }
        return (try? sealed.write(to: file, options: [.atomic, .completeFileProtection])) != nil
    }
}
