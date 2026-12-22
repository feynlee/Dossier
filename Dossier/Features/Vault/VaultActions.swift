import SwiftData
import SwiftUI

/// What the views of the Vault share, and what you can do with a document from any of them. They all hold this
/// one object, so a view is drawn again only when something that it reads here changes.
@Observable
final class VaultActions {
    /// The Key document that is out of the deck: in front, or on its way there or back. `WalletFocusView` draws it,
    /// and the deck leaves its place empty.
    private(set) var lifted: VaultCard?
    /// Whether it's in front, or on its way there. False as soon as it goes back.
    private(set) var isForward = false
    /// Where the deck is in the window, so a card knows where it flies from and back to. It changes with each step
    /// of a scroll, so no view watches it.
    @ObservationIgnored var deckFrame = CGRect.zero
    /// Counts the flights there and back, so the end of one doesn't end the next.
    @ObservationIgnored private var flights = 0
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
    static let cardSpring = Animation.spring(duration: 0.5, bounce: 0.16)

    /// Brings a Key document forward, after Face ID when "Face ID for each screen" is on.
    func bringForward(_ card: VaultCard) {
        Task {
            guard await ScreenCheck.pass(reason: "Show \(card.kind.displayName)") else { return }
            flights += 1
            withAnimation(Self.cardSpring) {
                lifted = card
                isForward = true
            }
        }
    }

    /// Flies the card back; once it's in its place, the deck draws it again. Then runs the action, if any.
    func putCardsBack(then action: (() -> Void)? = nil) {
        flights += 1
        let flight = flights
        // With no action, the card lies still before the deck takes it over. An action doesn't wait for that.
        withAnimation(Self.cardSpring, completionCriteria: action == nil ? .removed : .logicallyComplete) {
            isForward = false
        } completion: { [self] in
            if flight == flights { lifted = nil }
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
