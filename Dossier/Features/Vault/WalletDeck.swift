import SwiftData
import SwiftUI
import UIKit

/// The Key documents at the top of the stack, like Apple Wallet. Each card shows its top edge over the next one, and
/// the last one shows whole, above the folders.
///
/// - Tap a card: it comes forward, and everything else falls away. Its page draws it from then on (`FlyingCard`).
/// - When there are many, only the front ones show, and a tap on the edges of the others unfolds the deck.
/// - Touch and hold a card, then drag it up or down: the other cards make room, and the new order is saved when you
///   let go.
struct CardInStack: View {
    let card: VaultCard
    let index: Int
    /// How many cards at the back are folded away.
    let folded: Int
    /// It lies behind the last card that shows an edge.
    let isCovered: Bool
    let place: Place
    let role: Placed.Role
    /// No other card lies on it, so it shows whole.
    let isLast: Bool
    /// Its lower part shows. Also while you move a card, when `isLast` is off.
    let showsDetails: Bool
    /// Something is open, so it lies in the thin stack at the bottom.
    let isAside: Bool
    let delay: Double
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions
    let drag: StackDrag
    let onUnfold: () -> Void

    var body: some View {
        let isFolded = index < folded
        // Its page draws it while it's out of the deck.
        let isAway = stage.fronts.contains(.card(card.id)), isDragged = drag.item == card.hash
        WalletCard(card: card, isFront: isLast && !isDragged, showsDetails: showsDetails || isDragged, peek: metrics.peek)
            .frame(width: metrics.cardWidth, height: metrics.cardHeight)
            .onTapGesture { isFolded ? onUnfold() : actions.open(card, stage: stage) }
            .gesture(reorder)
            .accessibilityElement(children: .combine)
            // Only the part that shows: the next card or a folder lies on the rest.
            .contentShape(.accessibility, Rectangle().size(width: metrics.cardWidth, height: isLast ? metrics.cardHeight : metrics.peek))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("card \(card.name)")
            .accessibilityHint("Opens the document. Touch and hold, then drag, to move the card.")
            .accessibilityActions {
                if drag.canMove(index, by: -1) {
                    Button("Move up") { drag.move(index, by: -1) }
                }
                if drag.canMove(index, by: 1) {
                    Button("Move down") { drag.move(index, by: 1) }
                }
            }
            .modifier(Dragged(isDragged: isDragged, drag: drag))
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
            drag.drag(card.hash, by: offset)
        } onEnded: {
            drag.end()
        }
    }
}

/// Lifts a card or a folder, and moves it under your finger. Only this reads how far it is.
struct Dragged: ViewModifier {
    let isDragged: Bool
    let drag: StackDrag

    func body(content: Content) -> some View {
        content
            .scaleEffect(isDragged ? 1.03 : 1)
            .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: 16, y: 10)
            .offset(y: isDragged ? drag.offset : 0)
    }
}

// MARK: Reordering

/// What you move in one of the two stacks, a card or a folder, and the slot it would go to.
@Observable
final class StackDrag {
    /// A card's content hash, or a folder's category.
    private(set) var item: String?
    private(set) var from = 0
    /// Where it goes when you let go. The others make room for it.
    private(set) var to = 0
    private(set) var offset: CGFloat = 0

    /// The stack as it's shown now.
    struct Stack: Equatable {
        var items: [String] = []
        /// How many at the start stay where they are, such as the cards that are folded away.
        var fixedFirst = 0
        /// The same at the end, such as the folder "Other".
        var fixedLast = 0
        /// How far apart they are.
        var pitch: CGFloat = 56
        /// Not while a search shows only some of them.
        var canChange = true

        /// The slots that you can move something from and to.
        var slots: Range<Int> { fixedFirst..<max(items.count - fixedLast, fixedFirst) }
    }

    /// When others come or go, the one you move goes back to its place.
    @ObservationIgnored var stack = Stack() {
        didSet {
            guard item != nil, stack != oldValue else { return }
            item = nil
            offset = 0
        }
    }
    /// Saves the new order.
    @ObservationIgnored private let save: ([String]) -> Void

    init(save: @escaping ([String]) -> Void) { self.save = save }

    func drag(_ item: String, by offset: CGFloat) {
        guard stack.canChange, stack.slots.count > 1, let index = stack.items.firstIndex(of: item), stack.slots.contains(index) else { return }
        if self.item != item {
            withAnimation(.snappy(duration: 0.2)) {
                self.item = item
                from = index
                to = index
            }
        }
        self.offset = offset
        let slot = Self.target(from: from, offset: offset, in: stack.slots, pitch: stack.pitch)
        if slot != to { withAnimation(.snappy(duration: 0.25)) { to = slot } }
    }

    func end() {
        guard item != nil else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
            if to != from { save(Self.moved(stack.items, from: from, to: to)) }
            item = nil
            offset = 0
        }
    }

    /// Whether VoiceOver can move this one a slot up (-1) or down (1).
    func canMove(_ index: Int, by step: Int) -> Bool {
        stack.canChange && stack.slots.contains(index) && stack.slots.contains(index + step)
    }

    func move(_ index: Int, by step: Int) {
        guard canMove(index, by: step) else { return }
        withAnimation(.snappy) { save(Self.moved(stack.items, from: index, to: index + step)) }
    }

    /// The slot that something is drawn in while another one is moved. The one you move keeps its own: it follows your
    /// finger from there.
    func slot(of index: Int, count: Int) -> Int {
        // The stack can change under your finger. Then `from` and `to` are still those of the old one.
        guard item != nil, index != from, max(from, to) < count else { return index }
        if from < to, index > from, index <= to { return index - 1 }
        if to < from, index >= to, index < from { return index + 1 }
        return index
    }

    /// The slot that something lands in when you move it `offset` points from slot `from`.
    nonisolated static func target(from: Int, offset: CGFloat, in slots: Range<Int>, pitch: CGFloat) -> Int {
        guard !slots.isEmpty else { return from }
        return min(max(from + Int((offset / pitch).rounded()), slots.lowerBound), slots.upperBound - 1)
    }

    /// The items with one moved from `from` to `to`.
    nonisolated static func moved(_ items: [String], from: Int, to: Int) -> [String] {
        guard items.indices.contains(from), items.indices.contains(to) else { return items }
        var result = items
        let item = result.remove(at: from)
        result.insert(item, at: to)
        return result
    }
}

/// Touch and hold, then drag up or down: reports how far the finger moved over the stack since the hold began. A scroll
/// view around it still scrolls when the finger moves before the hold is done. After that, it scrolls by itself while
/// the finger is near the top or the bottom of the screen.
struct HoldAndDrag: UIGestureRecognizerRepresentable {
    var minimumDuration: TimeInterval = 0.3
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    final class Coordinator: NSObject {
        var onChanged: (CGFloat) -> Void = { _ in }
        private weak var scrollView: UIScrollView?
        private var link: CADisplayLink?
        /// Where the finger is in the window, and where it went down in what scrolls.
        private var y: CGFloat = 0
        private var start: CGFloat = 0

        func begin(at y: CGFloat, in scrollView: UIScrollView?) {
            self.scrollView = scrollView
            self.y = y
            start = y + (scrollView?.contentOffset.y ?? 0)
            onChanged(0)
            link = CADisplayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }

        func move(to y: CGFloat) {
            self.y = y
            report()
        }

        func end() {
            link?.invalidate()
            link = nil
        }

        private func report() { onChanged(y + (scrollView?.contentOffset.y ?? 0) - start) }

        @objc private func step(_ link: CADisplayLink) {
            guard let scrollView, let window = scrollView.window else { return }
            let speed = HoldAndDrag.scrollSpeed(at: y, height: window.bounds.height, insets: window.safeAreaInsets)
            guard speed != 0 else { return }
            let top = -scrollView.adjustedContentInset.top
            let end = max(scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height, top)
            let now = scrollView.contentOffset.y, next = min(max(now + speed * (link.targetTimestamp - link.timestamp), top), end)
            // Never back from where the scroll view already is, such as past its end.
            guard speed > 0 ? next > now : next < now else { return }
            scrollView.contentOffset.y = next
            report()
        }
    }

    /// Points a second: up near the top of the screen, down near the tab bar, and faster closer to the edge.
    nonisolated static func scrollSpeed(at y: CGFloat, height: CGFloat, insets: UIEdgeInsets) -> CGFloat {
        let zone: CGFloat = 70, top = insets.top + 50 + zone, bottom = height - insets.bottom - 50 - zone
        if y < top { return -min((top - y) / zone, 1) * 520 }
        if y > bottom { return min((y - bottom) / zone, 1) * 520 }
        return 0
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = minimumDuration
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let window = recognizer.view?.window, point = recognizer.location(in: window)
        context.coordinator.onChanged = onChanged
        switch recognizer.state {
        case .began:
            var view = window?.hitTest(point, with: nil)
            while let other = view, !(other is UIScrollView) { view = other.superview }
            context.coordinator.begin(at: point.y, in: view as? UIScrollView)
        case .changed:
            context.coordinator.move(to: point.y)
        case .ended, .cancelled, .failed:
            context.coordinator.end()
            onEnded()
        default:
            break
        }
    }
}
