import Foundation

/// How a document's file is doing: whether it's still there, where it went, and whether you edited it since
/// Dossier read it.
nonisolated struct SourceCheck: Equatable, Sendable {
    var isMissing: Bool
    /// The bookmark to keep from now on, when the file was moved or renamed.
    var refreshed: Data?
    var modified: Date?
    var size: Int?

    /// Finds the file behind a bookmark: it leads to a moved or renamed file's new place. Away from the main
    /// actor, because the answer comes from the system, and for a file in iCloud it can take a while.
    @concurrent
    static func of(_ bookmark: Data) async -> SourceCheck {
        guard let found = FileAccess.resolve(bookmark) else { return SourceCheck(isMissing: true) }
        guard FileAccess.exists(found.url) else { return SourceCheck(isMissing: true, refreshed: found.refreshed) }
        let info = FileAccess.info(for: found.url)
        return SourceCheck(isMissing: false, refreshed: found.refreshed, modified: info?.modified, size: info?.size)
    }

    /// Whether the file isn't the one that was read, by its date and size then.
    func isEdited(since read: Date?, size readSize: Int) -> Bool {
        guard let modified, let read else { return false }
        return abs(modified.timeIntervalSince(read)) >= 1 || (size != nil && size != readSize && readSize > 0)
    }

    /// Writes what is different on the document, and nothing else. Each write, also of the same value, draws the
    /// screens that show the document again and saves the vault.
    @MainActor
    func apply(to document: SourceDocument) {
        if !isMissing, document.missingAcknowledged { document.missingAcknowledged = false }
        if document.sourceMissing != isMissing { document.sourceMissing = isMissing }
        if let refreshed, refreshed != document.bookmark { document.bookmark = refreshed }
        // A file you edited is read again, so each file has one current result.
        if document.state == .ready, isEdited(since: document.fileModifiedAt, size: document.fileSize) { document.state = .queued }
    }
}
