import SwiftUI
import UIKit

/// The Key documents as a deck of cards at the top of the Vault, like Apple Wallet. Each card shows its top
/// edge over the next one; the last card shows whole.
///
/// - Tap a card: it comes forward, and the other cards fade and sink. `WalletFocusView` draws it on its way there
///   and back, with the cards that lie on top of it here.
/// - Touch and hold a card, then drag it up or down: the other cards make room, and the new order is saved
///   when you let go.
struct WalletDeck: View {
    /// Top of the screen first.
    let cards: [VaultCard]
    /// The card that is out of the deck, by content hash. Its place here stays empty until it's back, and so do the
    /// places of the cards on top of it.
    let lifted: String?
    /// Whether a card is in front, or on its way there. Only that card shows: the others fade and sink.
    let isForward: Bool
    let onSelect: (VaultCard) -> Void
    /// The new order, top of the screen first, as content hashes.
    let onReorder: ([String]) -> Void

    /// The card you're moving, by content hash.
    @State private var dragged: String?
    /// How far you've moved it, up or down.
    @State private var dragOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat {
        WalletStack.cardHeight + CGFloat(max(cards.count - 1, 0)) * WalletStack.peek
    }

    var body: some View {
        // With Reduce Motion the deck stays as it is, and the page of the card in front fades over it.
        let firstLifted = reduceMotion ? nil : cards.firstIndex { $0.hash == lifted }
        let isSunk = isForward && !reduceMotion
        ZStack(alignment: .top) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                let isLifted = firstLifted.map { index >= $0 } ?? false
                cardView(card, index: index)
                    .opacity(isLifted ? 0 : 1)
                    // `WalletFocusView` starts and ends with the same picture, so these go and come at once.
                    .animation(nil, value: isLifted)
                    .opacity(isSunk ? 0 : 1)
                    .offset(y: isSunk ? WalletStack.sink : 0)
                    .allowsHitTesting(!isForward)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .sensoryFeedback(.impact(weight: .medium), trigger: dragged) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: target)
    }

    private func cardView(_ card: VaultCard, index: Int) -> some View {
        let isDragged = dragged == card.hash
        let slot = displayIndex(of: index)
        let isFront = slot == cards.count - 1 && dragged == nil
        return WalletCard(card: card, isFront: isFront)
            .frame(height: WalletStack.cardHeight)
            .scaleEffect(isDragged ? 1.03 : 1)
            .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: 16, y: 10)
            .offset(y: isDragged ? dragOffset : 0)
            .padding(.top, isDragged ? CGFloat(index) * WalletStack.peek : CGFloat(slot) * WalletStack.peek)
            .zIndex(isDragged ? 100 : Double(slot))
            .animation(.snappy(duration: 0.25), value: slot)
            .onTapGesture { onSelect(card) }
            .gesture(reorder(card, index: index))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("card \(card.name)")
            .accessibilityHint("Brings the card forward. Touch and hold, then drag, to move it.")
            .accessibilityActions {
                if index > 0 {
                    Button("Move up") { move(index, to: index - 1) }
                }
                if index < cards.count - 1 {
                    Button("Move down") { move(index, to: index + 1) }
                }
            }
    }

    /// Where a card is drawn in the window, for a deck with this frame. Nil when the deck doesn't have the card.
    static func place(of card: VaultCard, in cards: [VaultCard], deck: CGRect) -> WalletPlace? {
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return nil }
        return WalletPlace(
            origin: CGPoint(x: deck.minX, y: deck.minY + CGFloat(index) * WalletStack.peek),
            covering: Array(cards.dropFirst(index + 1))
        )
    }

    // MARK: Reorder

    /// Where the card you're moving would go if you let go now.
    private var target: Int? {
        guard let dragged, let from = cards.firstIndex(where: { $0.hash == dragged }) else { return nil }
        return Self.target(from: from, offset: dragOffset, count: cards.count)
    }

    /// The slot a card moved `offset` points from slot `from` lands in.
    nonisolated static func target(from: Int, offset: CGFloat, count: Int) -> Int {
        let moved = Int((offset / WalletStack.peek).rounded())
        return min(max(from + moved, 0), max(count - 1, 0))
    }

    /// The slot a card is drawn in while another card is moved: the cards between make room.
    private func displayIndex(of index: Int) -> Int {
        guard let dragged, let from = cards.firstIndex(where: { $0.hash == dragged }), let to = target else { return index }
        if index == from { return to }
        if from < to, index > from, index <= to { return index - 1 }
        if to < from, index >= to, index < from { return index + 1 }
        return index
    }

    /// Touch and hold, then drag. A UIKit long press, so the Vault still scrolls when you drag a card
    /// straight away: SwiftUI's long press and drag held on to the touch and stopped the scroll.
    private func reorder(_ card: VaultCard, index: Int) -> HoldAndDrag {
        HoldAndDrag { offset in
            if dragged != card.hash {
                withAnimation(.snappy(duration: 0.2)) { dragged = card.hash }
            }
            dragOffset = offset
        } onEnded: {
            guard dragged == card.hash else { return }
            let to = Self.target(from: index, offset: dragOffset, count: cards.count)
            withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                if to != index { onReorder(Self.moved(cards.map(\.hash), from: index, to: to)) }
                dragged = nil
                dragOffset = 0
            }
        }
    }

    private func move(_ index: Int, to destination: Int) {
        withAnimation(.snappy) { onReorder(Self.moved(cards.map(\.hash), from: index, to: destination)) }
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

/// A card's place in the deck.
nonisolated struct WalletPlace: Equatable, Sendable {
    /// Its top left corner, in the window.
    var origin: CGPoint
    /// The cards on top of it, each `WalletStack.peek` lower than the one before: they cover all but its top edge.
    var covering: [VaultCard]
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
