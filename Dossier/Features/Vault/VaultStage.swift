import SwiftData
import SwiftUI
import UIKit

/// What is open in the Vault: a folder, the page of a paper in it, or a Key document's card.
///
/// Everything lies in one stack. What you open goes to the top of the screen, and the rest goes down to a thin stack
/// at the bottom. What you see in an open folder is made when you open it: its first frame draws it just as it lay in
/// the closed one, and then it moves (`arrive`). It goes when it's back in its place. Each part of the Vault works out
/// its own place from what this says, so all of them move together, and you can turn any of it around half way.
@Observable
final class VaultStage {
    nonisolated enum Front: Hashable, Sendable {
        /// A folder, by its category.
        case folder(String)
        /// A Key document's card.
        case card(PersistentIdentifier)
    }

    /// What is open, or on its way there. Nil as soon as it goes back.
    private(set) var front: Front?
    /// The paper whose page is open in the folder, or on its way there.
    private(set) var page: PersistentIdentifier?
    /// The folders and cards that have an inside now: also while they're on their way there and back.
    private(set) var fronts: [Front] = []
    /// The papers that have a page now.
    private(set) var pages: [PersistentIdentifier] = []
    /// The page was opened from outside its folder: from a search. Going back then skips the folder.
    private(set) var isDirect = false

    /// You are pulling what is open.
    private(set) var isPulling = false
    /// How far you pulled it. This changes with each move of your finger, so only the small modifiers that move
    /// things read it (`Placed`).
    private(set) var pull: PullShape?

    /// Where the stack starts on the screen. It changes with each step of a scroll, so no view watches it.
    @ObservationIgnored var stackTop: CGFloat = 0 {
        didSet { if front != nil, openTop != stackTop { openTop = stackTop } }
    }
    /// The same, for what is open. The Vault doesn't scroll then.
    private(set) var openTop: CGFloat = 0
    /// How far the papers of the open folder, and the page that is open, are scrolled.
    @ObservationIgnored var folderScroll: ScrollSpot?
    @ObservationIgnored var pageScroll: ScrollSpot?
    /// Where the open paper is in its folder.
    @ObservationIgnored var paperFrame = CGRect.zero

    @ObservationIgnored private var next: (front: Front, page: PersistentIdentifier?)?
    /// The field to show first on a page.
    @ObservationIgnored private var focuses: [PersistentIdentifier: PersistentIdentifier] = [:]
    /// Counts the times each part turned around, so that the end of an earlier flight doesn't end a later one.
    @ObservationIgnored private var turns: [AnyHashable: Int] = [:]

    var isOpen: Bool { front != nil }
    /// The page of a paper or a card fills the screen.
    var showsPage: Bool { page != nil || isCard }

    /// Going back from here shows the whole Vault. Else it only closes the page.
    var closesAll: Bool { page == nil || isDirect }

    private var isCard: Bool { if case .card = front { true } else { false } }

    func focus(of page: PersistentIdentifier) -> PersistentIdentifier? { focuses[page] }

    // MARK: Opening

    /// How folders, cards and papers move.
    static let spring = Animation.spring(duration: 0.5, bounce: 0.16)
    /// After this, what moves with the spring is within a few points of its place, and as good as still.
    static let untilStill = Duration.milliseconds(420)

    /// Opens a folder or a card, or a folder with one of its papers.
    func open(_ front: Front, page: PersistentIdentifier? = nil, focus: PersistentIdentifier? = nil) {
        guard self.front == nil else { return }
        Speed.begin(page == nil && front.isFolder ? .folder : .document)
        openTop = stackTop
        isDirect = page != nil
        go(to: front, page: page, focus: focus)
    }

    /// Opens a paper in the open folder.
    func open(page: PersistentIdentifier) {
        guard let front, self.page == nil else { return }
        Speed.begin(.document)
        isDirect = false
        go(to: front, page: page, focus: nil)
    }

    private func go(to front: Front, page: PersistentIdentifier?, focus: PersistentIdentifier?) {
        // The same tap twice: it waits for its first frame.
        if let next, next.front == front, next.page == page { return }
        // A second tap came before the first thing opened: only the last one opens.
        if let next, next.front != front { fronts.removeAll { $0 == next.front } }
        if let other = next?.page, other != page { pages.removeAll { $0 == other } }
        next = (front, page)
        var isMade = true
        if !fronts.contains(front) {
            fronts.append(front)
            isMade = false
        }
        if let page {
            focuses[page] = focus
            if !pages.contains(page) {
                pages.append(page)
                isMade = false
            }
        }
        // On its way back: it turns around. Else its first frame has to come first.
        if isMade { arrive() }
    }

    /// The first frame of what opens is there, just as it lay in the stack. From here it moves.
    func arrive() {
        guard let next else { return }
        self.next = nil
        // The page of a card that went back can still be there. It would keep its card at the top, while all the others
        // go down: so the card is only in the deck again.
        fronts.removeAll { $0 != next.front && !$0.isFolder }
        turn(next.front)
        if let page = next.page { turn(page) }
        withAnimation(Self.spring, completionCriteria: .logicallyComplete) {
            front = next.front
            page = next.page
        } completion: {
            Speed.end(.folder)
            Speed.end(.document)
        }
    }

    // MARK: Closing

    /// One step back, to where you came from: from a page to its folder, and from there to the whole Vault. Then runs
    /// the action, if any.
    func back(then action: (() -> Void)? = nil) {
        if closesAll { close(then: action) } else { closePage(then: action) }
    }

    /// Puts everything back in the stack. Then runs the action, if any.
    func close(then action: (() -> Void)? = nil) {
        guard let front else {
            action?()
            return
        }
        let page = page
        let frontTurn = turn(front), pageTurn = page.map { turn($0) }
        withAnimation(Self.spring, completionCriteria: .removed) {
            self.front = nil
            self.page = nil
            endPull()
        } completion: { [self] in
            if turns[front] == frontTurn { fronts.removeAll { $0 == front } }
            if let page, turns[page] == pageTurn { pages.removeAll { $0 == page } }
        }
        after(action)
    }

    /// Puts the paper back in its folder. Then runs the action, if any.
    func closePage(then action: (() -> Void)? = nil) {
        guard let page else {
            action?()
            return
        }
        let turn = turn(page)
        withAnimation(Self.spring, completionCriteria: .removed) {
            self.page = nil
            endPull()
        } completion: { [self] in
            if turns[page] == turn { pages.removeAll { $0 == page } }
        }
        after(action)
    }

    /// The last little movement of a spring takes a while, and an action doesn't wait for that.
    private func after(_ action: (() -> Void)?) {
        guard let action else { return }
        Task {
            try? await Task.sleep(for: Self.untilStill)
            action()
        }
    }

    @discardableResult
    private func turn(_ part: AnyHashable) -> Int {
        turns[part, default: 0] += 1
        return turns[part, default: 0]
    }

    /// The documents changed: what is open can be in another folder now, or gone.
    func follow(_ library: VaultLibrary) {
        let folders = Set(library.folders.map(\.category)), cards = Set(library.cards.map(\.id))
        func exists(_ front: Front) -> Bool {
            switch front {
            case .folder(let category): folders.contains(category)
            case .card(let id): cards.contains(id)
            }
        }
        if let next, !exists(next.front) { self.next = nil }
        if fronts.contains(where: { !exists($0) }) { fronts.removeAll { !exists($0) } }
        if let front, !exists(front) {
            withAnimation(Self.spring) {
                self.front = nil
                page = nil
                endPull()
            }
            pages = []
        } else if let page, case .folder(let category) = front, library.folder(with: page)?.category != category {
            // It was moved to another folder. That one isn't open, so the paper has no place to go back to.
            withAnimation(Self.spring) {
                self.page = nil
                endPull()
            }
            pages.removeAll { $0 == page }
        }
    }

    // MARK: Pulling

    /// Whether a pull that starts at this place on the screen can close what is open: not in the thin stack at the
    /// bottom, and not where the finger scrolls.
    func canPull(from point: CGPoint, metrics: VaultMetrics) -> Bool {
        guard isOpen, point.y < metrics.tuckedY(0, underPage: showsPage) else { return false }
        return point.y < metrics.openFolderY + metrics.folderBar || ((showsPage ? pageScroll : folderScroll)?.y ?? 0) < 1
    }

    func startPull(at point: CGPoint, metrics: VaultMetrics) {
        guard let front else { return }
        // Where the part you pull is on the screen.
        let origin = switch front {
        case .card: CGPoint(x: metrics.cardX, y: metrics.openCardY)
        case .folder where page != nil: CGPoint(x: metrics.folderX + paperFrame.minX, y: metrics.openFolderY + paperFrame.minY)
        case .folder: CGPoint(x: metrics.folderX, y: metrics.openFolderY)
        }
        isPulling = true
        pull = PullShape(isPage: page != nil, offset: .zero, anchor: CGPoint(x: point.x - origin.x, y: point.y - origin.y))
    }

    func pull(to offset: CGSize) {
        guard pull != nil else { return }
        // When you let go, it goes on with the speed of your finger.
        var transaction = Transaction()
        transaction.tracksVelocity = true
        withTransaction(transaction) { pull?.offset = offset }
    }

    func letGo(velocity: CGPoint) {
        guard let pull else { return }
        if PullShape.closes(pull.offset, velocity: velocity) {
            back()
        } else {
            withAnimation(.spring(duration: 0.4, bounce: 0.2)) { endPull() }
        }
    }

    private func endPull() {
        if pull != nil { pull = nil }
        if isPulling { isPulling = false }
    }
}

nonisolated extension VaultStage.Front {
    var isFolder: Bool { if case .folder = self { true } else { false } }
}

/// How far a scroll view is scrolled. Views read it when they put something in its place, and don't follow it.
final class ScrollSpot {
    var y: CGFloat = 0
}

extension View {
    /// Keeps `spot` up to date with this scroll view.
    func tracksScroll(_ spot: ScrollSpot) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in spot.y = y }
    }
}

// MARK: Moving things

/// Draws something in its place, and moves it while you pull what is open. With Reduce Motion on, nothing flies when
/// something opens: it fades out here and in there.
struct Placed: ViewModifier {
    /// What a pull does to it.
    enum Role {
        /// It's already on its way to where it goes when you let go.
        case around(next: Place, part: PullShape.Part = .around)
        /// It is what you pull: it follows your finger.
        case pulled
        case still
    }

    let place: Place
    let role: Role
    let stage: VaultStage
    /// What sends it to another place: it's open, or something else is.
    let isMoved: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What fades out also changes to its new state, and the front of a folder falls. So it goes before you see that.
    private static let fade = AnyTransition.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.1)))

    func body(content: Content) -> some View {
        let place = now
        content
            // What fades in would also move from how it looked before: the front of a folder would come up again.
            .transaction(value: isMoved) { if reduceMotion { $0.animation = nil } }
            .scaleEffect(place.scale, anchor: .topLeading)
            .rotationEffect(.degrees(place.angle), anchor: .topLeading)
            .offset(x: place.x, y: place.y)
            .opacity(place.opacity)
            .id(reduceMotion && isMoved)
            .transition(reduceMotion ? Self.fade : .opacity)
    }

    private var now: Place {
        switch role {
        case .around(let next, let part): stage.pull.map { place.mixed(with: next, by: $0.amount(part)) } ?? place
        case .pulled: stage.pull?.pulled(place) ?? place
        case .still: place
        }
    }
}

extension View {
    /// Changes how this moves when `value` changes, if it moves at all: a delay, or another curve.
    func moves<Value: Equatable>(with value: Value, _ change: @escaping (Animation) -> Animation) -> some View {
        transaction(value: value) { transaction in
            if let animation = transaction.animation { transaction.animation = change(animation) }
        }
    }

    /// Hides this for VoiceOver for now. `accessibilityHidden(false)` would also show what is always hidden in it, such
    /// as the edges of the papers in a folder.
    func accessibilityHidden(while isHidden: Bool) -> some View {
        accessibilityHidden(true, isEnabled: isHidden)
    }
}

// MARK: The gesture

/// Pull down what is open to close it, or swipe from the left edge. The scroll view under your finger scrolls instead
/// when it isn't at its top, or when you drag up.
struct PullToClose: UIGestureRecognizerRepresentable {
    let stage: VaultStage
    let metrics: VaultMetrics
    /// Something is open.
    let isOn: Bool

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canPull: (CGPoint) -> Bool = { _ in false }
        /// How far the finger was when the pull began, so that what you pull doesn't jump to it.
        var start = CGPoint.zero

        /// A swipe back starts this close to the left edge.
        private static let edge: CGFloat = 28

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let window = pan.view?.window else { return false }
            let velocity = pan.velocity(in: window), moved = pan.translation(in: window), now = pan.location(in: window)
            let start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
            if start.x < Self.edge, velocity.x > abs(velocity.y) { return true }
            return velocity.y > abs(velocity.x) && canPull(start)
        }

        /// A scroll view waits until it's clear that this isn't a pull.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        update(recognizer, context.coordinator)
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        update(recognizer, context.coordinator)
    }

    private func update(_ recognizer: UIPanGestureRecognizer, _ coordinator: Coordinator) {
        coordinator.canPull = { [stage, metrics] in stage.canPull(from: $0, metrics: metrics) }
        if recognizer.isEnabled != isOn { recognizer.isEnabled = isOn }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let window = recognizer.view?.window
        let moved = recognizer.translation(in: window)
        switch recognizer.state {
        case .began:
            context.coordinator.start = moved
            stage.startPull(at: recognizer.location(in: window), metrics: metrics)
        case .changed:
            let start = context.coordinator.start
            stage.pull(to: CGSize(width: moved.x - start.x, height: moved.y - start.y))
        case .ended:
            stage.letGo(velocity: recognizer.velocity(in: window))
        case .cancelled, .failed:
            stage.letGo(velocity: .zero)
        default:
            break
        }
    }
}
