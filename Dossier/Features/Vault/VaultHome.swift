import SwiftData
import SwiftUI

/// The Vault: anything that needs you, and then your cards and folders as one stack. Pull it down to search.
///
/// It's laid out on the whole screen, also behind the bars and the keyboard. They come and go, and nothing moves for
/// them.
struct VaultHome: View {
    let library: VaultLibrary
    let search: VaultSearch
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions

    @State private var position = ScrollPosition(edge: .top)
    @State private var pull = SearchPull()
    /// The Vault still springs back from the pull that opened the search.
    @State private var isSpringingBack = false
    @State private var arrivals = Arrivals()
    @State private var isOnScreen = false
    /// The views of the search are made once, unseen, while the Vault lies still. The first pull then doesn't wait for it.
    @State private var isWarmingUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = stage.isOpen, isSearching = search.isOpen
        ZStack(alignment: .topLeading) {
            content(isOpen: isOpen, isSearching: isSearching)
            WholeVaultButton(stage: stage, metrics: metrics)
            VaultSearchBar(search: search, pull: pull, isSpringingBack: isSpringingBack, metrics: metrics, stage: stage, onSubmit: openOnlyResult)
        }
        .gesture(PullToClose(stage: stage, metrics: metrics, isOn: isOpen))
        .frame(width: metrics.screen.width, height: metrics.screen.height)
        // The keyboard makes the space smaller. The Vault keeps its size, and stays at the top.
        // Without a smallest size, this frame would be as high as the Vault.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .background { if isWarmingUp { SearchWarmUp(search: search) } }
        .background(Color(.systemGroupedBackground))
        .ignoresSafeArea()
        .task { await warmUp() }
        .onAppear {
            isOnScreen = true
            // The first frame goes to the screen right after this.
            DispatchQueue.main.async { Speed.end(.vault) }
        }
        .onDisappear { isOnScreen = false }
        .onChange(of: library) { old, new in
            arrivals.follow(from: old, to: new, stackTop: stage.stackTop, canFly: isOnScreen && !isSearching && !isOpen && !reduceMotion)
        }
        .onChange(of: isSearching) { _, isSearching in
            if isSearching, !isSpringingBack { withAnimation(.snappy(duration: 0.35)) { position.scrollTo(edge: .top) } }
        }
        // What was found starts at the top.
        .onChange(of: search.found) { if !isOpen, isSearching { position.scrollTo(edge: .top) } }
        .task(id: pictures) { await makePictures() }
    }

    private func content(isOpen: Bool, isSearching: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if isSearching {
                        SearchTop(search: search, left: metrics.left) { actions.open($0, in: library, stage: stage) }
                    } else {
                        Notices(notices: library.notices, actions: actions).padding(.horizontal, metrics.left)
                    }
                    Unsorted(rows: unsorted, isSearching: isSearching, arrivals: arrivals, actions: actions).padding(.horizontal, metrics.left)
                }
                .modifier(StepsAside(isAside: isOpen))
                VaultStack(library: library, found: search.found, isSearching: isSearching, metrics: metrics, stage: stage, actions: actions, arrivals: arrivals)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { stage.stackTop = $0 }
                    .zIndex(1)
                // It stays in its place during a search: made again, Siri's tip has no text for a moment.
                VStack(spacing: 22) {
                    FreeDocumentsNote()
                    SiriTipSection(hasReadDocuments: library.hasReadDocuments)
                    if library.unplaced.isEmpty { WaitingForCloud() }
                }
                .padding(.top, 22)
                .padding(.horizontal, metrics.left)
                // Siri's tip moved a little when the bars left.
                .geometryGroup()
                .modifier(StepsAside(isAside: isOpen || isSearching))
            }
            .environment(\.vaultGroupsInScroll, true)
            .padding(.top, metrics.contentTop)
            // Clear of the tab bar, or of the keyboard. The tab bar goes while something is open, and the stack may
            // not move then.
            .padding(.bottom, isSearching ? 380 : 110)
            .frame(width: metrics.screen.width)
            .frame(minHeight: metrics.screen.height, alignment: .top)
        }
        .scrollPosition($position)
        .modifier(BarEdge())
        .scrollDisabled(isOpen)
        .scrollIndicators(isOpen ? .hidden : .automatic)
        .scrollDismissesKeyboard(isSpringingBack ? .never : .immediately)
        .onScrollGeometryChange(for: CGFloat.self) {
            let distance = -($0.contentOffset.y + $0.contentInsets.top)
            // The same number while it's scrolled down: nothing here has to follow each step of a scroll.
            return distance < -1 ? -1 : max(distance, 0)
        } action: { _, distance in
            pull.update(distance)
            openPulledSearch()
        }
        .onScrollPhaseChange { _, phase in
            pull.isHeld = phase == .tracking || phase == .interacting
            openPulledSearch()
            if phase == .idle {
                isSpringingBack = false
                pull.rest()
            }
        }
        .accessibilityIdentifier("vault")
    }

    /// Documents without a folder. A search shows only the ones it found.
    private var unsorted: [VaultRow] {
        guard let found = search.found else { return library.unplaced }
        return library.unplaced.filter { found.contains($0.id) }
    }

    // MARK: Search

    /// You pulled far enough and let go.
    private func openPulledSearch() {
        guard pull.opensSearch, !search.isOpen, !stage.isOpen else { return }
        isSpringingBack = true
        search.open()
    }

    /// The return key opens the document when there is only one.
    private func openOnlyResult() {
        if let found = search.found, found.count == 1, let only = found.first { actions.open(.document(only), in: library, stage: stage) }
    }

    /// Not while you do something: it takes a few frames.
    private func warmUp() async {
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, !pull.isHeld, !search.isOpen, !stage.isOpen else { return }
        isWarmingUp = true
        try? await Task.sleep(for: .milliseconds(300))
        isWarmingUp = false
    }

    // MARK: Pictures

    /// The pages that the Vault can show, by content hash. A change makes the pictures that are missing.
    private var pictures: [String] { library.cards.map(\.hash) + library.folders.flatMap { $0.papers.map(\.hash) } }

    /// Makes the pictures before you ask for them, once the Vault lies still. First what one tap can show.
    private func makePictures() async {
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled else { return }
        await PagePictures.shared.prepare(library.cards.map(\.picture), .card)
        await PagePictures.shared.prepare(library.folders.flatMap { $0.papers.prefix(3).map(\.picture) }, .paper)
        await PagePictures.shared.prepare(library.folders.flatMap { $0.papers.map(\.picture) }, .paper)
    }
}

/// The title gets a background once something is scrolled under it. The Vault starts behind the title, so without this
/// the system always draws one.
private struct BarEdge: ViewModifier {
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!isScrolled, for: .top)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 5 } action: { _, new in isScrolled = new }
    }
}

/// What lies around the stack makes room while something is open.
struct StepsAside: ViewModifier {
    let isAside: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isAside ? 0 : 1)
            .moves(with: isAside) { _ in isAside ? .easeOut(duration: 0.12) : .easeOut(duration: 0.3).delay(0.12) }
            .allowsHitTesting(!isAside)
            .accessibilityHidden(while: isAside)
    }
}

/// The thin stack at the bottom, while something is open: a tap there puts everything back. So does a paper that you
/// drag there, and then you can drop it on another folder.
private struct WholeVaultButton: View {
    let stage: VaultStage
    let metrics: VaultMetrics

    @State private var isTargeted = false

    var body: some View {
        let isOpen = stage.isOpen
        Color.clear
            .frame(height: metrics.screen.height - metrics.tuckedY(0, underPage: stage.showsPage) + 6)
            .contentShape(Rectangle())
            .onTapGesture { stage.close() }
            .dropDestination(for: String.self) { _, _ in false } isTargeted: { isTargeted = $0 }
            .task(id: isTargeted) {
                guard isTargeted else { return }
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { stage.close() }
            }
            .allowsHitTesting(isOpen)
            .accessibilityElement()
            .accessibilityLabel("The whole Vault")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { stage.close() }
            .accessibilityHidden(!isOpen)
            .accessibilityIdentifier("whole vault")
            .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

// MARK: Above the stack

/// Documents that need you, and files that weren't added.
private struct Notices: View {
    let notices: [VaultNotice]
    let actions: VaultActions

    @Environment(ImportCoordinator.self) private var importer

    var body: some View {
        if !notices.isEmpty {
            AttentionSection(notices: notices, actions: actions).padding(.bottom, 22)
        }
        if !importer.unsupportedFiles.isEmpty || !importer.duplicates.isEmpty {
            ImportMessages().padding(.bottom, 22)
        }
    }
}

/// Files you just added come first, so you see them arrive and get read. Each one then goes to its folder.
private struct Unsorted: View {
    let rows: [VaultRow]
    let isSearching: Bool
    let arrivals: Arrivals
    let actions: VaultActions

    var body: some View {
        if !rows.isEmpty {
            VaultGroup {
                ForEach(rows) { row in
                    Button { actions.path.append(.document(row.id)) } label: {
                        HStack {
                            DocumentRow(row: row)
                            Spacer(minLength: 8)
                            VaultChevron()
                        }
                        .contentShape(Rectangle())
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { arrivals.rows[row.id] = $0 }
                    .accessibilityIdentifier("document \(row.name)")
                    .contextMenu {
                        Button("Read again", systemImage: "arrow.clockwise") { actions.reread(row.id) }
                        Button("Remove from Vault", systemImage: "trash", role: .destructive) { actions.remove(row.id) }
                    }
                }
            } header: {
                Text("Not sorted yet")
            } footer: {
                if !isSearching { Text("Each goes to its folder once Dossier has read it.") }
            }
            .padding(.bottom, 22)
            if !isSearching { WaitingForCloud().padding(.bottom, 22) }
        }
    }
}

/// Above what a search found: the answer. Before you type, questions to try.
private struct SearchTop: View {
    let search: VaultSearch
    /// Where the stack starts.
    let left: CGFloat
    let onOpen: (VaultRoute) -> Void

    var body: some View {
        if let answer = search.answers.answer {
            VaultAnswerCard(answer: answer) { fact in
                if let route = search.answers.route(to: fact) { onOpen(route) }
            }
            .padding(.horizontal, left + 16)
            .padding(.bottom, 22)
        } else if let found = search.found {
            if found.isEmpty { NothingFound(search: search) }
        } else if search.answers.examples?.isEmpty != true {
            examples
        }
    }

    /// The row is there before the questions are, so the stack goes to its place at once.
    private var examples: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if let examples = search.answers.examples {
                    ForEach(examples, id: \.self) { question in
                        Button { search.text = question } label: { Self.label(question) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Searches for this")
                            .transition(.opacity)
                    }
                } else {
                    Self.label(" ").hidden()
                }
            }
            .padding(.horizontal, left + 16)
        }
        .scrollIndicators(.hidden)
        .padding(.top, 2)
        .padding(.bottom, 16)
        .transition(.opacity)
    }

    private static func label(_ question: String) -> some View {
        Text(question)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.dsTint)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(Color.dsTintSoft, in: Capsule())
    }
}

private struct NothingFound: View {
    let search: VaultSearch

    var body: some View {
        ContentUnavailableView.search(text: search.text.trimmingCharacters(in: .whitespaces))
            .padding(.top, 40)
    }
}

// MARK: New documents

/// Documents that were just sorted. Each leaves its row as a paper and flies to its folder.
@Observable
final class Arrivals {
    struct Arrival: Identifiable {
        let id: PersistentIdentifier
        let paper: VaultPaper
        let category: String
        /// Where its row was, down from the top of the stack.
        let start: CGPoint
    }

    private(set) var flying: [Arrival] = []
    /// How many papers landed in each folder.
    private(set) var landed: [String: Int] = [:]
    /// Where the rows of the documents without a folder are on the screen.
    @ObservationIgnored var rows: [PersistentIdentifier: CGRect] = [:]

    /// More at once would only be a blur.
    private static let most = 4

    func follow(from old: VaultLibrary, to new: VaultLibrary, stackTop: CGFloat, canFly: Bool) {
        let left = Set(old.unplaced.map(\.id)).subtracting(new.unplaced.map(\.id))
        guard !left.isEmpty else { return }
        defer { left.forEach { rows[$0] = nil } }
        guard canFly else { return }
        for id in left.prefix(Self.most) {
            guard let row = rows[id], let folder = new.folder(with: id), let paper = folder.papers.first(where: { $0.id == id }) else { continue }
            flying.append(Arrival(id: id, paper: paper, category: folder.category, start: CGPoint(x: row.minX, y: row.minY - stackTop)))
        }
    }

    func land(_ arrival: Arrival) {
        landed[arrival.category, default: 0] += 1
    }

    func end(_ arrival: Arrival) {
        flying.removeAll { $0.id == arrival.id }
    }
}

/// A paper on its way from its row to its folder. It gets larger as you'd pick it up, and slips in behind the label.
struct ArrivingPaper: View {
    let arrival: Arrivals.Arrival
    /// The label of its folder, in the stack.
    let end: CGPoint
    let arrivals: Arrivals

    @State private var goes = false

    private static let width: CGFloat = 116

    var body: some View {
        let aspect = PagePictures.shared.aspect(of: arrival.paper.hash) ?? arrival.paper.kind.likelyAspect
        let start = Place(x: arrival.start.x, y: arrival.start.y, scale: 0.28)
        PaperPicture(source: arrival.paper.picture, size: .paper, symbol: arrival.paper.kind.symbol, showsNumber: arrival.paper.showsNumber, cornerRadius: 5)
            .frame(width: Self.width, height: Self.width / PaperGrid.shape(aspect))
            .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
            .keyframeAnimator(initialValue: start, trigger: goes) { paper, place in
                paper.scaleEffect(place.scale, anchor: .topLeading).offset(x: place.x, y: place.y).opacity(place.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.x) {
                    CubicKeyframe(start.x + 40, duration: 0.3)
                    CubicKeyframe(end.x, duration: 0.42)
                }
                KeyframeTrack(\.y) {
                    CubicKeyframe(start.y - 26, duration: 0.3)
                    CubicKeyframe(end.y, duration: 0.42)
                }
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1, duration: 0.3)
                    CubicKeyframe(0.36, duration: 0.42)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.6)
                    LinearKeyframe(0, duration: 0.12)
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .task {
                goes = true
                try? await Task.sleep(for: .milliseconds(600))
                arrivals.land(arrival)
                try? await Task.sleep(for: .milliseconds(200))
                arrivals.end(arrival)
            }
    }
}

/// What a pull shows, once and unseen.
private struct SearchWarmUp: View {
    let search: VaultSearch

    var body: some View {
        VStack {
            SearchTop(search: search, left: 0) { _ in }
            Button {} label: { Label("Cancel", systemImage: "xmark") }.glassCircle()
        }
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
