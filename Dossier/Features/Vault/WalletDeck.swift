import SwiftData
import SwiftUI
import UIKit

/// The Key documents at the top of the stack, like Apple Wallet. Each card shows its top edge over the next one, and
/// the last one shows whole.
///
/// - Tap a card: it comes forward, and everything else falls away. Its page draws it from then on (`FlyingCard`).
/// - When there are many, only the front ones show, and a tap on the edges of the others unfolds the deck.
/// - Touch and hold a card, then drag it up or down: the other cards make room, and the new order is saved when you
///   let go.
struct CardInStack: View {
    let card: VaultCard
    let index: Int
    let count: Int
    /// How many cards at the back are folded away.
    let folded: Int
    /// It lies behind the last card that shows an edge.
    let isCovered: Bool
    let place: Place
    let role: Placed.Role
    /// No other card lies on it, so it shows whole.
    let isLast: Bool
    /// Something is open, so it lies in the thin stack at the bottom.
    let isAside: Bool
    let delay: Double
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions
    let drag: DeckDrag
    let onUnfold: () -> Void

    var body: some View {
        let isFolded = index < folded
        // Its page draws it while it's out of the deck.
        let isAway = stage.fronts.contains(.card(card.id)), isDragged = drag.card == card.id
        WalletCard(card: card, isFront: isLast && !isDragged, peek: metrics.peek)
            .frame(width: metrics.cardWidth, height: metrics.cardHeight)
            .scaleEffect(isDragged ? 1.03 : 1)
            .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: 16, y: 10)
            .onTapGesture { isFolded ? onUnfold() : actions.open(card, stage: stage) }
            .gesture(reorder)
            .accessibilityElement(children: .combine)
            // Only the part that shows: the next card or a folder lies on the rest.
            .contentShape(.accessibility, Rectangle().size(width: metrics.cardWidth, height: isLast ? metrics.cardHeight * FolderStack.lastCard : metrics.peek))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("card \(card.name)")
            .accessibilityHint("Opens the document. Touch and hold, then drag, to move the card.")
            .accessibilityActions {
                if index > folded {
                    Button("Move up") { drag.move(index, to: index - 1) }
                }
                if index < count - 1 {
                    Button("Move down") { drag.move(index, to: index + 1) }
                }
            }
            .modifier(DraggedCard(isDragged: isDragged, drag: drag))
            .opacity(isAway ? 0 : 1)
            // The first and the last frame of its flight look just like it, so it goes and comes at once.
            .animation(nil, value: isAway)
            .allowsHitTesting(!isAway)
            // It stays solid while the deck folds, and goes when the others lie on it. A card that fades would show
            // the names of the cards behind it.
            .opacity(isCovered ? 0 : 1)
            // A short fade while it's still covered: the shadows of many cards add up to a dark edge.
            .animation(isCovered ? .easeOut(duration: 0.2).delay(0.3) : .easeOut(duration: 0.12), value: isCovered)
            .overlay { if isAway, !stage.isOpen { EmptyPlace { actions.open(card, stage: stage) } } }
            .modifier(Placed(place: place, role: role, stage: stage, isMoved: stage.isOpen))
            .moves(with: stage.front) { $0.delay(stage.isOpen ? delay : 0) }
            .allowsHitTesting(!isAside)
            .accessibilityHidden(while: isAside || isAway || isFolded || isCovered || place.opacity == 0)
    }

    /// Touch and hold, then drag. A UIKit long press, so the Vault still scrolls when you drag a card
    /// straight away: SwiftUI's long press and drag held on to the touch and stopped the scroll.
    private var reorder: HoldAndDrag {
        HoldAndDrag { offset in
            drag.drag(card.id, at: index, by: offset)
        } onEnded: {
            drag.end()
        }
    }
}

/// Moves the card under your finger. Only this reads how far it is.
private struct DraggedCard: ViewModifier {
    let isDragged: Bool
    let drag: DeckDrag

    func body(content: Content) -> some View {
        content.offset(y: isDragged ? drag.offset : 0)
    }
}

// MARK: Reordering

/// The card that you move in the deck, and the slot it would go to.
@Observable
final class DeckDrag {
    private(set) var card: PersistentIdentifier?
    private(set) var from = 0
    /// Where it goes when you let go. The other cards make room for it.
    private(set) var to = 0
    private(set) var offset: CGFloat = 0

    /// The deck as it's shown now.
    struct Deck: Equatable {
        /// The cards' content hashes.
        var hashes: [String] = []
        /// How many at the back are folded away. A card can't go there.
        var folded = 0
        /// How far apart the cards are.
        var peek: CGFloat = 56
        /// Not while a search shows only some of the cards.
        var canChange = true
    }

    /// When other cards come or go, the one you move goes back to its place.
    @ObservationIgnored var deck = Deck() {
        didSet {
            guard card != nil, deck != oldValue else { return }
            card = nil
            offset = 0
        }
    }

    func drag(_ card: PersistentIdentifier, at index: Int, by offset: CGFloat) {
        guard deck.canChange, index >= deck.folded, deck.hashes.indices.contains(index), deck.hashes.count > 1 else { return }
        if self.card != card {
            withAnimation(.snappy(duration: 0.2)) {
                self.card = card
                from = index
                to = index
            }
        }
        self.offset = offset
        let slot = Self.target(from: from, offset: offset, first: deck.folded, count: deck.hashes.count, peek: deck.peek)
        if slot != to { withAnimation(.snappy(duration: 0.25)) { to = slot } }
    }

    func end() {
        guard card != nil else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
            if to != from { save(Self.moved(deck.hashes, from: from, to: to)) }
            card = nil
            offset = 0
        }
    }

    func move(_ index: Int, to destination: Int) {
        withAnimation(.snappy) { save(Self.moved(deck.hashes, from: index, to: destination)) }
    }

    private func save(_ hashes: [String]) { KeyDocuments.update { $0.reorder(hashes) } }

    /// The slot that a card is drawn in while another one is moved. The one you move keeps its own: it follows your
    /// finger from there.
    func slot(of index: Int, count: Int) -> Int {
        // The deck can change under your finger. Then `from` and `to` are still those of the old one.
        guard card != nil, index != from, max(from, to) < count else { return index }
        if from < to, index > from, index <= to { return index - 1 }
        if to < from, index >= to, index < from { return index + 1 }
        return index
    }

    /// The slot a card moved `offset` points from slot `from` lands in.
    nonisolated static func target(from: Int, offset: CGFloat, first: Int = 0, count: Int, peek: CGFloat) -> Int {
        let moved = Int((offset / peek).rounded())
        return min(max(from + moved, first), max(count - 1, 0))
    }

    /// The hashes with one moved from `from` to `to`.
    nonisolated static func moved(_ hashes: [String], from: Int, to: Int) -> [String] {
        guard hashes.indices.contains(from), hashes.indices.contains(to) else { return hashes }
        var result = hashes
        let item = result.remove(at: from)
        result.insert(item, at: to)
        return result
    }
}

/// Touch and hold, then drag up or down: reports how far the finger moved since the hold began. A scroll view
/// around it still scrolls when the finger moves before the hold is done.
struct HoldAndDrag: UIGestureRecognizerRepresentable {
    var minimumDuration: TimeInterval = 0.3
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    final class Coordinator {
        var start: CGFloat = 0
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = minimumDuration
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let y = recognizer.location(in: recognizer.view?.window).y
        switch recognizer.state {
        case .began:
            context.coordinator.start = y
            onChanged(0)
        case .changed:
            onChanged(y - context.coordinator.start)
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }
}
