import Foundation
import SwiftData

/// The words of every document, ready to search: joined, and folded so that case doesn't matter. Making it takes
/// a moment, and then each letter you type finds its documents at once.
///
/// It has your ordinary values in the clear, never a number. `VaultReader` keeps it, only while you search, and
/// drops it with the other open values when Dossier locks.
nonisolated struct SearchText: Sendable {
    /// What a search goes through in one document, as it was read.
    struct Source: Sendable {
        let id: PersistentIdentifier
        let words: [String]
    }

    private var entries: [(id: PersistentIdentifier, text: [UInt8])] = []

    @concurrent
    static func make(_ sources: [Source]) async -> SearchText {
        var text = SearchText()
        // A character that nobody types goes between them, so a match never runs from one into the next.
        for source in sources where !Task.isCancelled {
            text.entries.append((source.id, folded(source.words.joined(separator: "\u{0}"))))
        }
        return text
    }

    /// The documents that have `query` in one of their words or values, in the way of
    /// `localizedCaseInsensitiveContains`. Stops early, with only some of them, when its task is cancelled.
    @concurrent
    func documents(with query: String) async -> Set<PersistentIdentifier> {
        let query = Self.folded(query)
        var found = Set<PersistentIdentifier>()
        for entry in entries where !Task.isCancelled && Self.contains(query, in: entry.text) { found.insert(entry.id) }
        return found
    }

    /// Letters that differ only in case, or in how an accent is stored, get the same bytes.
    private static func folded(_ text: String) -> [UInt8] {
        Array(text.folding(options: .caseInsensitive, locale: .current).precomposedStringWithCanonicalMapping.utf8)
    }

    /// In UTF-8 a match can't start in the middle of a letter, so comparing bytes is enough.
    private static func contains(_ query: [UInt8], in text: [UInt8]) -> Bool {
        guard let first = query.first else { return true }
        return query.withUnsafeBytes { query in
            text.withUnsafeBytes { text in
                guard let queryStart = query.baseAddress, var start = text.baseAddress else { return false }
                var left = text.count
                while left >= query.count, let next = memchr(start, Int32(first), left - query.count + 1) {
                    if memcmp(next, queryStart, query.count) == 0 { return true }
                    left -= start.distance(to: UnsafeRawPointer(next)) + 1
                    start = UnsafeRawPointer(next) + 1
                }
                return false
            }
        }
    }
}

extension SearchText.Source {
    /// A document's title, file, type, place in the library, and the facts you can read without Face ID. Numbers
    /// stay hidden, so their last digits don't match.
    @MainActor
    init(_ document: SourceDocument) {
        id = document.persistentModelID
        var words = [
            document.title, document.fileName, document.kind.displayName,
            document.libraryCategory, document.libraryFolder, document.libraryPerson,
        ].compactMap { $0 }
        for fact in document.facts {
            guard !fact.isSensitive, fact.status != .superseded else { continue }
            words.append(fact.displayLabel)
            if let value = VaultReader.value(of: fact) { words.append(value) }
        }
        self.words = words
    }
}
