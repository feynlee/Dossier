import CoreGraphics
import Testing
import UIKit
@testable import Dossier

/// Moving a card in the Key documents deck.
struct WalletDeckTests {
    private let peek: CGFloat = 56

    @Test func dragDistanceSetsTheNewSlot() {
        #expect(StackDrag.target(from: 1, offset: 0, in: 0..<4, pitch: peek) == 1, "No move: the card stays")
        #expect(StackDrag.target(from: 1, offset: peek * 0.4, in: 0..<4, pitch: peek) == 1, "Less than half a card: it stays")
        #expect(StackDrag.target(from: 1, offset: peek * 0.6, in: 0..<4, pitch: peek) == 2, "More than half a card down: one slot down")
        #expect(StackDrag.target(from: 2, offset: -peek * 2, in: 0..<4, pitch: peek) == 0, "Two cards up")
    }

    @Test func dragStopsAtTheEnds() {
        #expect(StackDrag.target(from: 0, offset: -500, in: 0..<3, pitch: peek) == 0)
        #expect(StackDrag.target(from: 2, offset: 900, in: 0..<3, pitch: peek) == 2)
        #expect(StackDrag.target(from: 0, offset: 100, in: 0..<1, pitch: peek) == 0, "One card can't move")
    }

    @Test func movedKeepsTheOtherCardsInOrder() {
        let hashes = ["a", "b", "c", "d"]
        #expect(StackDrag.moved(hashes, from: 0, to: 2) == ["b", "c", "a", "d"])
        #expect(StackDrag.moved(hashes, from: 3, to: 0) == ["d", "a", "b", "c"])
        #expect(StackDrag.moved(hashes, from: 1, to: 1) == hashes)
        #expect(StackDrag.moved(hashes, from: 7, to: 0) == hashes, "Out of range: nothing changes")
    }

    @Test func aCardStaysInFrontOfTheFoldedOnes() {
        #expect(StackDrag.target(from: 12, offset: -900, in: 10..<14, pitch: peek) == 10)
    }

    @MainActor @Test func aDragEndsWhenTheStackChanges() {
        let drag = StackDrag { _ in Issue.record("Nothing to save") }
        drag.stack = StackDrag.Stack(items: ["a", "b", "c"])
        drag.drag("a", by: 2 * peek)
        #expect(drag.to == 2 && drag.slot(of: 2, count: 3) == 1)
        #expect(drag.slot(of: 1, count: 2) == 1, "The deck is drawn once before the drag knows that a card left")
        drag.stack = StackDrag.Stack(items: ["a", "b"])
        #expect(drag.item == nil && drag.offset == 0)

        drag.stack = StackDrag.Stack(items: ["a", "b", "c"], fixedFirst: 1)
        drag.drag("a", by: 60)
        #expect(drag.item == nil, "A folded card stays where it is")
        drag.stack = StackDrag.Stack(items: ["a", "b"], canChange: false)
        drag.drag("a", by: 60)
        #expect(drag.item == nil && !drag.canMove(0, by: 1), "Not in a search")
    }

    @MainActor @Test func aFolderStaysAboveOther() {
        var saved: [String] = []
        let drag = StackDrag { saved = $0 }
        drag.stack = StackDrag.Stack(items: ["Identity", "Health", "Money", "Other"], fixedLast: 1, pitch: 55)
        drag.drag("Other", by: -110)
        #expect(drag.item == nil)
        drag.drag("Identity", by: 900)
        #expect(drag.to == 2)
        drag.end()
        #expect(saved == ["Health", "Money", "Identity", "Other"])
        #expect(drag.canMove(1, by: 1) && !drag.canMove(2, by: 1) && !drag.canMove(0, by: -1) && !drag.canMove(3, by: -1))
        drag.move(1, by: -1)
        #expect(saved == ["Health", "Identity", "Money", "Other"])
    }

    @Test func theVaultScrollsNearTheEdgesOfTheScreen() {
        let insets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        func speed(_ y: CGFloat) -> CGFloat { HoldAndDrag.scrollSpeed(at: y, height: 844, insets: insets) }
        #expect(speed(400) == 0 && speed(100) < 0 && speed(740) > 0)
        #expect(speed(840) > speed(720), "Faster closer to the edge")
    }
}
