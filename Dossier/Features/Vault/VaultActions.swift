import SwiftData
import SwiftUI

/// What the views of the Vault share, and what you can do with a document from any of them. They all hold this
/// one object, so a view is drawn again only when something that it reads here changes.
@Observable
final class VaultActions {
    /// The Key document brought forward from the wallet.
    private(set) var focused: VaultCard?
    /// Documents on their way to another shelf, from a drop or Move to….
    var moving: MoveRequest?
    /// Documents waiting for you to confirm removing them.
    var removing: [SourceDocument] = []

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

    /// Documents dropped on a shelf. A drop on the shelf they're already on does nothing.
    func drop(_ hashes: [String], on category: String) {
        let dropped = placed(hashes)
        guard dropped.contains(where: { $0.libraryCategory != category }) else { return }
        moving = MoveRequest(documents: dropped, category: category)
    }

    private func placed(_ hashes: [String]) -> [SourceDocument] {
        documents.filter { hashes.contains($0.contentHash) && $0.placement != nil }
    }

    // MARK: Key documents

    /// How a card moves between the deck and the front.
    private static let cardSpring = Animation.spring(duration: 0.5, bounce: 0.16)

    /// Brings a Key document forward, after Face ID when "Face ID for each screen" is on.
    func bringForward(_ card: VaultCard) {
        Task {
            guard await ScreenCheck.pass(reason: "Show \(card.kind.displayName)") else { return }
            withAnimation(Self.cardSpring) { focused = card }
        }
    }

    func putCardsBack(then action: (() -> Void)? = nil) {
        withAnimation(Self.cardSpring) {
            focused = nil
        } completion: {
            action?()
        }
    }
}

/// Documents to move, and the shelf they were dropped on (nil from Move to…).
struct MoveRequest: Identifiable {
    let id = UUID()
    let documents: [SourceDocument]
    let category: String?
}
