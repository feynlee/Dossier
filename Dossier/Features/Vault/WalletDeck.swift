import SwiftData
import SwiftUI
import UIKit

/// The Key documents as a deck of cards at the top of the Vault, like Apple Wallet. Each card shows its top
/// edge over the next one; the last card shows whole.
///
/// - Tap a card: it comes forward (`WalletFocusView`). The same card view moves from here to there with
///   `matchedGeometryEffect`, so it flies into place, and the other cards drop to the bottom.
/// - Touch and hold a card, then drag it up or down: the other cards make room, and the new order is saved
///   when you let go.
struct WalletDeck: View {
    /// Top of the screen first.
    let cards: [SourceDocument]
    /// The namespace the deck and the focus view share, so a card can fly between them.
    let namespace: Namespace.ID
    /// The card brought forward, by content hash: the focus view draws it, and the deck keeps its place.
    /// The other cards fade and sink while it's forward, so only that card shows.
    let lifted: String?
    let onSelect: (SourceDocument) -> Void
    /// The new order, top of the screen first, as content hashes.
    let onReorder: ([String]) -> Void

    /// The card you're moving, by content hash.
    @State private var dragged: String?
    /// How far you've moved it, up or down.
    @State private var dragOffset: CGFloat = 0

    private var height: CGFloat {
        WalletStack.cardHeight + CGFloat(max(cards.count - 1, 0)) * WalletStack.peek
    }

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Array(cards.enumerated()), id: \.element.persistentModelID) { index, card in
                if card.contentHash != lifted {
                    cardView(card, index: index)
                        .opacity(lifted == nil ? 1 : 0)
                        .offset(y: lifted == nil ? 0 : 60)
                        .allowsHitTesting(lifted == nil)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .sensoryFeedback(.impact(weight: .medium), trigger: dragged) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: target)
    }

    private func cardView(_ card: SourceDocument, index: Int) -> some View {
        let isDragged = dragged == card.contentHash
        let slot = displayIndex(of: index)
        let isFront = slot == cards.count - 1 && dragged == nil
        return WalletCard(document: card, isFront: isFront)
            .frame(height: WalletStack.cardHeight)
            .matchedGeometryEffect(id: card.contentHash, in: namespace)
            // `transition(.identity)`: the card doesn't fade; matchedGeometryEffect moves it.
            .transition(.identity)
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
            .accessibilityIdentifier("card \(card.libraryName ?? card.title)")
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

    // MARK: Reorder

    /// Where the card you're moving would go if you let go now.
    private var target: Int? {
        guard let dragged, let from = cards.firstIndex(where: { $0.contentHash == dragged }) else { return nil }
        return Self.target(from: from, offset: dragOffset, count: cards.count)
    }

    /// The slot a card moved `offset` points from slot `from` lands in.
    nonisolated static func target(from: Int, offset: CGFloat, count: Int) -> Int {
        let moved = Int((offset / WalletStack.peek).rounded())
        return min(max(from + moved, 0), max(count - 1, 0))
    }

    /// The slot a card is drawn in while another card is moved: the cards between make room.
    private func displayIndex(of index: Int) -> Int {
        guard let dragged, let from = cards.firstIndex(where: { $0.contentHash == dragged }), let to = target else { return index }
        if index == from { return to }
        if from < to, index > from, index <= to { return index - 1 }
        if to < from, index >= to, index < from { return index + 1 }
        return index
    }

    /// Touch and hold, then drag. A UIKit long press, so the Vault still scrolls when you drag a card
    /// straight away: SwiftUI's long press and drag held on to the touch and stopped the scroll.
    private func reorder(_ card: SourceDocument, index: Int) -> HoldAndDrag {
        HoldAndDrag { offset in
            if dragged != card.contentHash {
                withAnimation(.snappy(duration: 0.2)) { dragged = card.contentHash }
            }
            dragOffset = offset
        } onEnded: {
            guard dragged == card.contentHash else { return }
            let to = Self.target(from: index, offset: dragOffset, count: cards.count)
            withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                if to != index { onReorder(Self.moved(cards.map(\.contentHash), from: index, to: to)) }
                dragged = nil
                dragOffset = 0
            }
        }
    }

    private func move(_ index: Int, to destination: Int) {
        withAnimation(.snappy) { onReorder(Self.moved(cards.map(\.contentHash), from: index, to: destination)) }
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
