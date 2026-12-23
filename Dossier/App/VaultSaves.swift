import Foundation
import Observation
import SwiftData
import Synchronization

/// Counts how often the vault was saved, from the first time that something asks.
///
/// Work that pauses between two documents compares the count before it goes on: after a save, a document or a
/// fact that it read can be old, or gone.
nonisolated enum VaultSaves {
    private static let saves = Mutex(0)

    static var count: Int {
        observer
        return saves.withLock { $0 }
    }

    /// Runs at once, on the thread that saves, so the count is right as soon as the save is done.
    private static let observer: Void = {
        _ = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in
            saves.withLock { $0 += 1 }
        }
    }()
}

/// The same count for a view. One that read it is drawn again after the next save.
@Observable
final class ShownSaves {
    static let shared = ShownSaves()
    private(set) var count = 0

    private init() {
        _ = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in
            // At once for a save on the main thread, so that a view is drawn once for the change and the save.
            if Thread.isMainThread {
                MainActor.assumeIsolated { Self.shared.count += 1 }
            } else {
                Task { @MainActor in Self.shared.count += 1 }
            }
        }
    }
}
