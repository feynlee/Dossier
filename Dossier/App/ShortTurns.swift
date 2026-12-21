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
