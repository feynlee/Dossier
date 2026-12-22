import Foundation

/// Long work on the main actor, done in short turns. Call `pause()` between two steps, such as two documents:
/// after some milliseconds of work it lets the screen draw and touches arrive, and then the work goes on.
struct ShortTurns {
    /// A frame lasts 8 to 16 ms, and most of it belongs to the screen.
    static let length: Duration = .milliseconds(4)

    private var start = ContinuousClock.now

    mutating func pause() async {
        guard ContinuousClock.now - start >= Self.length else { return }
        await Task.yield()
        start = .now
    }
}

/// Short turns for a read of the vault. The read has to stop when something is saved meanwhile: a document or a
/// fact can be gone then. What shows the vault reads it again after a save.
struct VaultTurns {
    private let saves = VaultSaves.count
    private var turns = ShortTurns()

    /// Call this before each document. False when the read has to stop, also because its task was cancelled.
    mutating func pause() async -> Bool {
        await turns.pause()
        return !Task.isCancelled && saves == VaultSaves.count
    }
}
