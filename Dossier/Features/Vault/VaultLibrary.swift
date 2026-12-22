import Foundation
import SwiftData
import SwiftUI

/// Everything the Vault shows, as plain values with their text ready. Worked out in one pass when a document,
/// the Key documents or the categories change, and handed down to the views, which only draw it.
nonisolated struct VaultLibrary: Equatable, Sendable {
    /// Documents in use, the last one added first.
    var current: [VaultRow] = []
    /// Expired and renewed documents, the last one that ended first.
    var ended: [VaultRow] = []
    /// Key documents, top of the screen first.
    var cards: [VaultCard] = []
    /// Documents that need you.
    var notices: [VaultNotice] = []
    /// Documents with no place in the library yet.
    var unplaced: [VaultRow] = []
    var shelves: [VaultShelf] = []
    /// Folder names to jump to from an empty search, in shelf order.
    var suggestions: [String] = []
    /// Documents with fields Dossier wasn't sure about.
    var toCheck = 0
    var hasReadDocuments = false

    var count: Int { current.count + ended.count }
    var isEmpty: Bool { count == 0 }

    init() {}

    /// The items come in the order they were added, the last one first.
    init(_ items: [VaultItem], keys: KeyDocuments, categories: CategoryList, today: SimpleDate) {
        // Everything below goes by an item's index, so items aren't copied around.
        let found = DocumentLifecycle.statuses(items.map(\.entry), today: today)
        let statuses = items.map { found[$0.hash] ?? $0.entry.status }
        let rows = zip(items, statuses).map { $0.row($1) }

        current = items.indices.filter { !statuses[$0].isEnded }.map { rows[$0] }
        ended = DocumentLifecycle.ordered(items.indices.filter { statuses[$0].isEnded }, status: { statuses[$0] }, ended: { statuses[$0].endedOn })
            .map { rows[$0] }
        unplaced = items.indices.filter { items[$0].placement == nil }.map { rows[$0] }
        let notices = items.compactMap(\.notice)
        self.notices = notices.filter { $0.need == .decision } + notices.filter { $0.need == .file }
        toCheck = items.count { $0.state == .ready && $0.toCheck > 0 }
        hasReadDocuments = items.contains(where: \.hasBeenRead)

        let placed = items.indices.compactMap { index in items[index].placement.map { (item: index, placement: $0) } }
        let keyDocuments = placed.map(\.item).filter {
            items[$0].hasBeenRead && keys.contains(hash: items[$0].hash, kind: items[$0].kind, isInUse: !statuses[$0].isEnded)
        }
        cards = keys.sorted(keyDocuments, hash: { items[$0].hash }, kind: { items[$0].kind }, person: { items[$0].person ?? "" })
            .map { VaultCard(items[$0]) }

        shelves = LibraryGroups.sections(placed, person: nil, status: { statuses[$0] }, categories: categories).map { section in
            VaultShelf(category: section.category, folders: section.folders.map { folder in
                VaultFolder(
                    name: folder.name, tile: VaultTile(folder.items.map { items[$0] }, statuses: folder.items.map { statuses[$0] }),
                    rows: folder.items.map { rows[$0] }
                )
            })
        }
        var seen = Set<String>()
        suggestions = shelves.flatMap { shelf in
            shelf.folders.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }.filter { seen.insert($0).inserted }
    }

    /// The documents a list shows: every one, or the ones a search found.
    func shown(_ found: Set<PersistentIdentifier>?) -> [PersistentIdentifier] {
        let every = current.map(\.id) + ended.map(\.id)
        return found.map { found in every.filter { found.contains($0) } } ?? every
    }

    func folder(_ route: LibraryFolderRoute) -> VaultFolder? {
        shelf(route.category)?.folders.first { $0.name == route.folder }
    }

    func shelf(_ category: String) -> VaultShelf? {
        shelves.first { $0.category == category }
    }
}

/// One category: a shelf in the Vault.
nonisolated struct VaultShelf: Identifiable, Equatable, Sendable {
    let category: String
    let folders: [VaultFolder]
    var id: String { category }
}

/// One folder of a category: a tile on its shelf, and a list of its documents.
nonisolated struct VaultFolder: Identifiable, Equatable, Sendable {
    let name: String
    let tile: VaultTile
    /// In use first, then expired and renewed ones.
    let rows: [VaultRow]
    var id: String { name }

    /// The document to open at once, when the folder has only one.
    var onlyDocument: VaultRow? { rows.count == 1 ? rows.first : nil }
}

/// A folder's tile: about its one document, or about all of them together.
nonisolated struct VaultTile: Equatable, Sendable {
    let symbol: String
    let badge: TileBadge
    let subtitle: String
    /// How many documents, when there are several.
    let count: Int?
    /// Its documents' content hashes.
    let hashes: [String]

    init(_ items: [VaultItem], statuses: [DocumentLifecycle.Status]) {
        symbol = items.first?.kind.symbol ?? "folder"
        hashes = items.map(\.hash)
        let badges = zip(items, statuses).map { $0.badge($1) }
        if items.count == 1 {
            badge = badges[0]
            subtitle = items[0].tileSubtitle(statuses[0])
            count = nil
        } else {
            badge = Self.badge(of: badges, isRenewed: statuses.first?.isRenewed == true)
            subtitle = LibraryGroups.years(items.flatMap(\.period.dates)) ?? "\(items.count) documents"
            count = items.count
        }
    }

    /// The badge of the document that most needs you. Ended ones count only when all have ended.
    private static func badge(of badges: [TileBadge], isRenewed: Bool) -> TileBadge {
        let inUse = badges.filter { !$0.isEnded }
        if inUse.isEmpty { return isRenewed ? .renewed : .expired }
        return [.review, .expiring, .reading].first { inUse.contains($0) } ?? .verified
    }

    /// What a dragged tile carries: its documents' content hashes, one per line.
    var dragPayload: String { hashes.joined(separator: "\n") }

    static func hashes(inPayload items: [String]) -> [String] {
        items.flatMap { $0.split(separator: "\n").map(String.init) }
    }
}

/// A Key document's card.
nonisolated struct VaultCard: Identifiable, Equatable, Sendable {
    let id: PersistentIdentifier
    let hash: String
    let kind: DocumentKind
    /// "Passport", or a document's own title when it has no set kind.
    let type: String
    /// "Passport · Li": its type and whose it is.
    let title: String
    let number: FieldValue?
    let holder: String?
    let expires: String?
    let isExpiring: Bool
    /// For the picture of its first page.
    let fileName: String
    let bookmark: Data?
    /// Its name in the library, which UI tests find it by.
    let name: String

    init(_ item: VaultItem) {
        id = item.id
        hash = item.hash
        kind = item.kind
        type = item.kind == .other ? item.title : item.kind.displayName
        title = WalletText.title(kind: type, person: item.person)
        number = item.card?.number
        holder = item.card?.holder
        expires = item.expiry?.display
        isExpiring = item.badge == .expiring
        fileName = item.fileName
        bookmark = item.card?.bookmark
        name = item.name
    }
}

/// Copies the documents and works out the library from them, again only when something in the copies changed.
final class VaultLibraryMaker {
    private struct Source: Hashable {
        var items: [VaultItem]
        var keys: String
        var categories: String
        /// Renewals start and documents end as the days go by.
        var today: SimpleDate
    }

    /// The last library, and a hash of what it was made from. The copies aren't kept: they hold more of your
    /// details than the Vault shows.
    private var made: (source: Int, library: VaultLibrary)?

    /// The library of these documents, given newest first, with the saved Key documents and categories.
    func library(of documents: [SourceDocument], keys: String, categories: String) -> VaultLibrary {
        let mark = Speed.start(.library)
        defer { mark.end() }
        let dates = VaultItem.Dates()
        let keyDocuments = KeyDocuments(json: keys)
        // The first pass can come before Dossier is active, when the key isn't kept in memory yet.
        let items = VaultKeys.shared.keepingStandardKey {
            VaultFacts.reuse(for: documents) {
                documents.compactMap { $0.isGone ? nil : VaultItem($0, keys: keyDocuments, dates: dates) }
            }
        }
        let source = Source(items: items, keys: keys, categories: categories, today: dates.today).hashValue
        if let made, made.source == source { return made.library }
        let library = VaultLibrary(items, keys: keyDocuments, categories: .saved(categories), today: dates.today)
        made = (source, library)
        return library
    }
}

extension EnvironmentValues {
    /// The Vault's library, for the folders and categories opened from it: they stay current while they're open.
    @Entry var vaultLibrary: VaultLibrary = VaultLibrary()
}
