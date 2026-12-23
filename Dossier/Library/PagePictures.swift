import Foundation
import Synchronization
import UIKit

/// First pages of documents as pictures, at the size they are shown.
///
/// A picture comes from memory, else from a sealed copy on this iPhone, else from the document's file. It's made
/// once, away from the main actor, and never larger than it is shown.
///
/// A picture shows everything that is on the page. So while Dossier is locked, nothing is read and nothing stays in
/// memory: `open()` and `close()` go with the ordinary values (see `VaultReader`). The copies are sealed with the
/// vault key, their names are keyed hashes, and they aren't backed up.
nonisolated final class PagePictures: @unchecked Sendable {
    static let shared = PagePictures(folder: .cachesDirectory.appending(path: "PagePictures", directoryHint: .isDirectory))

    /// What a picture is for. The number is its width in pixels at 3x.
    enum Size: Int, CaseIterable, Sendable {
        /// The small picture on a card, 106 points wide.
        case card = 320
        /// A paper in a folder, 164 points wide.
        case paper = 492
        /// A paper opened to its page, up to 374 points wide.
        case page = 1122
    }

    struct Source: Hashable, Sendable {
        /// The document's content hash.
        var hash: String
        var bookmark: Data?
        var fileName: String
    }

    /// Makes a picture from a document's file. `waits` is false for a picture made ahead: a file that is still in
    /// iCloud is then left there.
    typealias Maker = @Sendable (_ source: Source, _ size: Size, _ waits: Bool) async -> UIImage?

    /// Posted when Dossier locks. A view then drops the picture it shows.
    static let didClose = Notification.Name("PagePictures.didClose")

    /// About 80 papers, or 15 pages.
    private static let memoryLimit = 100 * 1024 * 1024

    // NSCache is thread-safe.
    private let memory = NSCache<NSString, UIImage>()
    private let copies: PictureCopies
    private let maker: Maker
    /// Pictures made from files at the same time. Each can hold a whole file in memory.
    private let slots = WorkSlots(3)
    private let state = Mutex(State())

    private struct State {
        /// Dossier is on screen and unlocked.
        var isOpen = false
        /// Counts the times Dossier locked. A picture that was still being made then isn't kept.
        var locks = 0
        /// Counts the times everything was deleted. Nobody gets a picture that they asked for before that.
        var wipes = 0
        /// Documents that were removed. A picture that was still being made then isn't kept either.
        var gone: Set<String> = []
        /// Pictures that couldn't be made ahead. The screen may still ask for them.
        var failed: Set<NSString> = []
        /// Callers that wait until Dossier is unlocked.
        var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]
        var jobs: [Job.Key: Job] = [:]
        /// Width divided by height of each first page. Nil until read from the disk.
        var aspects: [String: Double]?
        var savesAspects = false
    }

    /// A picture that is being made, for everyone who asked for it.
    private struct Job {
        struct Key: Hashable { var hash: String; var size: Size; var locks: Int }
        let id: UUID
        let task: Task<UIImage?, Never>
        var callers: Set<UUID>
    }

    init(folder: URL, sealer: Sealer = .shared, limit: Int = PictureCopies.limit, maker: @escaping Maker = PageDrawing.picture) {
        copies = PictureCopies(folder: folder, sealer: sealer, limit: limit)
        self.maker = maker
        memory.totalCostLimit = Self.memoryLimit
    }

    // MARK: Pictures

    /// The picture, if it's in memory: ready to draw.
    func cached(_ hash: String, _ size: Size) -> UIImage? {
        memory.object(forKey: Self.name(hash, size))
    }

    /// The picture, else the same page in another size, to show until the right one is there.
    func closest(_ hash: String, _ size: Size) -> UIImage? {
        cached(hash, size) ?? Size.allCases.reversed().lazy.compactMap { self.cached(hash, $0) }.first
    }

    /// The picture. Waits while Dossier is locked. Nil when the file can't be read, or the task was cancelled.
    func picture(of source: Source, _ size: Size) async -> UIImage? {
        let wipes = state.withLock { $0.wipes }
        while let locks = await whenOpen(), state.withLock({ $0.wipes == wipes }) {
            if let image = cached(source.hash, size) { return image }
            let image = await make(source, size, locks: locks, isAhead: false)
            // Dossier locked meanwhile: ask again when it's open.
            if keep(image, source.hash, size, locks: locks) { return image }
        }
        return nil
    }

    /// Makes the pictures that are missing, one after the other and behind everything else. Stops when the task is
    /// cancelled. A short list also goes into memory, so that it shows at once. A picture that can't be made isn't
    /// tried again before Dossier was locked.
    @concurrent
    func prepare(_ sources: [Source], _ size: Size) async {
        let isShort = sources.count * size.bytes <= Self.memoryLimit / 2
        for source in sources {
            guard let locks = await whenOpen() else { return }
            let name = Self.name(source.hash, size)
            guard cached(source.hash, size) == nil, !state.withLock({ $0.failed.contains(name) }),
                  isShort || copies.isMissing(source.hash, size) else { continue }
            let image = await make(source, size, locks: locks, isAhead: true)
            if image == nil, !Task.isCancelled { state.withLock { _ = $0.failed.insert(name) } }
            if isShort { keep(image, source.hash, size, locks: locks) }
        }
    }

    /// Width divided by height of the first page. Known once any picture of it was made, also after a relaunch. It
    /// says nothing about the document, so it's there while Dossier is locked too: a screen keeps its layout.
    func aspect(of hash: String) -> CGFloat? {
        state.withLock { state in
            if state.aspects == nil { state.aspects = copies.aspects() }
            return state.aspects?[hash].map { CGFloat($0) }
        }
    }

    // MARK: Lock

    /// Dossier is on screen and unlocked.
    func open() {
        let waiting = state.withLock { state in
            state.isOpen = true
            defer { state.waiting = [:] }
            return state.waiting.values
        }
        for caller in waiting { caller.resume() }
    }

    /// Dossier locked or left the screen: every picture goes from memory.
    func close() {
        let wasOpen = state.withLock { state in
            defer {
                state.isOpen = false
                state.locks += 1
                state.failed = []
                memory.removeAllObjects()
            }
            return state.isOpen
        }
        if wasOpen { NotificationCenter.default.post(name: Self.didClose, object: self) }
    }

    /// The iPhone needs memory. The pictures come from their copies again.
    func dropMemory() { memory.removeAllObjects() }

    /// Waits until Dossier is open, and returns how often it locked before. Nil when the task was cancelled.
    private func whenOpen() async -> Int? {
        while !Task.isCancelled {
            if let locks = state.withLock({ $0.isOpen ? $0.locks : nil }) { return locks }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let waits = state.withLock { state in
                        // Checked inside the lock: a cancel that comes later finds the caller in the list.
                        guard !state.isOpen, !Task.isCancelled else { return false }
                        state.waiting[id] = continuation
                        return true
                    }
                    if !waits { continuation.resume() }
                }
            } onCancel: {
                state.withLock { $0.waiting.removeValue(forKey: id) }?.resume()
            }
        }
        return nil
    }

    // MARK: Making

    private static func name(_ hash: String, _ size: Size) -> NSString { "\(hash) \(size.rawValue)" as NSString }

    /// Keeps a picture in memory. False when Dossier locked since `locks`.
    @discardableResult
    private func keep(_ image: UIImage?, _ hash: String, _ size: Size, locks: Int) -> Bool {
        state.withLock { state in
            guard state.isOpen, state.locks == locks else { return false }
            if let image, !state.gone.contains(hash) {
                memory.setObject(image, forKey: Self.name(hash, size), cost: image.bytes)
            }
            return true
        }
    }

    /// Everyone who asks for the same picture at the same time gets the same work. It stops when nobody waits for it.
    private func make(_ source: Source, _ size: Size, locks: Int, isAhead: Bool) async -> UIImage? {
        let key = Job.Key(hash: source.hash, size: size, locks: locks), caller = UUID()
        let task = state.withLock { state in
            if let job = state.jobs[key] {
                state.jobs[key]?.callers.insert(caller)
                if !isAhead { slots.hurry(job.id) }
                return job.task
            }
            state.gone.remove(source.hash)
            let id = UUID()
            let task = Task.detached(priority: isAhead ? .utility : .userInitiated) { [self] in
                let image = await work(source, size, locks: locks, id: id, isAhead: isAhead)
                self.state.withLock { if $0.jobs[key]?.id == id { $0.jobs[key] = nil } }
                return image
            }
            state.jobs[key] = Job(id: id, task: task, callers: [caller])
            return task
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            state.withLock { state in
                guard state.jobs[key]?.callers.remove(caller) != nil, state.jobs[key]?.callers.isEmpty == true else { return }
                state.jobs[key] = nil
                task.cancel()
            }
        }
    }

    /// From the copy, else from the file.
    private func work(_ source: Source, _ size: Size, locks: Int, id: UUID, isAhead: Bool) async -> UIImage? {
        if !copies.isMissing(source.hash, size) {
            let mark = Speed.start(.storedPicture)
            defer { mark.end() }
            if let image = copies.picture(source.hash, size) {
                note(image, of: source.hash)
                return image
            }
        }
        guard !Task.isCancelled else { return nil }
        let image = await slots.run(id, isAhead: isAhead) { [maker] in
            let mark = Speed.start(.newPicture)
            defer { mark.end() }
            return await maker(source, size, !isAhead)
        }
        guard let image else { return nil }
        note(image, of: source.hash)
        // The screen doesn't wait for the copy.
        Task.detached(priority: .utility) { [self] in
            copies.save(image, source.hash, size) {
                state.withLock { $0.isOpen && $0.locks == locks && !$0.gone.contains(source.hash) }
            }
        }
        return image
    }

    // MARK: Aspects

    private func note(_ image: UIImage, of hash: String) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let aspect = Double(image.size.width / image.size.height)
        let isNew = state.withLock { state in
            if state.aspects == nil { state.aspects = copies.aspects() }
            // Two sizes of one page differ by a rounded pixel.
            if let known = state.aspects?[hash], abs(known - aspect) < 0.02 { return false }
            state.aspects?[hash] = aspect
            return true
        }
        if isNew { saveAspects() }
    }

    /// Writes them once for many new ones.
    private func saveAspects() {
        let isFirst = state.withLock { state in
            defer { state.savesAspects = true }
            return !state.savesAspects
        }
        guard isFirst else { return }
        Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(for: .milliseconds(500))
            let aspects = state.withLock { state in
                state.savesAspects = false
                return state.aspects
            }
            if let aspects { copies.save(aspects) }
        }
    }

    // MARK: Forgetting

    /// The document is gone, or its file has other pages now.
    func forget(_ hash: String) {
        let isKnown = state.withLock { state in
            for size in Size.allCases { memory.removeObject(forKey: Self.name(hash, size)) }
            state.gone.insert(hash)
            return state.aspects?.removeValue(forKey: hash) != nil
        }
        if isKnown { saveAspects() }
        Task.detached(priority: .utility) { [copies] in copies.remove(hash) }
    }

    /// A file that waited to be read got its hash: the same pages, under another name.
    func rename(_ old: String, to new: String) {
        let isKnown = state.withLock { state in
            for size in Size.allCases {
                guard let image = memory.object(forKey: Self.name(old, size)) else { continue }
                memory.setObject(image, forKey: Self.name(new, size), cost: image.bytes)
            }
            guard let aspect = state.aspects?[old] else { return false }
            state.aspects?[new] = aspect
            return true
        }
        if isKnown { saveAspects() }
        forget(old)
    }

    /// Removes what is left of documents that are gone.
    func keepOnly(_ hashes: Set<String>) {
        let isChanged = state.withLock { state in
            guard let aspects = state.aspects ?? copies.aspects() else { return false }
            state.aspects = aspects.filter { hashes.contains($0.key) }
            return state.aspects?.count != aspects.count
        }
        if isChanged { saveAspects() }
        copies.keepOnly(hashes)
    }

    /// Everything was deleted from the vault. The copies are gone when this returns.
    func forgetAll() {
        state.withLock { state in
            state.locks += 1
            state.wipes += 1
            state.jobs.values.forEach { $0.task.cancel() }
            state.jobs = [:]
            state.aspects = [:]
            state.failed = []
            memory.removeAllObjects()
        }
        copies.removeAll()
    }
}

nonisolated extension PagePictures.Size {
    /// What a picture of a letter page takes in memory.
    var bytes: Int { rawValue * rawValue * 4 * 13 / 10 }

    /// The size in pixels of a picture of this page: as wide as it's shown. A page taller than two times its width,
    /// such as a receipt, gets no taller than that.
    func pixels(for page: CGSize) -> CGSize {
        guard page.width > 0, page.height > 0 else { return .zero }
        let width = CGFloat(rawValue)
        let scale = min(width / page.width, width * 2 / page.height)
        return CGSize(width: max((page.width * scale).rounded(), 1), height: max((page.height * scale).rounded(), 1))
    }
}

private nonisolated extension UIImage {
    var bytes: Int { Int(size.width * scale) * Int(size.height * scale) * 4 }
}

// MARK: Slots

/// Lets only a few pieces of work run at the same time. Work for the screen goes before work that is done ahead.
nonisolated final class WorkSlots: Sendable {
    private struct Waiter: Sendable {
        let id: UUID
        var isAhead: Bool
        let start: CheckedContinuation<Bool, Never>
    }

    private struct State {
        var free: Int
        var waiters: [Waiter] = []
    }

    private let state: Mutex<State>

    init(_ count: Int) { state = Mutex(State(free: count)) }

    /// Runs the work when a slot is free. Nil when the task was cancelled before that.
    func run<Result: Sendable>(_ id: UUID, isAhead: Bool, _ work: @Sendable () async -> Result?) async -> Result? {
        guard await take(id, isAhead: isAhead) else { return nil }
        defer { give() }
        return await work()
    }

    /// The screen now waits for this work.
    func hurry(_ id: UUID) {
        state.withLock { state in
            guard let index = state.waiters.firstIndex(where: { $0.id == id }) else { return }
            state.waiters[index].isAhead = false
        }
    }

    private func take(_ id: UUID, isAhead: Bool) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { start in
                let isTaken: Bool? = state.withLock { state in
                    if Task.isCancelled { return false }
                    if state.free > 0 {
                        state.free -= 1
                        return true
                    }
                    state.waiters.append(Waiter(id: id, isAhead: isAhead, start: start))
                    return nil
                }
                if let isTaken { start.resume(returning: isTaken) }
            }
        } onCancel: {
            let waiter = state.withLock { state in
                state.waiters.firstIndex { $0.id == id }.map { state.waiters.remove(at: $0) }
            }
            waiter?.start.resume(returning: false)
        }
    }

    private func give() {
        let next = state.withLock { state -> Waiter? in
            guard let index = state.waiters.firstIndex(where: { !$0.isAhead }) ?? state.waiters.indices.first else {
                state.free += 1
                return nil
            }
            return state.waiters.remove(at: index)
        }
        next?.start.resume(returning: true)
    }
}
