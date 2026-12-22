import SwiftData
import SwiftUI

/// Where a document's page grows from in the Vault: a paper in an open folder, or a Key document's card. The page's
/// own copy of the paper or the card makes the flight, from the first frame to the last, and the Vault leaves its place
/// empty meanwhile. So it's one thing that moves, and it goes on scrolling with the page once it's there.
enum PageFlight {
    case paper(PaperFlight)
    case card(CardFlight)

    var stage: VaultStage {
        switch self {
        case .paper(let flight): flight.stage
        case .card(let flight): flight.stage
        }
    }

    var isCard: Bool { if case .card = self { true } else { false } }

    /// The page is open, or on its way there.
    var isOpen: Bool {
        switch self {
        case .paper(let flight): flight.isOpen
        case .card(let flight): flight.isOpen
        }
    }

    /// Where the facts start, under the paper or the card.
    var contentTop: CGFloat {
        switch self {
        case .paper(let flight): flight.openFrame.maxY + 16
        case .card(let flight): flight.metrics.openCardY + flight.metrics.cardHeight + 18
        }
    }
}

struct PaperFlight {
    let paper: VaultPaper
    let category: String
    /// Its place among the papers of the folder.
    let index: Int
    /// Its page in the open folder, when that isn't scrolled.
    let frame: CGRect
    let aspect: CGFloat
    let folderScroll: ScrollSpot
    let metrics: VaultMetrics
    let stage: VaultStage

    var openFrame: CGRect { PaperGrid.openFrame(aspect: aspect, metrics: metrics) }
    var isOpen: Bool { stage.page == paper.id }
    var isFolderOpen: Bool { stage.front == .folder(category) }

    /// The place of the page's paper now. The page and the folder can be scrolled when it goes back.
    func place(pageScroll: CGFloat) -> Place {
        let open = openFrame
        if isOpen { return Place(x: open.minX, y: open.minY) }
        if isFolderOpen {
            return Place(x: frame.minX, y: frame.minY - folderScroll.y + pageScroll, scale: frame.width / open.width)
        }
        return PaperGrid.closed(index, width: open.width, metrics: metrics).moved(y: pageScroll)
    }
}

struct CardFlight {
    let card: VaultCard
    /// Its place in the deck, down from the top of the stack.
    let deckY: CGFloat
    /// No other card lies on it there, so it shows whole.
    let isLast: Bool
    let metrics: VaultMetrics
    let stage: VaultStage

    var isOpen: Bool { stage.front == .card(card.id) }

    func place(pageScroll: CGFloat) -> Place {
        let x = metrics.cardX - metrics.folderX
        return isOpen ? Place(x: x, y: metrics.openCardY) : Place(x: x, y: stage.openTop + deckY + pageScroll)
    }
}

// MARK: What flies

/// The paper of a page: it grows out of its folder, follows your finger when you pull it, and goes back.
struct FlyingPaper: View {
    let flight: PaperFlight
    let picture: PagePictures.Source
    let pageScroll: ScrollSpot
    let isUnlocked: Bool
    let pages: Int
    let namespace: Namespace.ID
    let onTap: () -> Void

    var body: some View {
        let stage = flight.stage, frame = flight.openFrame, isOpen = flight.isOpen
        // The start of a pull works out its place again: the page can be scrolled by now.
        let _ = stage.isPulling
        PaperButton(
            picture: picture, symbol: flight.paper.kind.symbol, showsNumber: flight.paper.showsNumber, isUnlocked: isUnlocked,
            pages: pages, showsPages: isOpen, cornerRadius: PaperGrid.cornerRadius(aspect: flight.aspect, width: frame.width),
            namespace: namespace, onTap: onTap
        )
        .frame(width: frame.width, height: frame.height)
        .overlay { PaperCover(isIn: !flight.isFolderOpen, scale: PaperGrid.edgeWidth(flight.metrics) / frame.width) }
        .allowsHitTesting(isOpen)
        .modifier(Placed(place: flight.place(pageScroll: pageScroll.y), role: isOpen ? .pulled : .still, stage: stage, isMoved: isOpen))
        .onAppear { stage.paperFrame = frame }
    }
}

/// A Key document's card on its page. It comes from the deck with the cards on top of it falling away.
struct FlyingCard: View {
    let flight: CardFlight
    let pageScroll: ScrollSpot

    var body: some View {
        let stage = flight.stage, isOpen = flight.isOpen
        let _ = stage.isPulling
        WalletCard(card: flight.card, isFront: isOpen || flight.isLast, peek: flight.metrics.peek)
            .frame(width: flight.metrics.cardWidth, height: flight.metrics.cardHeight)
            .onTapGesture { stage.back() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("focused card")
            .accessibilityHint("Puts the card back.")
            .modifier(Placed(place: flight.place(pageScroll: pageScroll.y), role: isOpen ? .pulled : .still, stage: stage, isMoved: isOpen))
    }
}

/// The place of a paper or a card while its page goes back there. It looks still before the last little movement is
/// over, so it already takes a tap: the page turns around and opens again.
struct EmptyPlace: View {
    let onTap: () -> Void

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityHidden(true)
    }
}

/// A document's page, as a button that opens the whole file.
struct PaperButton: View {
    /// The viewer grows out of the paper with this name.
    static let sourceID = "paper"

    let picture: PagePictures.Source
    let symbol: String
    let showsNumber: Bool
    let isUnlocked: Bool
    let pages: Int
    var showsPages = true
    var cornerRadius: CGFloat = 7
    let namespace: Namespace.ID
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            PaperPicture(source: picture, size: .page, symbol: symbol, showsNumber: showsNumber, isUnlocked: isUnlocked, cornerRadius: cornerRadius)
                .overlay(alignment: .bottomTrailing) {
                    if pages > 1 {
                        Label("\(pages) pages", systemImage: "doc.on.doc")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.regularMaterial, in: Capsule())
                            .padding(10)
                            .opacity(showsPages ? 1 : 0)
                    }
                }
        }
        .buttonStyle(PressedPaper())
        .disabled(picture.bookmark == nil)
        .matchedTransitionSource(id: Self.sourceID, in: namespace) { $0.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)) }
        .accessibilityLabel(pages > 1 ? "The document, \(pages) pages" : "The document")
        .accessibilityHint("Opens the whole file.")
        .accessibilityIdentifier("open file")
    }
}

/// A paper gives a little under your finger.
struct PressedPaper: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

// MARK: Around the paper

/// The facts rise into place behind the paper, and leave first when it goes back.
struct RisesWithPage: ViewModifier {
    /// Nil on a page that was pushed, which has its facts from the start.
    let flight: PageFlight?

    func body(content: Content) -> some View {
        if let flight {
            content.modifier(Rising(flight: flight, distance: 60, follows: flight.isCard ? 0.86 : 0.6))
        } else {
            content
        }
    }
}

private struct Rising: ViewModifier {
    let flight: PageFlight
    /// How far below its place it starts.
    let distance: CGFloat
    /// How much of a pull it follows.
    let follows: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isOpen = flight.isOpen, pull = isOpen ? flight.stage.pull : nil
        content
            .opacity(isOpen ? 1 - (pull?.amount(.facts) ?? 0) : 0)
            .offset(y: isOpen ? max(pull?.offset.height ?? 0, 0) * follows : reduceMotion ? 0 : distance)
            .moves(with: isOpen) { _ in isOpen ? comes : goes }
    }

    /// The facts of a card wait until the folders are past them. They are gone before the last folder is past them on
    /// its way back.
    private var comes: Animation { .spring(duration: 0.46, bounce: 0.1).delay(flight.isCard ? 0.14 : 0.09) }
    private var goes: Animation { .easeOut(duration: flight.isCard ? 0.14 : 0.2) }
}

/// The bar of a document's page. A page that was pushed has the system's bar. One that grew out of the Vault has its
/// buttons on the page itself.
struct PageChrome<MoreMenu: View>: ViewModifier {
    let title: String
    let flight: PageFlight?
    @ViewBuilder let menu: MoreMenu

    func body(content: Content) -> some View {
        switch flight {
        case .paper(let paper):
            content
                // The same as the one of its folder, which lies under the page.
                .overlay(alignment: .top) {
                    FolderStrip(style: CategoryStyle.of(paper.category), isOpen: paper.isFolderOpen, metrics: paper.metrics)
                }
                .overlay(alignment: .topTrailing) {
                    menu.glassCircle()
                        .padding(.top, VaultMetrics.folderButtonY)
                        .padding(.trailing, VaultMetrics.folderButtonX)
                        .modifier(Appearing(flight: .paper(paper)))
                }
        case .card(let card):
            content
                .overlay(alignment: .top) {
                    TopShade(color: Color(.systemGroupedBackground), height: card.metrics.openCardY).modifier(Appearing(flight: .card(card)))
                }
                .overlay(alignment: .top) {
                    HStack {
                        BackButton { card.stage.back() }
                        Spacer()
                        menu.glassCircle()
                    }
                    .padding(.top, card.metrics.top + 4)
                    .padding(.horizontal, VaultMetrics.folderButtonX)
                    .modifier(Appearing(flight: .card(card)))
                }
        case nil:
            content
                .background(Color(.systemGroupedBackground))
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .primaryAction) { menu } }
                // The tab bar would cover the end of the page.
                .toolbar(.hidden, for: .tabBar)
                .screenCheck(reason: "Open \(title)")
        }
    }
}

/// The buttons and the shade of a page fade with it.
private struct Appearing: ViewModifier {
    let flight: PageFlight

    func body(content: Content) -> some View {
        let isOpen = flight.isOpen
        content
            .opacity(isOpen ? 1 - (flight.stage.pull?.amount(.facts) ?? 0) : 0)
            .moves(with: isOpen) { _ in isOpen ? .easeOut(duration: 0.25).delay(0.15) : .easeOut(duration: 0.12) }
    }
}

/// Hides what scrolls up under the buttons of a card's page. It ends where the card starts, so nothing lies in it before
/// you scroll.
private struct TopShade: View {
    let color: Color
    let height: CGFloat

    var body: some View {
        let solid = max(1 - 12 / height, 0)
        LinearGradient(stops: [.init(color: color, location: 0), .init(color: color, location: solid), .init(color: color.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct BackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label("Back", systemImage: "chevron.backward") }
            .glassCircle()
            .accessibilityIdentifier("back")
    }
}

extension View {
    /// A round button of glass with only its symbol, as in the system's bars.
    func glassCircle() -> some View {
        labelStyle(.iconOnly)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: Circle())
    }
}
