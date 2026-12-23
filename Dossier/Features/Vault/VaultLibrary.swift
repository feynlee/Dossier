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
    /// A folder for each category, in the order of your categories.
    var folders: [VaultFolder] = []
    var hasReadDocuments = false

    var count: Int { current.count + ended.count }
    var isEmpty: Bool { count == 0 }

    init() {}

    /// The items come in the order they were added, the last one first.
    init(_ items: [VaultItem], keys: KeyDocuments, categories: CategoryList, dates: VaultItem.Dates) {
        // Everything below goes by an item's index, so items aren't copied around.
        let found = DocumentLifecycle.statuses(items.map(\.entry), today: dates.today)
        let statuses = items.map { found[$0.hash] ?? $0.entry.status }
        let rows = zip(items, statuses).map { $0.row($1) }

        current = items.indices.filter { !statuses[$0].isEnded }.map { rows[$0] }
        ended = DocumentLifecycle.ordered(items.indices.filter { statuses[$0].isEnded }, status: { statuses[$0] }, ended: { statuses[$0].endedOn })
            .map { rows[$0] }
        unplaced = items.indices.filter { items[$0].placement == nil }.map { rows[$0] }
        let notices = items.compactMap(\.notice)
        self.notices = notices.filter { $0.need == .decision } + notices.filter { $0.need == .file }
        hasReadDocuments = items.contains(where: \.hasBeenRead)

        let placed = items.indices.compactMap { index in items[index].placement.map { (item: index, placement: $0) } }
        let keyDocuments = placed.map(\.item).filter {
            items[$0].hasBeenRead && keys.contains(hash: items[$0].hash, kind: items[$0].kind, isInUse: !statuses[$0].isEnded)
        }
        cards = keys.sorted(keyDocuments, hash: { items[$0].hash }, kind: { items[$0].kind }, person: { items[$0].person ?? "" })
            .map { VaultCard(items[$0]) }

        let soon = dates.soonDay
        folders = LibraryGroups.sections(placed, person: nil, status: { statuses[$0] }, categories: categories).map { section in
            let papers = section.folders.flatMap(\.items)
            let end = papers.compactMap { items[$0].endsSoon(statuses[$0], soon: soon) }.min()
            return VaultFolder(category: section.category, papers: papers.compactMap { items[$0].paper(statuses[$0], soon: soon) }, ends: end?.dayAndMonth)
        }
    }

    /// The folder that a document is in.
    func folder(with id: PersistentIdentifier) -> VaultFolder? {
        folders.first { $0.papers.contains { $0.id == id } }
    }
}

/// One category: a folder in the Vault, with its documents as the papers in it.
nonisolated struct VaultFolder: Identifiable, Equatable, Sendable {
    /// The papers of one kind, such as "EAD cards".
    struct Part: Identifiable, Equatable, Sendable {
        let name: String
        let papers: [VaultPaper]
        var id: String { name }
    }

    let category: String
    /// Every paper, in the order they lie in the folder.
    let papers: [VaultPaper]
    /// The same papers under a heading for each kind. With few papers, headings only take room, so then there is
    /// one part, without a name.
    let parts: [Part]
    /// "15 Jan": when the next one ends, if that's soon.
    let ends: String?

    var id: String { category }
    var count: Int { papers.count }

    private static let mostWithoutHeadings = 6

    /// The papers come kind by kind, in each kind those in use first.
    init(category: String, papers: [VaultPaper], ends: String? = nil) {
        self.category = category
        self.ends = ends
        var names: [String] = []
        for paper in papers where names.last != paper.part { names.append(paper.part) }
        if papers.count > Self.mostWithoutHeadings, names.count > 1 {
            self.papers = papers
            let grouped = Dictionary(grouping: papers, by: \.part)
            parts = names.map { Part(name: $0, papers: grouped[$0] ?? []) }
        } else {
            // Expired and renewed ones go last, whatever kind they are.
            self.papers = papers.filter { !$0.badge.isEnded } + papers.filter(\.badge.isEnded)
            parts = [Part(name: "", papers: self.papers)]
        }
    }

    /// Only the papers that a search found.
    func showing(_ found: Set<PersistentIdentifier>) -> VaultFolder {
        VaultFolder(category: category, papers: papers.filter { found.contains($0.id) }, ends: ends)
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
    let showsNumber: Bool
    /// Its name in the library, which UI tests find it by.
    let name: String

    var picture: PagePictures.Source { PagePictures.Source(hash: hash, bookmark: bookmark, fileName: fileName) }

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
        bookmark = item.isFileMissing ? nil : item.bookmark
        showsNumber = item.showsNumber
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
        let library = VaultLibrary(items, keys: keyDocuments, categories: .saved(categories), dates: dates)
        made = (source, library)
        return library
    }
}
