import Testing
@testable import Dossier

/// Moving a card in the Key documents deck.
struct WalletDeckTests {
    @Test func dragDistanceSetsTheNewSlot() {
        let peek = WalletStack.peek
        #expect(WalletDeck.target(from: 1, offset: 0, count: 4) == 1, "No move: the card stays")
        #expect(WalletDeck.target(from: 1, offset: peek * 0.4, count: 4) == 1, "Less than half a card: it stays")
        #expect(WalletDeck.target(from: 1, offset: peek * 0.6, count: 4) == 2, "More than half a card down: one slot down")
        #expect(WalletDeck.target(from: 2, offset: -peek * 2, count: 4) == 0, "Two cards up")
    }

    @Test func dragStopsAtTheEnds() {
        #expect(WalletDeck.target(from: 0, offset: -500, count: 3) == 0)
        #expect(WalletDeck.target(from: 2, offset: 900, count: 3) == 2)
        #expect(WalletDeck.target(from: 0, offset: 100, count: 1) == 0, "One card can't move")
    }

    @Test func movedKeepsTheOtherCardsInOrder() {
        let hashes = ["a", "b", "c", "d"]
        #expect(WalletDeck.moved(hashes, from: 0, to: 2) == ["b", "c", "a", "d"])
        #expect(WalletDeck.moved(hashes, from: 3, to: 0) == ["d", "a", "b", "c"])
        #expect(WalletDeck.moved(hashes, from: 1, to: 1) == hashes)
        #expect(WalletDeck.moved(hashes, from: 7, to: 0) == hashes, "Out of range: nothing changes")
    }
}
