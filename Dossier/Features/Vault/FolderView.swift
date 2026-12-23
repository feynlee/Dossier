import SwiftData
import SwiftUI

/// A category's folder in the stack. A tap opens it right where it lies: it goes to the top of the screen, its front
/// falls away with the folders that lie on it, and its papers come out.
struct FolderInStack: View {
    let folder: VaultFolder
    /// The documents that a search found, listed on the folder.
    let lines: [VaultPaper]
    /// How far its front falls when it opens.
    let fall: CGFloat
    /// Where it lies in the stack.
    let restY: CGFloat
    let place: Place
    let role: Placed.Role
    let isOpen: Bool
    /// Another folder or a card is open.
    let isAside: Bool
    /// It leaves this much later than the one you tapped.
    let delay: Double
    /// Its place among the folders.
    let index: Int
    let drag: StackDrag
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions

    /// A dragged paper is over it.
    @State private var isTargeted = false

    private var front: VaultStage.Front { .folder(folder.category) }

    var body: some View {
        let style = CategoryStyle.of(folder.category)
        let isMade = stage.fronts.contains(front)
        let closed = max(metrics.flapHeight, metrics.pitch + FolderStack.height(ofLines: lines.count, metrics) + 40)
        let height = isOpen ? metrics.openFolderHeight(withPage: stage.page != nil) : closed
        ZStack(alignment: .topLeading) {
            if isMade {
                FolderShape(height: height).fill(style.soft)
                FolderInside(folder: folder, isOpen: isOpen, style: style, metrics: metrics, stage: stage, actions: actions)
                    .clipShape(FolderOpening(height: height, lift: isOpen ? FolderOpening.openLift : FolderOpening.closedLift))
                    .modifier(GoesBack(stage: stage))
            } else {
                PaperEdges(count: folder.count, metrics: metrics)
            }
            FolderFront(
                folder: folder, lines: lines, height: closed, fall: FrontFall(fallen: fall, rest: restY - place.y, isOpen: isOpen, stage: stage),
                isOpen: isOpen, isTargeted: isTargeted, index: index, drag: drag,
                style: style, metrics: metrics, stage: stage, actions: actions
            )
            if isMade {
                FolderBar(category: folder.category, isOpen: isOpen, metrics: metrics, stage: stage, actions: actions)
                    .modifier(GoesBack(stage: stage))
            }
        }
        .frame(width: metrics.folderWidth, height: height, alignment: .topLeading)
        .modifier(Dragged(isDragged: drag.item == folder.category, drag: drag))
        .modifier(Placed(place: place, role: role, stage: stage, isMoved: stage.isOpen))
        .moves(with: stage.front) { $0.delay(stage.isOpen ? delay : 0) }
        .dropDestination(for: String.self) { items, _ in
            guard !isOpen, !isAside else { return false }
            let hashes = VaultPaper.hashes(inPayload: items)
            guard !hashes.isEmpty else { return false }
            actions.drop(hashes, on: folder.category)
            return true
        } isTargeted: { isTargeted = $0 && !isOpen && !isAside }
        // Also the folders in which a search found nothing: they are still there, but nobody sees them.
        .accessibilityHidden(while: isAside || place.opacity == 0)
    }
}

/// VoiceOver's gesture to go back, for everything in this part of an open folder. The front of the folder has its own:
/// in one container with the papers, it would be found in their place, because it lies over them.
private struct GoesBack: ViewModifier {
    let stage: VaultStage

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape) { stage.back() }
    }
}

// MARK: The closed folder

/// The front of a folder: its name, how many papers are in it and when the next one ends. While you search, also the
/// documents that were found in it.
private struct FolderFront: View {
    let folder: VaultFolder
    let lines: [VaultPaper]
    let height: CGFloat
    let fall: FrontFall
    let isOpen: Bool
    let isTargeted: Bool
    let index: Int
    let drag: StackDrag
    let style: CategoryStyle
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions

    /// The height of its name.
    @ScaledMetric(relativeTo: .headline) private var nameHeight: CGFloat = 22
    @Environment(\.dynamicTypeSize) private var typeSize

    /// An open folder has a button on each side, so the name and the number go this far towards each other.
    private static let shift: CGFloat = 46
    /// With very large text only the name is there, and it ends 6 points before the More button.
    private static let roomAfterLargeName: CGFloat = shift + VaultMetrics.folderButtonX + 44 + 6 - 16

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button { stage.open(.folder(folder.category)) } label: {
                ZStack(alignment: .topLeading) {
                    flap.modifier(fall)
                    label
                }
            }
            .buttonStyle(FolderButton())
            .gesture(HoldAndDrag { drag.drag(folder.category, by: $0) } onEnded: { drag.end() })
            .allowsHitTesting(!isOpen)
            .contentShape(.accessibility, spokenArea)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(isOpen ? .isHeader : [])
            .accessibilityRemoveTraits(isOpen ? .isButton : [])
            .accessibilityHint(isOpen ? "" : "Opens the folder. Touch and hold, then drag, to move it.")
            .accessibilityActions {
                if !isOpen, drag.canMove(index, by: -1) {
                    Button("Move up") { drag.move(index, by: -1) }
                }
                if !isOpen, drag.canMove(index, by: 1) {
                    Button("Move down") { drag.move(index, by: 1) }
                }
            }
            .accessibilityAction(.escape) { stage.back() }
            .accessibilityIdentifier("category \(folder.category)")
            if !lines.isEmpty {
                FoundLines(papers: lines, metrics: metrics) { paper in
                    actions.open(paper, in: folder.category, stage: stage)
                }
                .padding(.top, metrics.pitch)
                .modifier(fall)
                .allowsHitTesting(!isOpen)
                .accessibilityHidden(while: isOpen)
            }
        }
    }

    private var flap: some View {
        ZStack(alignment: .topLeading) {
            FolderShape(height: height).fill(style.flap.shadow(.drop(color: .black.opacity(0.22), radius: 2.5, y: -1)))
            FolderEdge().stroke(.white.opacity(0.34), lineWidth: 1)
            if isTargeted {
                FolderShape(height: height).fill(.white.opacity(0.18))
            }
        }
        .frame(width: metrics.folderWidth, height: height)
        .animation(.easeOut(duration: 0.15), value: isTargeted)
    }

    private var label: some View {
        let isLarge = typeSize.isAccessibilitySize, hasPill = isTargeted || folder.ends != nil
        return HStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: style.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 22)
                // A long name has the size that fits in the open folder, also in the closed one: it only moves.
                Text(folder.category).font(.headline).lineLimit(1).minimumScaleFactor(isLarge ? 0.5 : 0.8)
            }
            .modifier(NameColor(isOpen: isOpen, style: style))
            // Next to the Back button of the open folder.
            .offset(x: isOpen ? Self.shift : 0)
            Spacer(minLength: isLarge ? 0 : hasPill ? 8 : 2 * Self.shift + 8)
            HStack(spacing: 10) {
                if isTargeted {
                    Pill("Move here", symbol: "arrow.down", color: style.flap)
                } else if let ends = folder.ends {
                    Pill("Ends \(ends)", symbol: "clock", color: Pill.warning)
                        .opacity(isOpen ? 0 : 1)
                }
                Text("\(folder.count)")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(folder.count)))
                    .modifier(NameColor(isOpen: isOpen, style: style))
                    // Left of the More button. There is no room for it next to a very large name.
                    .offset(x: isOpen ? -Self.shift : 0)
                    .opacity(isOpen && isLarge ? 0 : 1)
            }
            .padding(.leading, hasPill ? 0 : 10)
            .frame(minWidth: isLarge ? Self.roomAfterLargeName : nil, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.top, VaultMetrics.nameY)
        .offset(y: isOpen ? VaultMetrics.openNameY(height: nameHeight) : 0)
        .frame(width: metrics.folderWidth, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Only the part with its name: the next folder lies on the rest. In an open folder, the papers are below it, and a
    /// button on each side.
    private var spokenArea: some Shape {
        let side: CGFloat = isOpen ? VaultMetrics.folderButtonX + 44 + 4 : 0
        return Rectangle().size(width: metrics.folderWidth - 2 * side, height: isOpen ? metrics.folderBar : metrics.pitch).offset(x: side)
    }

    private var spoken: String {
        [folder.category, folder.count == 1 ? "1 document" : "\(folder.count) documents", folder.ends.map { "the next one ends \($0)" }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// The front of a folder falls away when the folder opens, with all that's on it but the name. It comes back up when
/// the folder closes. While you pull the folder down, it's already on its way.
private struct FrontFall: ViewModifier {
    /// How far it falls.
    let fallen: CGFloat
    /// Where the folder lies in the stack, down from where it's open.
    let rest: CGFloat
    let isOpen: Bool
    let stage: VaultStage

    func body(content: Content) -> some View {
        let now = now
        content
            .offset(x: now.x, y: now.y)
            // It falls with the next folder. Before that one, it would come out below the last folder.
            .moves(with: isOpen) { $0.delay(isOpen ? VaultStack.delay : 0) }
    }

    private var now: CGPoint {
        guard isOpen else { return .zero }
        guard stage.closesAll, let pull = stage.pull else { return CGPoint(x: 0, y: fallen) }
        return pull.front(fallen: fallen, rest: rest)
    }
}

/// The name of a folder is white on the colored front, and has the color of the folder when it's open.
private struct NameColor: ViewModifier {
    let isOpen: Bool
    let style: CategoryStyle

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isOpen ? style.tint : .white)
            .moves(with: isOpen) { _ in FolderStrip.nameTurn(isOpen) }
    }
}

/// A small white label on the colored front of a folder.
private struct Pill: View {
    static let warning = Color(light: 0xA84B00, dark: 0xA84B00)

    let text: String
    let symbol: String
    let color: Color

    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ text: String, symbol: String, color: Color) {
        self.text = text
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small)
            // Very large words would push the folder's name away. VoiceOver says them with the name.
            if !typeSize.isAccessibilitySize { Text(text).lineLimit(1) }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(color)
        .padding(.leading, 7)
        .padding(.trailing, 9)
        .frame(minHeight: 24)
        .background(.white, in: Capsule())
        .fixedSize()
        .transition(.opacity)
    }
}

/// A tap opens the folder. The button styles of the system keep the touch, and then a hold couldn't lift the folder.
private struct FolderButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .onTapGesture { configuration.trigger() }
    }
}

/// The documents that a search found in a folder. A tap goes straight to the document.
private struct FoundLines: View {
    let papers: [VaultPaper]
    let metrics: VaultMetrics
    let onOpen: (VaultPaper) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Like the folder's own symbol, it keeps its size with large text. The text needs the room.
    private static let symbolFont = Font.system(size: 13, weight: .semibold)

    var body: some View {
        VStack(spacing: 0) {
            ForEach(papers) { paper in
                Button { onOpen(paper) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: paper.kind.symbol).font(Self.symbolFont).frame(width: 22)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(paper.title).font(.subheadline.weight(.semibold))
                            Text(paper.subtitle).font(.footnote).opacity(0.85)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(Self.symbolFont).opacity(0.7)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: FolderStack.lineHeight(metrics))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.22)).frame(height: 0.5).padding(.leading, 47) }
                .accessibilityIdentifier("document \(paper.name)")
            }
        }
        .frame(width: metrics.folderWidth)
    }
}

// MARK: The open folder

/// The buttons in the top corners of an open folder: back, and what you can do with the folder. On the page of one of
/// its papers, that page's own menu takes the place of the second one.
private struct FolderBar: View {
    let category: String
    let isOpen: Bool
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions

    var body: some View {
        let hasMenu = isOpen && stage.page == nil
        HStack {
            BackButton { stage.back() }
            Spacer()
            Menu {
                Button("Edit Category", systemImage: "slider.horizontal.3") { actions.editCategory(category) }
                Button("Select Documents", systemImage: "checkmark.circle") { stage.close { actions.select(in: category) } }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .glassCircle()
            .opacity(hasMenu ? 1 : 0)
            .allowsHitTesting(hasMenu)
            .moves(with: hasMenu) { _ in .easeOut(duration: hasMenu ? 0.25 : 0.12) }
            .accessibilityIdentifier("folder menu")
            .accessibilityHidden(!hasMenu)
        }
        .padding(.horizontal, VaultMetrics.folderButtonX)
        .padding(.top, VaultMetrics.folderButtonY)
        .frame(width: metrics.folderWidth)
        .modifier(BarFade(isOpen: isOpen, stage: stage))
    }

    /// The buttons come once the folder is nearly there, and go first when it closes.
    private struct BarFade: ViewModifier {
        let isOpen: Bool
        let stage: VaultStage

        func body(content: Content) -> some View {
            // A pull on a page goes back to the folder, which has the same buttons.
            let pull = isOpen && stage.closesAll ? stage.pull?.amount(.facts) ?? 0 : 0
            content
                .scaleEffect(isOpen ? 1 : 0.7)
                .opacity(isOpen ? 1 - pull : 0)
                .moves(with: isOpen) { _ in isOpen ? .spring(duration: 0.4, bounce: 0.2).delay(0.1) : .easeOut(duration: 0.14) }
        }
    }
}

/// The papers of an open folder, and the page of the one you opened. The first frame draws the papers as they stick
/// out of the closed folder.
private struct FolderInside: View {
    let folder: VaultFolder
    let isOpen: Bool
    let style: CategoryStyle
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions

    @State private var scroll = ScrollSpot()
    /// The shapes of the pages that weren't known when the folder opened.
    @State private var aspects: [String: CGFloat] = [:]
    /// Which part of a long folder is on screen, in steps of `step` points.
    @State private var part = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    nonisolated private static let step: CGFloat = 300
    /// A folder with more papers than this only makes the ones near the screen.
    private static let mostAtOnce = 24

    var body: some View {
        let grid = PaperGrid(
            folder.parts.map { PaperGrid.Group(title: $0.name.isEmpty ? nil : $0.name, aspects: $0.papers.map(aspect)) },
            metrics: metrics, columns: typeSize.isAccessibilitySize ? 1 : 2
        )
        let height = metrics.openFolderHeight(withPage: false)
        // The start of a pull works out the places again: the papers can be scrolled by now.
        let _ = stage.isPulling
        ZStack(alignment: .topLeading) {
            ScrollView {
                ZStack(alignment: .topLeading) {
                    ForEach(grid.headings, id: \.y) { heading in
                        Text(heading.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.leading, PaperGrid.margin + 4)
                            .padding(.top, 6)
                            .modifier(CaptionFade(isShown: isOpen && stage.page == nil, stage: stage))
                            .offset(y: heading.y)
                    }
                    ForEach(papers(in: grid), id: \.paper.id) { item in
                        PaperInFolder(
                            paper: item.paper, index: item.index, count: folder.count, frame: grid.frames[item.index], category: folder.category,
                            aspect: aspect(item.paper), isFolderOpen: isOpen, scrolled: scroll.y, metrics: metrics, stage: stage, actions: actions
                        )
                    }
                }
                .frame(width: metrics.folderWidth, height: max(grid.height, height), alignment: .topLeading)
            }
            .environment(\.isScrollEnabled, isOpen && stage.page == nil)
            .scrollIndicators(.hidden)
            .tracksScroll(scroll)
            .onScrollGeometryChange(for: Int.self) { Int(($0.contentOffset.y / Self.step).rounded()) } action: { _, new in
                if folder.count > Self.mostAtOnce { part = new }
            }
            FolderStrip(style: style, isOpen: isOpen, metrics: metrics)
            ForEach(pages(in: grid), id: \.paper.id) { item in
                DocumentDetailView(document: item.document, focus: stage.focus(of: item.paper.id), flight: .paper(PaperFlight(
                    paper: item.paper, category: folder.category, index: item.index, frame: grid.frames[item.index], aspect: aspect(item.paper),
                    folderScroll: scroll, metrics: metrics, stage: stage
                )))
                .modifier(PageLife(page: item.paper.id, stage: stage))
                .frame(width: metrics.folderWidth, height: metrics.openFolderHeight(withPage: true))
            }
        }
        .frame(width: metrics.folderWidth, height: height, alignment: .topLeading)
        .onAppear { stage.arrive() }
        .onChange(of: isOpen, initial: true) { if isOpen { stage.folderScroll = scroll } }
        .task(id: folder.papers.map(\.hash)) { await learnShapes() }
    }

    private struct Item {
        let index: Int
        let paper: VaultPaper
    }

    private struct PageItem {
        let index: Int
        let paper: VaultPaper
        let document: SourceDocument
    }

    /// The papers to draw: all of them, or in a long folder the ones near the screen and the ones that stick out.
    private func papers(in grid: PaperGrid) -> [Item] {
        let items = folder.papers.enumerated().map { Item(index: $0.offset, paper: $0.element) }
        guard folder.count > Self.mostAtOnce else { return items }
        let top = CGFloat(part - 2) * Self.step, bottom = CGFloat(part + 2) * Self.step + metrics.screen.height
        return items.filter { $0.index < 3 || (grid.frames[$0.index].maxY > top && grid.frames[$0.index].minY < bottom) }
    }

    /// The pages that are open, or on their way there or back.
    private func pages(in grid: PaperGrid) -> [PageItem] {
        stage.pages.compactMap { id in
            guard let index = folder.papers.firstIndex(where: { $0.id == id }), let document = actions.document(id) else { return nil }
            return PageItem(index: index, paper: folder.papers[index], document: document)
        }
    }

    private func aspect(_ paper: VaultPaper) -> CGFloat {
        aspects[paper.hash] ?? PagePictures.shared.aspect(of: paper.hash) ?? paper.kind.likelyAspect
    }

    /// The shape of a page is known once a picture of it was made. The papers then close up around it.
    private func learnShapes() async {
        let unknown = folder.papers.filter { PagePictures.shared.aspect(of: $0.hash) == nil && $0.bookmark != nil }
        guard !unknown.isEmpty else { return }
        for paper in unknown { aspects[paper.hash] = aspect(paper) }
        await PagePictures.shared.prepare(unknown.map(\.picture), .paper)
        withAnimation(.snappy) { aspects = [:] }
    }
}

/// Tells the stage when a page has its first frame. Only the open page can be used.
private struct PageLife: ViewModifier {
    let page: PersistentIdentifier
    let stage: VaultStage

    func body(content: Content) -> some View {
        content
            .onAppear { stage.arrive() }
            .allowsHitTesting(stage.page == page)
            .accessibilityHidden(while: stage.page != page)
    }
}

/// A paper in a folder: its first page, and its name below.
private struct PaperInFolder: View {
    let paper: VaultPaper
    let index: Int
    /// How many papers are in the folder.
    let count: Int
    /// Its page in the open folder.
    let frame: CGRect
    let category: String
    let aspect: CGFloat
    let isFolderOpen: Bool
    /// How far the papers are scrolled.
    let scrolled: CGFloat
    let metrics: VaultMetrics
    let stage: VaultStage
    let actions: VaultActions

    var body: some View {
        // The page of a paper has its own copy of it, which flies. Its place here stays empty meanwhile.
        let isAway = stage.pages.contains(paper.id), isBehind = stage.page != nil
        let open = Place(x: frame.minX, y: frame.minY), closed = PaperGrid.closed(index, width: frame.width, metrics: metrics).moved(y: scrolled)
        let place = (isFolderOpen ? open : closed).showing(!isBehind)
        Button { actions.open(paper, in: category, stage: stage) } label: {
            PaperPicture(
                source: paper.picture, size: .paper, symbol: paper.kind.symbol, showsNumber: paper.showsNumber,
                cornerRadius: PaperGrid.cornerRadius(aspect: aspect, width: frame.width)
            )
        }
        .buttonStyle(PressedPaper())
        .overlay { PaperCover(isIn: !isFolderOpen, scale: closed.scale) }
        .overlay(alignment: .topTrailing) {
            if let badge = paper.badge.onPaper {
                BadgeDisc(badge: badge, size: 20)
                    .offset(x: 6, y: -6)
                    .opacity(isFolderOpen ? 1 : 0)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .accessibilityLabel([paper.title, paper.subtitle, paper.badge == .review ? "needs a look" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("document \(paper.name)")
        .draggable(paper.hash) { dragged }
        .contextMenu { menu }
        .opacity(isAway ? 0 : 1)
        .animation(nil, value: isAway)
        .overlay { if isAway, !isBehind { EmptyPlace { actions.open(paper, in: category, stage: stage) } } }
        .modifier(Placed(place: place, role: role(open: open, closed: closed), stage: stage, isMoved: isFolderOpen))
        .moves(with: isFolderOpen) { _ in .spring(duration: 0.46, bounce: 0.14).delay(isFolderOpen ? 0.03 + 0.022 * Double(min(index, 12)) : 0) }
        .allowsHitTesting(isFolderOpen && !isBehind)
        // The first one lies on top. The names lie under all the papers, so a paper on its way has no name on it.
        .zIndex(Double(count - index))

        Caption(paper: paper)
            .frame(width: frame.width, alignment: .topLeading)
            .modifier(CaptionFade(isShown: isFolderOpen && !isBehind, stage: stage))
            .offset(x: frame.minX, y: frame.maxY + PaperGrid.captionGap)
            .accessibilityHidden(true)
    }

    private func role(open: Place, closed: Place) -> Placed.Role {
        guard isFolderOpen else { return .still }
        // A pull on a page brings the papers back, and one on the folder puts them in.
        return .around(next: stage.closesAll ? closed : open)
    }

    private var dragged: some View {
        PaperPicture(source: paper.picture, size: .paper, symbol: paper.kind.symbol, showsNumber: paper.showsNumber)
            .frame(width: frame.width * 0.7, height: frame.height * 0.7)
    }

    @ViewBuilder private var menu: some View {
        Button("Move to…", systemImage: "folder") { actions.move([paper.hash]) }
        Button("Add to Key Documents", systemImage: "rectangle.stack.badge.plus") { KeyDocuments.update { $0.add(paper.hash) } }
        Button("Read again", systemImage: "arrow.clockwise") { actions.reread(paper.id) }
        Divider()
        Button("Remove from Vault", systemImage: "trash", role: .destructive) { actions.remove(paper.id) }
    }
}

private struct Caption: View {
    let paper: VaultPaper

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(paper.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            Text(paper.subtitle)
                .font(paper.tone == .plain ? .footnote : .footnote.weight(.semibold))
                .foregroundStyle(paper.tone.color)
                // "Mei · Until 30 Sep 2026" is a little too wide for some papers.
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.7 : 0.85)
        }
        .lineLimit(1)
    }
}

/// The names come once the papers are nearly in their places, and go first.
private struct CaptionFade: ViewModifier {
    let isShown: Bool
    let stage: VaultStage

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 - (stage.pull?.amount(.caption) ?? 0) : back)
            .offset(y: isShown ? 0 : -8)
            .moves(with: isShown) { _ in isShown ? .easeOut(duration: 0.3).delay(0.16) : .easeOut(duration: 0.14) }
    }

    /// While you pull a page, the names around it come back.
    private var back: CGFloat {
        guard !stage.closesAll, let pull = stage.pull else { return 0 }
        return pull.amount(.caption)
    }
}

private extension TileBadge {
    /// What a paper says on its corner: only what needs you, or what is going on.
    var onPaper: TileBadge? {
        switch self {
        case .review, .expiring, .reading: self
        case .verified, .expired, .renewed: nil
        }
    }
}
