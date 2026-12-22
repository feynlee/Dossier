import CoreGraphics
import Testing
@testable import Dossier

/// Moving a card in the Key documents deck.
struct WalletDeckTests {
    private let peek: CGFloat = 56

    @Test func dragDistanceSetsTheNewSlot() {
        #expect(DeckDrag.target(from: 1, offset: 0, count: 4, peek: peek) == 1, "No move: the card stays")
        #expect(DeckDrag.target(from: 1, offset: peek * 0.4, count: 4, peek: peek) == 1, "Less than half a card: it stays")
        #expect(DeckDrag.target(from: 1, offset: peek * 0.6, count: 4, peek: peek) == 2, "More than half a card down: one slot down")
        #expect(DeckDrag.target(from: 2, offset: -peek * 2, count: 4, peek: peek) == 0, "Two cards up")
    }

    @Test func dragStopsAtTheEnds() {
        #expect(DeckDrag.target(from: 0, offset: -500, count: 3, peek: peek) == 0)
        #expect(DeckDrag.target(from: 2, offset: 900, count: 3, peek: peek) == 2)
        #expect(DeckDrag.target(from: 0, offset: 100, count: 1, peek: peek) == 0, "One card can't move")
    }

    @Test func movedKeepsTheOtherCardsInOrder() {
        let hashes = ["a", "b", "c", "d"]
        #expect(DeckDrag.moved(hashes, from: 0, to: 2) == ["b", "c", "a", "d"])
        #expect(DeckDrag.moved(hashes, from: 3, to: 0) == ["d", "a", "b", "c"])
        #expect(DeckDrag.moved(hashes, from: 1, to: 1) == hashes)
        #expect(DeckDrag.moved(hashes, from: 7, to: 0) == hashes, "Out of range: nothing changes")
    }
}
