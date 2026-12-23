import SwiftData
import SwiftUI

/// What the views of the Vault share: where a tap goes, and what you can do with a document from any of them. They all
/// hold this one object, so a view is drawn again only when something that it reads here changes.
@Observable
final class VaultActions {
    /// The screens on top of the Vault. Every link goes through it, so Back always returns one screen.
    var path: [VaultRoute] = []
    /// Documents on their way to another folder, from a drop or Move to….
    var moving: MoveRequest?
    /// Documents waiting for you to confirm removing them.
    var removing: [SourceDocument] = []
    /// You are choosing documents in a list.
    private(set) var selecting: Selecting?

    /// What there is to choose from.
    enum Selecting: Equatable {
        case everything
        /// The documents of one category.
        case folder(String)
    }

    @ObservationIgnored private var documents: [SourceDocument] = []
    @ObservationIgnored private var importer: ImportCoordinator?
    @ObservationIgnored private var context: ModelContext?

    /// The documents as they are now, and what the actions work with.
    func update(_ documents: [SourceDocument], importer: ImportCoordinator, context: ModelContext) {
        self.documents = documents
        self.importer = importer
        self.context = context
    }

    func document(_ id: PersistentIdentifier) -> SourceDocument? {
        documents.first { $0.persistentModelID == id }
    }

    // MARK: Opening

    func open(_ card: VaultCard, stage: VaultStage) {
        afterCheck("Show \(card.type)") { stage.open(.card(card.id)) }
    }

    /// Opens a paper: in the open folder, or straight from the whole Vault.
    func open(_ paper: VaultPaper, in category: String, focus: PersistentIdentifier? = nil, stage: VaultStage) {
        afterCheck("Open \(paper.title)") {
            if stage.front == .folder(category) {
                stage.open(page: paper.id)
            } else {
                stage.open(.folder(category), page: paper.id, focus: focus)
            }
        }
    }

    /// Opens what a link points to. A document in a folder comes out of it. Everything else gets a screen.
    func open(_ route: VaultRoute, in library: VaultLibrary, stage: VaultStage) {
        guard let id = route.document, let folder = library.folder(with: id), let paper = folder.papers.first(where: { $0.id == id }) else {
            path.append(route)
            return
        }
        open(paper, in: folder.category, focus: route.fact, stage: stage)
    }

    /// Asks for Face ID first when "Face ID for each screen" is on. Without it, the tap opens in the same frame.
    private func afterCheck(_ reason: String, _ open: @escaping () -> Void) {
        guard ScreenCheck.isOn else { return open() }
        Task { if await ScreenCheck.pass(reason: reason) { open() } }
    }

    func editCategory(_ category: String) {
        if let name = CategoryList.current.resolve(category) { path.append(.editCategory(name)) }
    }

    // MARK: Selecting

    func select(in category: String? = nil) {
        withAnimation { selecting = category.map { .folder($0) } ?? .everything }
    }

    func endSelecting() {
        if selecting != nil { withAnimation { selecting = nil } }
    }

    // MARK: Documents

    func reread(_ id: PersistentIdentifier) {
        guard let document = document(id), let importer, let context else { return }
        importer.reread(document, context: context, preferPrivateCloud: Settings.usesPrivateCloud)
    }

    func remove(_ id: PersistentIdentifier) {
        removing = document(id).map { [$0] } ?? []
    }

    /// Opens the Move sheet for these documents, given by content hash.
    func move(_ hashes: [String]) {
        let moved = placed(hashes)
        if !moved.isEmpty { moving = MoveRequest(documents: moved, category: nil) }
    }

    /// Documents dropped on a folder. A drop on the folder they're already in does nothing.
    func drop(_ hashes: [String], on category: String) {
        let dropped = placed(hashes)
        guard dropped.contains(where: { $0.libraryCategory != category }) else { return }
        moving = MoveRequest(documents: dropped, category: category)
    }

    private func placed(_ hashes: [String]) -> [SourceDocument] {
        documents.filter { hashes.contains($0.contentHash) && $0.placement != nil }
    }
}

/// Documents to move, and the folder they were dropped on (nil from Move to…).
struct MoveRequest: Identifiable {
    let id = UUID()
    let documents: [SourceDocument]
    let category: String?
}

/// Where a link in the Vault goes when it doesn't open something in the Vault itself.
nonisolated enum VaultRoute: Hashable, Sendable {
    case document(PersistentIdentifier)
    /// A document opened on one of its fields.
    case field(document: PersistentIdentifier, fact: PersistentIdentifier)
    case editCategory(String)
    case keyDocuments

    var document: PersistentIdentifier? {
        switch self {
        case .document(let id), .field(let id, _): id
        case .editCategory, .keyDocuments: nil
        }
    }

    var fact: PersistentIdentifier? {
        if case .field(_, let fact) = self { fact } else { nil }
    }
}
