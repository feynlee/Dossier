import Foundation

/// What a screen says about a document's file: where it is, and whether it's a PDF. Finding out goes through the
/// file's bookmark and can wait for iCloud, so a screen loads it in a task and never while it draws.
nonisolated struct SourceFile: Equatable, Sendable {
    /// A file that can't be found counts as a PDF.
    var isPDF = true
    /// "iCloud Drive › Documents › IDs": the folder the file is in now. Follows the file if it was moved.
    var location: String?

    /// Looks at the file now. Prefer `load`.
    init(_ bookmark: Data?) {
        guard let url = bookmark.flatMap(FileAccess.resolve)?.url else { return }
        isPDF = FileAccess.isPDF(url)
        location = FolderAccess.displayPath(for: url.deletingLastPathComponent())
    }

    @concurrent
    static func load(_ bookmark: Data?) async -> SourceFile { SourceFile(bookmark) }
}
