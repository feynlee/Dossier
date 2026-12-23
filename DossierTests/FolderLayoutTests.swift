import CoreGraphics
import Testing
@testable import Dossier

/// Where the cards, the folders and the papers of the Vault are.
struct FolderLayoutTests {
    private let phone = VaultMetrics(screen: CGSize(width: 390, height: 844), top: 59)

    private func stack(cards: [Bool] = [true, true, true], folders: [Int?] = [0, 0, 0, 0], isSearching: Bool = false) -> FolderStack {
        FolderStack(metrics: phone, cards: cards, folders: folders, isSearching: isSearching)
    }

    // MARK: The stack

    @Test func foldersLieUnderTheDeckWithAGap() {
        let stack = stack()
        #expect(stack.cardYs == [0, 56, 112])
        #expect(stack.folderYs == [322, 377, 432, 487], "22 points under the last card, which is 188 high and shows whole")
        #expect(stack.card(1) == Place(x: 20, y: 56) && stack.folder(0) == Place(x: 8, y: 322))
        #expect(stack.frontCard == 2)
        #expect(stack.height == 697, "Down to the end of the last folder, which is 210 high")
        #expect(self.stack(cards: []).folderYs.first == 0, "Without cards, the folders start at the top")
        #expect(self.stack(folders: []).height == 300)
        #expect(self.stack(cards: [], folders: []).height == 0)
    }

    @Test func aDeckOfManyCardsFolds() {
        let cards = [Bool](repeating: true, count: 14)
        let folded = FolderStack(metrics: phone, cards: cards, folders: [0, 0, 0, 0], deck: .folded)
        let all = FolderStack(metrics: phone, cards: cards, folders: [0, 0, 0, 0], deck: .unfolded)
        let top = FolderStack.headerHeight(phone)
        #expect(folded.folded == 10 && all.folded == 0)
        #expect(folded.cardYs.suffix(4) == [18, 74, 130, 186].map { $0 + top }, "The four in front show their names")
        #expect(folded.cardYs[7...9].map { $0 } == [0, 6, 12].map { $0 + top }, "Three more show an edge")
        #expect(folded.isCovered(6) && !folded.isCovered(7) && !all.isCovered(6))
        #expect(folded.card(6).opacity == 1, "It stays solid while the deck folds")
        #expect(phone.contentTop + folded.folderYs[2] < 680, "Folders show on the first screen")
        #expect(folded.frontCard == 13 && all.cardYs[13] == top + 13 * 56)
        #expect(folded.tuckedCard(7, front: .folder(0), underPage: false).y == phone.tuckedY(0, underPage: false), "The hidden ones take no edge")
        #expect(folded.tuckedCard(3, front: .folder(0), underPage: false).opacity == 0)
    }

    @Test func aSearchClosesTheGaps() {
        let found = stack(cards: [false, true, false], folders: [nil, 2, nil, 0], isSearching: true)
        #expect(found.cardYs[1] == 0 && found.frontCard == 1)
        #expect(found.card(0).opacity == 0 && found.card(0).y > 0, "It falls away from where it was")
        let first = found.folderYs[1], second = found.folderYs[3]
        #expect(first == 56, "Only the top row of a card shows")
        #expect(second - first == 155, "Two documents of 46 points are listed on the folder before it")
        #expect(found.folder(0).opacity == 0 && found.folder(1).opacity == 1)
    }

    @Test func everythingElseLiesAtTheBottom() {
        let stack = stack()
        let front = FolderStack.Front.folder(1)
        let cards: [CGFloat] = (0..<3).map { stack.tuckedCard($0, front: front, underPage: false).y }
        let folders: [CGFloat] = [0, 2, 3].map { stack.tuckedFolder($0, front: front, underPage: false).y }
        let tucked = cards + folders
        #expect(tucked == [753, 760, 767, 774, 781, 788], "In the same order, with no gap for the open one")
        #expect(stack.tuckedCard(0, front: front, underPage: true).y > tucked[0], "A page leaves less room for them")
        let end: CGFloat = phone.openFolderY + phone.openFolderHeight(withPage: false)
        #expect(end < tucked[0], "The open folder ends above them")

        let many = self.stack(cards: Array(repeating: true, count: 16))
        #expect(many.tuckedCard(5, front: front, underPage: false).y == tucked[5], "Six edges show at most")
        #expect(many.tuckedCard(6, front: front, underPage: false).y > phone.screen.height, "The others go out of the screen")

        let found = self.stack(cards: [true, false, true], folders: [0, nil])
        #expect(found.tuckedCard(1, front: .card(0), underPage: true).opacity == 0, "What the search didn't find stays away")
        #expect(found.tuckedCard(2, front: .card(0), underPage: true).y == phone.tuckedY(0, underPage: true))
        #expect(found.tuckedFolder(0, front: .card(0), underPage: true).y == phone.tuckedY(1, underPage: true))
    }

    @Test func thePageOfACardEndsAtTheOthers() {
        let stack = stack()
        for card in 0..<3 {
            let edge = stack.edge(around: card, top: 100, underPage: true)
            #expect(edge.tucked == phone.tuckedY(0, underPage: true), "The thin stack starts there, whichever card is open")
            let rest: CGFloat = card == 0 ? 156 : 100
            #expect(edge.rest == rest, "The first of the other cards")
        }
        let one = self.stack(cards: [true]).edge(around: 0, top: 100, underPage: true)
        #expect(one.rest == 310 && one.tucked == phone.tuckedY(0, underPage: true), "The first folder, when there is no other card")
        #expect(self.stack(cards: [true], folders: []).edge(around: 0, top: 100, underPage: true).tucked == 844, "Nothing else: the whole screen")
    }

    @Test func theFrontOfAnOpenFolderFallsBehindTheNextOne() {
        let stack = stack()
        func end(_ index: Int, in stack: FolderStack) -> CGFloat { phone.openFolderY + stack.fall(ofFront: index) }
        for isUnderPage in [false, true] {
            #expect(end(1, in: stack) > stack.tuckedFolder(2, front: .folder(1), underPage: isUnderPage).y)
        }
        #expect(end(3, in: stack) > phone.screen.height, "Nothing lies on the last one, so it falls out of the screen")
        let found = self.stack(folders: [0, nil, 0, nil])
        #expect(end(0, in: found) == found.tuckedFolder(2, front: .folder(0), underPage: true).y + 4, "The next one that the search found")
        #expect(end(2, in: found) > phone.screen.height)
        #expect(phone.folderBar > phone.pitch, "The strip with the name covers what shows of a folder in the stack")
    }

    @Test func aWideScreenKeepsTheStackInTheMiddle() {
        let wide = VaultMetrics(screen: CGSize(width: 852, height: 393), top: 0)
        #expect(wide.width == 540 && wide.cardX == 176 && wide.cardWidth == 500)
        let middle: CGFloat = wide.folderX + wide.folderWidth / 2
        #expect(middle == 426)
    }

    // MARK: Papers

    @Test func papersFillTheShorterColumn() {
        let card: CGFloat = 1.586, letter: CGFloat = 612.0 / 792
        let grid = PaperGrid([.init(title: nil, aspects: [card, letter, card, letter])], metrics: phone)
        #expect(grid.headings.isEmpty)
        #expect(grid.frames.map(\.minX) == [16, 194, 16, 194], "The second card goes under the first one, because a letter is taller")
        #expect(grid.frames.map(\.width) == [164, 164, 164, 164] && grid.frames[0].minY == phone.folderBar)
        let gap: CGFloat = grid.frames[2].minY - grid.frames[0].maxY, end: CGFloat = grid.frames.map(\.maxY).max() ?? 0
        #expect(gap > 40, "Its name goes in between")
        #expect(grid.height > end + 40)
        for (index, frame) in grid.frames.enumerated() {
            for other in grid.frames[(index + 1)...] { #expect(!frame.intersects(other)) }
        }
        #expect(PaperGrid([.init(title: nil, aspects: [letter, letter])], metrics: phone, columns: 1).frames.map(\.minX) == [16, 16])
        #expect(PaperGrid([], metrics: phone).frames.isEmpty)
    }

    @Test func veryLargeTextHasItsRoom() {
        // The largest text size: 49 and 44 points in place of 15 and 13. A line is about 1.2 times as high.
        let large = VaultMetrics(screen: phone.screen, top: phone.top, text: 1.6, smallText: 49.0 / 15), lines: CGFloat = 1.2 * (49 + 44)
        let grid = PaperGrid([.init(title: "Cards", aspects: [1.5, 1.5])], metrics: large, columns: 1)
        let gap: CGFloat = grid.frames[1].minY - grid.frames[0].maxY
        #expect(gap > PaperGrid.captionGap + lines, "The next paper doesn't lie on the second line of the name")
        #expect(grid.frames[0].minY - grid.headings[0].y > 6 + 1.2 * 49, "Nor the first one on the heading")
        #expect(FolderStack.lineHeight(large) > lines, "A document that the search found")
        #expect(FolderStack.lineHeight(phone) == 46)
    }

    @Test func theTabOfAnOpenFolderHasOnlyItsColor() {
        let rect = CGRect(x: 0, y: 0, width: 386, height: 600), curve = CGPoint(x: FolderShape.tab + 15, y: FolderShape.step / 2 + 1)
        let open = FolderOpening(height: 600, lift: FolderOpening.openLift).path(in: rect)
        #expect(!open.contains(curve))
        #expect(open.contains(CGPoint(x: curve.x, y: FolderShape.step + 2)))
        #expect(open.contains(CGPoint(x: 193, y: 599)))
        // The corners stay round.
        #expect(!open.contains(CGPoint(x: 1, y: 599)))
        #expect(!open.contains(CGPoint(x: 385, y: FolderShape.step + 2)))
        // The papers of a closed folder stick out.
        let closed = FolderOpening(height: 600, lift: FolderOpening.closedLift).path(in: rect)
        #expect(closed.contains(curve))
        #expect(closed.contains(CGPoint(x: 300, y: -20)))
    }

    @Test func eachKindOfPaperStartsUnderItsHeading() {
        let grid = PaperGrid([.init(title: "Cards", aspects: [1.5, 1.5, 1.5]), .init(title: "None", aspects: []), .init(title: "Letters", aspects: [0.77])], metrics: phone)
        #expect(grid.headings.map(\.title) == ["Cards", "Letters"])
        let end: CGFloat = grid.frames[..<3].map(\.maxY).max() ?? 0
        #expect(grid.headings[1].y > end)
        #expect(grid.frames[3].minX == 16 && grid.frames[3].minY > grid.headings[1].y)
    }

    @Test func aPageKeepsItsShape() {
        let letter = PaperGrid.openFrame(aspect: 612.0 / 792, metrics: phone), card = PaperGrid.openFrame(aspect: 1.586, metrics: phone)
        #expect(letter.width == 300 && card.width == 342 && letter.midX == card.midX)
        let shape: CGFloat = letter.width / letter.height
        #expect(shape > 0.77 && shape < 0.776)
        #expect(PaperGrid.openFrame(aspect: 0.2, metrics: phone).height == 455, "A long receipt is cut")
        // In the closed folder, every paper is as wide as the edges that stick out.
        let small: CGFloat = PaperGrid.closed(0, width: 164, metrics: phone).scale * 164
        let large: CGFloat = PaperGrid.closed(5, width: 300, metrics: phone).scale * 300
        #expect(small.rounded() == large.rounded())
    }

    // MARK: Pulling

    @Test func aPageFollowsYourFinger() {
        let page = PullShape(isPage: true, offset: CGSize(width: 10, height: 90), anchor: CGPoint(x: 100, y: 200))
        let place = page.pulled(Place(x: 37, y: 66))
        #expect(place.scale == 0.9)
        // The point under your finger, at 137 and 266, moved just as far as your finger.
        let x: CGFloat = place.x + 100 * place.scale, y: CGFloat = place.y + 200 * place.scale
        #expect((x * 100).rounded() == 14700 && (y * 100).rounded() == 35600)
        #expect(PullShape(isPage: true, offset: CGSize(width: 0, height: 5000)).pulled(Place()).scale == 0.6)
        #expect(PullShape(isPage: false, offset: CGSize(width: 0, height: 100)).pulled(Place()).y == 80, "A folder gives less")
    }

    @Test func theRestIsOnItsWayWhileYouPull() {
        let none = PullShape(isPage: false, offset: .zero), far = PullShape(isPage: false, offset: CGSize(width: 0, height: 5000))
        #expect(none.amount(.around) == 0 && none.amount(.caption) == 0 && none.amount(.facts) == 0)
        #expect(far.amount(.around) == 0.5 && far.amount(.facts) == 1)
        #expect(PullShape(isPage: false, offset: CGSize(width: 0, height: -80)).amount(.around) == 0, "Not when you push up")
        let half = Place(x: 0, y: 0).mixed(with: Place(x: 10, y: 20, scale: 0.5, angle: 2, opacity: 0), by: 0.5)
        #expect(half == Place(x: 5, y: 10, scale: 0.75, angle: 1, opacity: 0.5))
    }

    @Test func theFrontGoesBackWithTheOtherFoldersWhileYouPull() {
        let stack = stack(), open = Place(x: phone.folderX, y: phone.openFolderY), fallen = stack.fall(ofFront: 1)
        func y(_ pull: PullShape) -> CGFloat {
            let folder = pull.isPage ? open : pull.pulled(open)
            return folder.y + pull.front(fallen: fallen, rest: stack.folderYs[1] - open.y).y * folder.scale
        }
        let start = y(PullShape(isPage: false, offset: .zero))
        #expect(start == open.y + fallen)
        for isPage in [false, true] {
            var last = start
            // A page that you pull this far has the front nearly back in its place.
            for distance in stride(from: CGFloat(40), through: 320, by: 40) {
                let pull = PullShape(isPage: isPage, offset: CGSize(width: 20, height: distance), anchor: CGPoint(x: 150, y: 300))
                let front = y(pull), next = stack.tuckedFolder(2, front: .folder(1), underPage: true).mixed(with: stack.folder(2), by: pull.amount(.around)).y
                #expect(front < last, "It goes up while the folder goes down")
                #expect(front < next + 5, "Right behind the next folder, or above it")
                last = front
            }
        }
    }

    @Test func aPullClosesPastALimitOrWithAFlick() {
        #expect(!PullShape.closes(CGSize(width: 0, height: 60), velocity: .zero))
        #expect(PullShape.closes(CGSize(width: 0, height: 120), velocity: .zero))
        #expect(PullShape.closes(CGSize(width: 0, height: 20), velocity: CGPoint(x: 0, y: 900)))
        #expect(PullShape.closes(CGSize(width: 130, height: 0), velocity: .zero), "From the left edge")
        #expect(!PullShape.closes(CGSize(width: -200, height: 10), velocity: CGPoint(x: -900, y: 0)))
    }
}
