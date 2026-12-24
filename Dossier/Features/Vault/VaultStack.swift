import SwiftData
import SwiftUI

/// The Vault as two stacks: your Key documents as a deck of cards, and under it a folder for each category. Every part is
/// always there. What you open goes to the top of the screen, and the rest lies at the bottom meanwhile.
struct VaultStack: View {
    let library: VaultLibrary
    /// The documents that a search found. Nil when nothing is typed.
    let found: Set<PersistentIdentifier>?
    let isSearching: Bool
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions
    let arrivals: Arrivals

    @State private var drag = StackDrag { hashes in KeyDocuments.update { $0.reorder(hashes) } }
    @State private var folderDrag = StackDrag { names in CategoryList.update { $0.reorder(names) } }
    @State private var isSettled = true
    /// All Key documents show, also when there are many.
    @AppStorage("unfoldsKeyDocuments") private var isUnfolded = false
    @Environment(AppLock.self) private var appLock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A folder lists this many of the documents that were found in it. For more, you open it.
    private static let mostLines = 3

    var body: some View {
        let folders = library.folders.map { folder in found.map(folder.showing) ?? folder }
        let lines = folders.map { found == nil ? [] : Array($0.papers.prefix(Self.mostLines)) }
        // A search shows every card that it found.
        let canFold = found == nil && library.cards.count > FolderStack.mostCards
        let stack = FolderStack(
            metrics: metrics, cards: library.cards.map { card in found?.contains(card.id) ?? true },
            folders: folders.enumerated().map { $1.papers.isEmpty ? nil : lines[$0].count }, isSearching: isSearching,
            deck: !canFold ? .short : isUnfolded ? .unfolded : .folded
        )
        let front = front(in: library), order = front.map(order) ?? 0
        ZStack(alignment: .topLeading) {
            if canFold {
                DeckHeader(count: library.cards.count, isUnfolded: isUnfolded, metrics: metrics) { unfold(!isUnfolded) }
                    .modifier(StepsAside(isAside: front != nil))
                    .transition(.opacity)
            }
            ForEach(Array(library.cards.enumerated()), id: \.element.id) { index, card in
                CardInStack(
                    card: card, index: index, folded: stack.folded, isCovered: stack.isCovered(index), place: place(card: index, in: stack, front: front),
                    role: role(card: index, in: stack, front: front), isLast: stack.frontCard == index && !isSearching && drag.item == nil,
                    showsDetails: !isSearching && (stack.frontCard == index || drag.slot(of: index, count: library.cards.count) == library.cards.count - 1),
                    isAside: front != nil && front != .card(index), delay: delay(index, from: order), metrics: metrics, stage: stage, actions: actions, drag: drag,
                    onUnfold: { unfold(true) }
                )
                .modifier(Settling(order: index, isSettled: isSettled))
                .zIndex(drag.item == card.hash ? 90 : Double(drag.slot(of: index, count: library.cards.count)))
            }
            ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                let isOpen = front == .folder(index)
                FolderInStack(
                    folder: folder, lines: lines[index], fall: stack.fall(ofFront: index), restY: stack.folderYs[index],
                    place: place(folder: index, in: stack, front: front), role: role(folder: index, in: stack, front: front),
                    isOpen: isOpen, isAside: front != nil && !isOpen, delay: delay(library.cards.count + index, from: order),
                    index: index, drag: folderDrag, metrics: metrics, stage: stage, actions: actions
                )
                .modifier(Landing(count: arrivals.landed[folder.category] ?? 0))
                .modifier(Settling(order: library.cards.count + index, isSettled: isSettled))
                .zIndex(folderDrag.item == folder.category ? 1000 : Double(100 + folderDrag.slot(of: index, count: folders.count)))
            }
            // The page of a card lies right over its card, so the cards on top of that one also lie on the page.
            ForEach(openCards, id: \.card.id) { item in
                CardPage(card: item.card, document: item.document, deckY: stack.cardYs[item.index], edge: edge(around: item.index, in: stack), isLast: stack.frontCard == item.index && !isSearching, metrics: metrics, stage: stage)
                    .zIndex(Double(item.index) + 0.5)
            }
            ForEach(arrivals.flying) { arrival in
                if let index = folders.firstIndex(where: { $0.category == arrival.category }) {
                    ArrivingPaper(arrival: arrival, end: CGPoint(x: metrics.folderX + 190, y: stack.folderYs[index] + 4), arrivals: arrivals)
                        .zIndex(Double(99 + index) + 0.5)
                }
            }
        }
        .frame(width: metrics.screen.width, height: stack.height, alignment: .topLeading)
        .animation(reduceMotion ? nil : .spring(duration: 0.42, bounce: 0.1), value: stack)
        .modifier(DragFeedback(drag: drag))
        .modifier(DragFeedback(drag: folderDrag))
        .onChange(of: StackDrag.Stack(items: library.cards.map(\.hash), fixedFirst: stack.folded, pitch: metrics.peek, canChange: !isSearching && found == nil), initial: true) { _, cards in
            drag.stack = cards
        }
        .onChange(of: StackDrag.Stack(items: folders.map(\.category), fixedLast: fixedFolders, pitch: metrics.pitch, canChange: !isSearching && found == nil), initial: true) { _, folders in
            folderDrag.stack = folders
        }
        // While Dossier is locked, the stack lies a little lower. It settles as the lock screen goes.
        .onChange(of: appLock.isLocked, initial: true) { _, isLocked in isSettled = !isLocked }
    }

    private func unfold(_ isUnfolded: Bool) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.42, bounce: 0.1)) { self.isUnfolded = isUnfolded }
    }

    /// The folders at the end that keep their place: "Other", and those that aren't in your list of categories.
    private var fixedFolders: Int {
        let list = CategoryList.current
        return library.folders.reversed().prefix { !list.canMove($0.category) }.count
    }

    // MARK: Places

    /// What is open, by its place in the stack.
    private func front(in library: VaultLibrary) -> FolderStack.Front? {
        switch stage.front {
        case .card(let id): library.cards.firstIndex { $0.id == id }.map { .card($0) }
        case .folder(let category): library.folders.firstIndex { $0.category == category }.map { .folder($0) }
        case nil: nil
        }
    }

    private func order(_ front: FolderStack.Front) -> Int {
        switch front {
        case .card(let index): index
        case .folder(let index): library.cards.count + index
        }
    }

    /// The parts next to the one you tapped leave first, and each other one this much later.
    static let delay = 0.012

    /// Around a card, all leave together: between cards that leave one by one, you would see the ones behind them.
    private func delay(_ order: Int, from front: Int) -> Double {
        if case .card = stage.front { return 0 }
        return Self.delay * Double(min(abs(order - front), 6))
    }

    private func place(card index: Int, in stack: FolderStack, front: FolderStack.Front?) -> Place {
        guard let front, front != .card(index) else { return stack.card(drag.slot(of: index, count: library.cards.count)) }
        return stack.tuckedCard(index, front: front, underPage: stage.showsPage).moved(y: -stage.openTop)
    }

    private func role(card index: Int, in stack: FolderStack, front: FolderStack.Front?) -> Placed.Role {
        guard let front, front != .card(index) else { return .still }
        // A pull goes one step back: to the whole Vault, or from a page to its folder.
        return .around(next: stage.closesAll ? stack.card(index) : stack.tuckedCard(index, front: front, underPage: false).moved(y: -stage.openTop))
    }

    private func place(folder index: Int, in stack: FolderStack, front: FolderStack.Front?) -> Place {
        guard let front else { return stack.folder(folderDrag.slot(of: index, count: library.folders.count)) }
        if front == .folder(index) { return Place(x: metrics.folderX, y: metrics.openFolderY - stage.openTop) }
        return stack.tuckedFolder(index, front: front, underPage: stage.showsPage).moved(y: -stage.openTop)
    }

    private func role(folder index: Int, in stack: FolderStack, front: FolderStack.Front?) -> Placed.Role {
        guard let front else { return .still }
        // With a page open, a pull moves the page and not the folder.
        if front == .folder(index) { return stage.page == nil ? .pulled : .still }
        return .around(next: stage.closesAll ? stack.folder(index) : stack.tuckedFolder(index, front: front, underPage: false).moved(y: -stage.openTop))
    }

    /// The top of everything around an open card, on the screen: now, and once it's back.
    private func edge(around card: Int, in stack: FolderStack) -> CardPage.Edge {
        let edge = stack.edge(around: card, top: stage.openTop, underPage: true)
        return CardPage.Edge(tucked: edge.tucked, rest: edge.rest)
    }

    // MARK: Cards that are out

    private struct OpenCard {
        let index: Int
        let card: VaultCard
        let document: SourceDocument
    }

    private var openCards: [OpenCard] {
        stage.fronts.compactMap { front in
            guard case .card(let id) = front, let index = library.cards.firstIndex(where: { $0.id == id }), let document = actions.document(id) else { return nil }
            return OpenCard(index: index, card: library.cards[index], document: document)
        }
    }
}

/// The line above a deck of many cards. It shows them all, or folds away all but the ones in front.
private struct DeckHeader: View {
    let count: Int
    let isUnfolded: Bool
    let metrics: VaultMetrics
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Text("Key documents").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(isUnfolded ? "Show fewer" : "Show all \(count)").foregroundStyle(Color.dsTint)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(Color.dsTint)
                    .rotationEffect(.degrees(isUnfolded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 6)
            .frame(width: metrics.cardWidth, height: FolderStack.headerHeight(metrics), alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: metrics.cardX)
        .accessibilityIdentifier("all key documents")
    }
}

/// The page of a Key document's card. It covers the screen down to the thin stack at the bottom.
private struct CardPage: View {
    /// The top of the other cards and the folders, on the screen.
    struct Edge {
        /// While the page is open.
        let tucked: CGFloat
        /// In the whole Vault.
        let rest: CGFloat
    }

    let card: VaultCard
    let document: SourceDocument
    let deckY: CGFloat
    let edge: Edge
    let isLast: Bool
    let metrics: VaultMetrics
    let stage: VaultStage

    var body: some View {
        let isOpen = stage.front == .card(card.id)
        DocumentDetailView(document: document, flight: .card(CardFlight(card: card, deckY: deckY, isLast: isLast, metrics: metrics, stage: stage)))
            .frame(width: metrics.folderWidth, height: metrics.tuckedY(0, underPage: true))
            .modifier(AboveTheOthers(edge: edge, deckY: deckY, isOpen: isOpen, metrics: metrics, stage: stage))
            .offset(x: metrics.folderX, y: -stage.openTop)
            .onAppear { stage.arrive() }
            .allowsHitTesting(isOpen)
            .accessibilityHidden(while: !isOpen)
            .accessibilityAction(.escape) { stage.back() }
    }
}

/// The page of a card lies over the cards that were above it, and its text would show on them while they fall. So the page
/// shows only down to the top of the falling stack, as if it lay behind it. The card itself always shows whole.
private struct AboveTheOthers: ViewModifier {
    let edge: CardPage.Edge
    let deckY: CGFloat
    let isOpen: Bool
    let metrics: VaultMetrics
    let stage: VaultStage

    /// Room for the shadow of the card. The text starts a little lower.
    private static let shadow: CGFloat = 14

    func body(content: Content) -> some View {
        let pull = isOpen ? stage.pull : nil
        let open = Place(y: metrics.openCardY), card = isOpen ? pull?.pulled(open) ?? open : Place(y: stage.openTop + deckY)
        let others = isOpen ? edge.tucked + (edge.rest - edge.tucked) * (pull?.amount(.around) ?? 0) : edge.rest
        content.mask { Window(others: others, card: card.y + metrics.cardHeight * card.scale + Self.shadow).padding(.horizontal, -metrics.folderX - 20) }
    }

    private struct Window: Shape {
        var others: CGFloat
        var card: CGFloat

        var animatableData: AnimatablePair<CGFloat, CGFloat> {
            get { AnimatablePair(others, card) }
            set { (others, card) = (newValue.first, newValue.second) }
        }

        func path(in rect: CGRect) -> Path {
            // The card can be above the screen, when the Vault is scrolled.
            Path(CGRect(x: rect.minX, y: rect.minY - 1000, width: rect.width, height: 1000 + max(others, card)))
        }
    }
}

// MARK: Small movements

/// You feel it when a card or a folder comes loose, and each time it goes past another one.
private struct DragFeedback: ViewModifier {
    let drag: StackDrag

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.impact(weight: .medium), trigger: drag.item) { _, new in new != nil }
            .sensoryFeedback(.selection, trigger: drag.to) { _, _ in drag.item != nil }
    }
}

/// The cards and folders come up into place when Dossier unlocks, one after the other.
private struct Settling: ViewModifier {
    let order: Int
    let isSettled: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let order = Double(min(order, 9))
        content
            .offset(y: isSettled || reduceMotion ? 0 : 26 + 9 * order)
            .animation(isSettled ? .spring(duration: 0.62, bounce: 0.24).delay(0.035 * order) : nil, value: isSettled)
    }
}

/// A folder hops when a new paper lands in it.
private struct Landing: ViewModifier {
    let count: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: count) { folder, y in
            folder.offset(y: y)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-9, duration: 0.12)
                SpringKeyframe(0, duration: 0.5, spring: .bouncy)
            }
        }
    }
}
