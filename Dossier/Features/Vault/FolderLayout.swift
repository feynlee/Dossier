import CoreGraphics
import Foundation

/// Where something is drawn: its top left corner, its size next to its own, how it's turned, and how much it shows.
nonisolated struct Place: Equatable, Sendable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var scale: CGFloat = 1
    var angle: Double = 0
    var opacity: Double = 1

    /// A place on the way to another one: 0 is here, 1 is there.
    func mixed(with other: Place, by amount: CGFloat) -> Place {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * amount }
        return Place(
            x: mix(x, other.x), y: mix(y, other.y), scale: mix(scale, other.scale),
            angle: angle + (other.angle - angle) * Double(amount), opacity: opacity + (other.opacity - opacity) * Double(amount)
        )
    }

    func showing(_ isShown: Bool) -> Place {
        var place = self
        place.opacity = isShown ? 1 : 0
        return place
    }

    func moved(x: CGFloat = 0, y: CGFloat = 0) -> Place {
        var place = self
        place.x += x
        place.y += y
        return place
    }
}

/// The sizes of the Vault's parts on this screen.
///
/// The Vault is laid out on the whole screen, also behind its bars. The bars come and go while a folder opens, and
/// nothing may move because of that.
nonisolated struct VaultMetrics: Equatable, Sendable {
    /// The whole screen.
    var screen: CGSize
    /// The height of the status bar.
    var top: CGFloat
    /// How much larger than usual text is (Dynamic Type). Heights with a line of text in them grow with it.
    var text: CGFloat = 1
    /// The same for two lines of small text, as far as it goes: what comes after them must not lie on the second line.
    var smallText: CGFloat = 1

    /// On a wide screen, the stack keeps about the width of a large iPhone.
    var width: CGFloat { min(screen.width, 540) }
    /// The free space on each side of it: 0 while you hold the iPhone upright. What is above and below the stack also
    /// stays clear of it, because the camera can be there.
    var left: CGFloat { (screen.width - width) / 2 }

    /// The row with the title and the buttons.
    static let barHeight: CGFloat = 52
    /// Where the Vault starts when it isn't scrolled.
    var contentTop: CGFloat { top + Self.barHeight + 6 }

    // MARK: Cards

    var cardX: CGFloat { left + 20 }
    var cardWidth: CGFloat { width - 40 }
    var cardHeight: CGFloat { (188 * min(text, 1.6)).rounded() }
    /// How much of a card shows above the next one.
    var peek: CGFloat { (56 * text).rounded() }
    /// A card that is open: under the Back button.
    var openCardY: CGFloat { top + Self.barHeight + 4 }

    // MARK: Folders

    var folderX: CGFloat { left + 8 }
    var folderWidth: CGFloat { width - 16 }
    /// How much of a folder shows above the next one.
    var pitch: CGFloat { (55 * text).rounded() }
    /// The front of a folder.
    var flapHeight: CGFloat { (210 * min(text, 1.5)).rounded() }
    var openFolderY: CGFloat { top + 2 }
    /// Where the papers of an open folder start, in the folder.
    var folderBar: CGFloat { 60 + 12 * text }
    /// The buttons in the top corners of an open folder: 44 points, inside its round corners.
    static let folderButtonX: CGFloat = 9
    static let folderButtonY: CGFloat = 20
    /// The name of a folder starts this far down on the front.
    static let nameY: CGFloat = 23
    /// A name this high goes down this much when the folder opens, to the middle of the buttons. Large text goes up.
    static func openNameY(height: CGFloat) -> CGFloat { folderButtonY + 22 - nameY - height / 2 }

    /// Everything that isn't open lies here, at the bottom of the screen. A page leaves less room for it.
    ///
    /// Six of them show an edge. The others go out of the screen: the shadows of many edges add up to black.
    func tuckedY(_ order: Int, underPage: Bool) -> CGFloat {
        guard order < 6 else { return screen.height + 12 }
        return screen.height - (underPage ? 62 : 91) + 7 * CGFloat(order)
    }

    func openFolderHeight(withPage: Bool) -> CGFloat {
        tuckedY(0, underPage: withPage) - 12 - openFolderY
    }
}

// MARK: The stack

/// Where the cards and the folders of the Vault are: the Key documents as a deck, then a gap, and the folders.
/// What a search doesn't find falls away, and the rest closes up.
nonisolated struct FolderStack: Equatable, Sendable {
    let metrics: VaultMetrics
    /// Down from the top of the stack.
    let cardYs: [CGFloat]
    let folderYs: [CGFloat]
    /// The bottom edge of the last one.
    let height: CGFloat
    /// How many cards at the back of the deck are folded away.
    let folded: Int
    private let showsCard: [Bool]
    /// The same, without the folded cards that lie too deep to show an edge.
    private let drawsCard: [Bool]
    private let showsFolder: [Bool]

    /// How far something falls that a search doesn't find.
    private static let fall: CGFloat = 46
    /// Between the deck, whose last card shows whole, and the first folder.
    static let gap: CGFloat = 22

    /// A deck with more cards than this folds, so that the folders show on the first screen.
    static let mostCards = 5
    /// This many cards show in a folded deck. The others lie behind them, and the last few of those show an edge.
    private static let unfoldedCards = 4
    private static let edges = 3
    private static let edge: CGFloat = 6

    enum Deck: Sendable { case short, folded, unfolded }

    /// The line above a deck that can fold.
    static func headerHeight(_ metrics: VaultMetrics) -> CGFloat { (20 * metrics.smallText + 12).rounded() }

    /// - Parameters:
    ///   - lines: for each folder, how many of the documents found are listed on it. Nil for a folder that isn't shown.
    ///   - isSearching: the cards then show only their top row, and the first folder lies on the last one, so that more
    ///     fits above the keyboard.
    init(metrics: VaultMetrics, cards showsCard: [Bool], folders lines: [Int?], isSearching: Bool = false, deck: Deck = .short) {
        self.metrics = metrics
        self.showsCard = showsCard
        showsFolder = lines.map { $0 != nil }
        let folded = deck == .folded ? max(showsCard.count - Self.unfoldedCards, 0) : 0, edges = min(folded, Self.edges)
        self.folded = folded
        drawsCard = showsCard.enumerated().map { $1 && $0 >= folded - edges }
        let top = deck == .short ? 0 : Self.headerHeight(metrics)
        /// Where a card is that has this many others behind it.
        func cardY(_ order: Int) -> CGFloat {
            order < folded ? top + CGFloat(max(order - folded + edges, 0)) * Self.edge
                : top + CGFloat(edges) * Self.edge + CGFloat(order - folded) * metrics.peek
        }

        let shown = showsCard.count { $0 }
        let last = isSearching ? metrics.peek : metrics.cardHeight + Self.gap
        var y: CGFloat = 0, order = 0
        cardYs = showsCard.enumerated().map { index, isShown in
            guard isShown else { return CGFloat(index) * metrics.peek + Self.fall }
            defer { order += 1 }
            return cardY(order)
        }
        y = shown == 0 ? 0 : cardY(shown - 1) + last

        let start = showsCard.isEmpty ? 0 : CGFloat(showsCard.count - 1) * metrics.peek + metrics.cardHeight + Self.gap
        var bottom = shown == 0 ? 0 : cardY(shown - 1) + metrics.cardHeight
        folderYs = lines.enumerated().map { index, lines in
            guard let lines else { return start + CGFloat(index) * metrics.pitch + Self.fall }
            defer { y += metrics.pitch + Self.height(ofLines: lines, metrics) }
            bottom = y + max(metrics.flapHeight, metrics.pitch + Self.height(ofLines: lines, metrics) + 40)
            return y
        }
        height = bottom
    }

    /// The height of the documents that are listed on a folder.
    static func height(ofLines lines: Int, _ metrics: VaultMetrics) -> CGFloat {
        lines == 0 ? 0 : CGFloat(lines) * lineHeight(metrics) + 8
    }

    static func lineHeight(_ metrics: VaultMetrics) -> CGFloat { (11 + 35 * metrics.smallText).rounded() }

    // MARK: At rest

    func card(_ index: Int) -> Place {
        Place(x: metrics.cardX, y: cardYs[index], scale: showsCard[index] ? 1 : 0.97, opacity: showsCard[index] ? 1 : 0)
    }

    /// It lies so deep in a folded deck that the cards over it cover it.
    func isCovered(_ index: Int) -> Bool { showsCard[index] && !drawsCard[index] }

    func folder(_ index: Int) -> Place {
        Place(x: metrics.folderX, y: folderYs[index], scale: showsFolder[index] ? 1 : 0.97, opacity: showsFolder[index] ? 1 : 0)
    }

    /// The top edge of the thin stack while `card` is open, and where that edge is at rest: both on the screen. The page
    /// of the card shows only above it. `top` is where the stack starts on the screen.
    func edge(around card: Int, top: CGFloat, underPage: Bool) -> (tucked: CGFloat, rest: CGFloat) {
        let front = Front.card(card)
        if let other = drawsCard.indices.first(where: { $0 != card && drawsCard[$0] }) {
            return (tuckedCard(other, front: front, underPage: underPage).y, cardYs[other] + top)
        }
        if let folder = showsFolder.firstIndex(of: true) {
            return (tuckedFolder(folder, front: front, underPage: underPage).y, folderYs[folder] + top)
        }
        return (metrics.screen.height, metrics.screen.height)
    }

    /// The card whose lower part shows, because no other card lies on it.
    var frontCard: Int? { showsCard.lastIndex(of: true) }

    // MARK: Around what is open

    /// Down at the bottom, on the screen, while `front` is open: all the others, in the same order.
    func tuckedCard(_ index: Int, front: Front, underPage: Bool) -> Place {
        guard drawsCard[index] else { return Place(x: metrics.cardX, y: metrics.screen.height + 56, scale: 0.97, opacity: 0) }
        var order = drawsCard[..<index].count { $0 }
        if case .card(let open) = front, open < index { order -= 1 }
        return Place(x: metrics.cardX, y: metrics.tuckedY(order, underPage: underPage))
    }

    func tuckedFolder(_ index: Int, front: Front, underPage: Bool) -> Place {
        guard showsFolder[index] else { return Place(x: metrics.folderX, y: metrics.screen.height + 56, scale: 0.97, opacity: 0) }
        var order = drawsCard.count { $0 } + showsFolder[..<index].count { $0 }
        switch front {
        case .card: order -= 1
        case .folder(let open): if open < index { order -= 1 }
        }
        return Place(x: metrics.folderX, y: metrics.tuckedY(order, underPage: underPage))
    }

    /// How far the front of a folder falls when it opens: down with the next folder, and just behind it. The last one
    /// falls out of the screen. The others make room for a page later on, and the front stays behind them then too.
    func fall(ofFront index: Int) -> CGFloat {
        let next = showsFolder[(index + 1)...].firstIndex(of: true)
        let end = next.map { tuckedFolder($0, front: .folder(index), underPage: true).y + 4 } ?? metrics.screen.height + 40
        return end - metrics.openFolderY
    }

    /// What is open, by its place in the stack.
    enum Front: Equatable, Sendable {
        case card(Int)
        case folder(Int)
    }
}

// MARK: Papers

/// Where the papers of an open folder are: in two columns, each paper as tall as its page and in the column that is
/// shorter so far, with its name under it.
nonisolated struct PaperGrid: Equatable, Sendable {
    /// The papers of one kind: "Tax returns". Without a title when the folder has few papers.
    struct Group: Equatable, Sendable {
        var title: String?
        /// Width divided by height of each page.
        var aspects: [CGFloat]
    }

    struct Heading: Equatable, Sendable {
        let title: String
        let y: CGFloat
    }

    /// Each paper's page, down from the top of the folder.
    let frames: [CGRect]
    let headings: [Heading]
    let height: CGFloat

    static let margin: CGFloat = 16
    static let gap: CGFloat = 14
    /// Between a page and its name.
    static let captionGap: CGFloat = 7
    /// A page taller or wider than this is cut.
    private static let shapes: ClosedRange<CGFloat> = 0.66...2

    init(_ groups: [Group], metrics: VaultMetrics, columns: Int = 2) {
        let columns = max(columns, 1)
        let width = ((metrics.folderWidth - 2 * Self.margin - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)).rounded(.down)
        let caption = Self.captionGap + 35 * metrics.smallText + 12
        var frames: [CGRect] = [], headings: [Heading] = [], top = metrics.folderBar
        for group in groups where !group.aspects.isEmpty {
            if let title = group.title {
                headings.append(Heading(title: title, y: top))
                top += 18 * metrics.smallText + 16
            }
            var ends = [CGFloat](repeating: top, count: columns)
            for aspect in group.aspects {
                let column = ends.indices.min { ends[$0] < ends[$1] - 0.5 } ?? 0
                let height = (width / Self.shape(aspect)).rounded()
                frames.append(CGRect(x: Self.margin + CGFloat(column) * (width + Self.gap), y: ends[column], width: width, height: height))
                ends[column] += height + caption
            }
            top = (ends.max() ?? top) + 4
        }
        self.frames = frames
        self.headings = headings
        height = top + 24
    }

    /// The part of a page's shape that is shown.
    static func shape(_ aspect: CGFloat) -> CGFloat { min(max(aspect, shapes.lowerBound), shapes.upperBound) }

    /// A page wider than it's tall, such as an ID card. It opens at the full width of its folder.
    static func isWide(_ aspect: CGFloat) -> Bool { aspect > 1.1 }

    /// The round corners of a page this wide. They grow with it, so a paper that opens keeps its shape.
    static func cornerRadius(aspect: CGFloat, width: CGFloat) -> CGFloat { width * (isWide(aspect) ? 12.0 / 342 : 7.0 / 300) }

    /// The page of a paper that is open, in its folder.
    static func openFrame(aspect: CGFloat, metrics: VaultMetrics) -> CGRect {
        let width = metrics.folderWidth - (isWide(aspect) ? 32 : 74)
        return CGRect(x: (metrics.folderWidth - width) / 2, y: metrics.folderBar + 2, width: width, height: (width / shape(aspect)).rounded())
    }

    /// A paper in the closed folder: the first three show an edge above the front, and the others lie behind it.
    static func closed(_ index: Int, width: CGFloat, metrics: VaultMetrics) -> Place {
        let edge = edge(min(index, 3))
        return Place(x: edge.x, y: edge.y, scale: edgeWidth(metrics) / width, angle: edge.angle)
    }

    static func edge(_ index: Int) -> (x: CGFloat, y: CGFloat, angle: Double) {
        switch index {
        case 0: (34, 10.2, 0)
        case 1: (28, 6.4, 0.2)
        case 2: (21, 2.6, -0.25)
        default: (34, 18, 0)
        }
    }

    static func edgeWidth(_ metrics: VaultMetrics) -> CGFloat { metrics.folderWidth - 56 }
}

// MARK: Pulling down

/// How the Vault follows your finger while you pull down what is open. It goes back the way it came: what is open
/// stays under your finger, and everything else already starts for its place.
nonisolated struct PullShape: Equatable, Sendable {
    enum Part: Sendable {
        /// The other cards and folders, and the papers around an open one.
        case around
        case caption
        /// What was read from the document, and the buttons.
        case facts
    }

    /// Past this, or with a flick, it closes.
    static let toClose: CGFloat = 110
    static let flick: CGFloat = 500

    /// A page is pulled. Else a whole folder or a card.
    var isPage: Bool
    /// How far your finger went.
    var offset: CGSize
    /// Where it went down, in what you pull.
    var anchor: CGPoint = .zero

    private var amount: CGFloat { min(max(offset.height, offset.width * 1.4, 0) / (isPage ? 420 : 620), 1) }

    /// How far this part is on its way to where it goes when you let go.
    func amount(_ part: Part) -> CGFloat {
        switch part {
        case .around: min(amount * (isPage ? 1.2 : 0.5), 1)
        case .caption: isPage ? amount : amount * 0.8
        case .facts: min(amount * 3, 1)
        }
    }

    /// What you pull, from its open place. A page follows one to one and gets smaller; a folder or a card gives less.
    func pulled(_ place: Place) -> Place {
        let down = max(offset.height, 0)
        let shrink = isPage ? 1 - min(max(down, abs(offset.width)) / 900, 0.4) : 1 - min(down / 5000, 0.08)
        var place = place
        place.scale *= shrink
        // It gets smaller around your finger.
        place.x += offset.width * (isPage ? 1 : 0.25) + anchor.x * (1 - shrink)
        place.y += down * (isPage ? 1 : 0.8) + anchor.y * (1 - shrink)
        return place
    }

    /// The front of the open folder, from the folder's corner. It doesn't follow your finger: like the other folders,
    /// it's already on its way, from where it fell (`fallen`) to where the folder lies in the stack (`rest`).
    func front(fallen: CGFloat, rest: CGFloat) -> CGPoint {
        // A page that you pull leaves its folder where it is.
        let folder = isPage ? Place() : pulled(Place())
        let y = fallen + (rest - fallen) * amount(.around)
        return CGPoint(x: -folder.x / folder.scale, y: (y - folder.y) / folder.scale)
    }

    static func closes(_ offset: CGSize, velocity: CGPoint) -> Bool {
        max(offset.height, offset.width) > toClose || max(velocity.y, velocity.x) > flick
    }
}
