import SwiftUI

/// The Vault laid out like a wallet and shelves, with everyone's documents together: Key documents as a
/// deck of cards, then a shelf per category. A tile with one document opens it; a tile with several
/// opens the folder, and See all opens the whole category.
struct VaultShelves: View {
    let library: VaultLibrary
    let actions: VaultActions

    /// The first shelves fill the screen. The others come right after it shows, so the Vault opens at once.
    @State private var showsEveryShelf = false
    private static let firstShelves = 4

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                KeyDocumentsDeck(cards: library.cards, actions: actions)

                SiriTipSection(hasReadDocuments: library.hasReadDocuments)

                AttentionSection(notices: library.notices, actions: actions)

                UnplacedDocuments(rows: library.unplaced, actions: actions)

                // Key documents stay on their shelves too, so each category shows everything in it.
                ForEach(showsEveryShelf ? library.shelves : Array(library.shelves.prefix(Self.firstShelves))) { shelf in
                    CategoryShelf(shelf: shelf, actions: actions)
                }

                ImportStatusSection()
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
            .environment(\.vaultGroupsInScroll, true)
        }
        .background(Color(.systemGroupedBackground))
        // Pulling down opens search with the keyboard up; the end of that same pull mustn't put it away again.
        .scrollDismissesKeyboard(.never)
        .accessibilityIdentifier("vault")
        .task {
            try? await Task.sleep(for: .milliseconds(50))
            showsEveryShelf = true
        }
    }
}

/// The Key documents, with their title and Edit. Only this part is drawn again when a card comes forward.
private struct KeyDocumentsDeck: View {
    let cards: [VaultCard]
    let actions: VaultActions

    var body: some View {
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Key documents").font(.title3.bold())
                    Spacer()
                    NavigationLink("Edit") { KeyDocumentsSettingsView() }
                        .font(.subheadline)
                        .foregroundStyle(Color.dsTint)
                        .accessibilityIdentifier("edit key documents")
                }
                .padding(.horizontal, 20)
                WalletDeck(
                    cards: cards, lifted: actions.lifted?.hash, isForward: actions.isForward,
                    onSelect: { actions.bringForward($0) },
                    onReorder: { hashes in KeyDocuments.update { $0.reorder(hashes) } }
                )
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { actions.deckFrame = $0 }
                .padding(.horizontal, 16)
            }
        }
    }
}

/// Files you just added come first, so you see them arrive and get read; each moves to its shelf once it's read.
private struct UnplacedDocuments: View {
    let rows: [VaultRow]
    let actions: VaultActions

    var body: some View {
        if !rows.isEmpty {
            VaultGroup {
                ForEach(rows) { row in
                    NavigationLink(value: VaultRoute.document(row.id)) {
                        HStack {
                            DocumentRow(row: row)
                            Spacer(minLength: 8)
                            VaultChevron()
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("document \(row.name)")
                    .contextMenu {
                        Button("Read again", systemImage: "arrow.clockwise") { actions.reread(row.id) }
                        Button("Remove from Vault", systemImage: "trash", role: .destructive) { actions.remove(row.id) }
                    }
                }
            } header: {
                Text("Not sorted yet")
            } footer: {
                Text("Dossier sorts documents onto shelves once it has read them.")
            }
        }
    }
}

// MARK: Shelves

/// One category as a shelf: its name, See all, and its folders as tiles that scroll sideways.
struct CategoryShelf: View {
    let shelf: VaultShelf
    let actions: VaultActions

    /// True while a dragged tile is over this shelf.
    @State private var isTargeted = false

    var body: some View {
        let style = CategoryStyle.of(shelf.category)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(shelf.category)
                    .font(.title3.bold())
                    .foregroundStyle(isTargeted ? style.tint : .primary)
                Spacer()
                if isTargeted {
                    Text("Drop to move here").font(.subheadline.weight(.semibold)).foregroundStyle(style.tint)
                } else {
                    NavigationLink(value: VaultRoute.category(LibraryCategoryRoute(category: shelf.category))) {
                        Text("See all").font(.subheadline)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.dsTint)
                    .accessibilityIdentifier("category \(shelf.category)")
                }
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(shelf.folders) { folder in
                        FolderTile(category: shelf.category, folder: folder, style: style, actions: actions)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, 6)
        // Touch and hold a tile, then drag it onto another shelf: the shelf lights up, and the drop opens Move.
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(style.soft)
                .strokeBorder(style.tint, lineWidth: 2)
                .padding(.horizontal, 8)
                .opacity(isTargeted ? 1 : 0)
        }
        .dropDestination(for: String.self) { items, _ in
            let hashes = VaultTile.hashes(inPayload: items)
            guard !hashes.isEmpty else { return false }
            actions.drop(hashes, on: shelf.category)
            return true
        } isTargeted: { isTargeted = $0 }
        .animation(.snappy, value: isTargeted)
    }
}

/// A folder on a shelf. With one document it opens the document; with several it opens the folder.
private struct FolderTile: View {
    let category: String
    let folder: VaultFolder
    let style: CategoryStyle
    let actions: VaultActions

    var body: some View {
        let tile = ShelfTile(title: folder.name, tile: folder.tile, style: style)
        if let document = folder.onlyDocument {
            NavigationLink(value: VaultRoute.document(document.id)) { tile }
                .buttonStyle(.plain)
                .accessibilityIdentifier("document \(document.name)")
                .draggable(folder.tile.dragPayload) { tile }
                .contextMenu {
                    Button("Move to…", systemImage: "folder") { actions.move(folder.tile.hashes) }
                    Button("Add to Key Documents", systemImage: "rectangle.stack.badge.plus") {
                        KeyDocuments.update { $0.add(document.hash) }
                    }
                    Button("Read again", systemImage: "arrow.clockwise") { actions.reread(document.id) }
                    Button("Remove from Vault", systemImage: "trash", role: .destructive) { actions.remove(document.id) }
                }
        } else {
            NavigationLink(value: VaultRoute.folder(LibraryFolderRoute(category: category, folder: folder.name))) { tile }
                .buttonStyle(.plain)
                .accessibilityIdentifier("folder \(folder.name)")
                .draggable(folder.tile.dragPayload) { tile }
                .contextMenu {
                    Button("Move to…", systemImage: "folder") { actions.move(folder.tile.hashes) }
                }
        }
    }
}

/// How a folder or document looks on a shelf.
struct ShelfTile: View {
    let title: String
    let tile: VaultTile
    let style: CategoryStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                BadgedTile(symbol: tile.symbol, badge: tile.badge, size: 34, tint: style.tint, soft: style.soft)
                Spacer()
                if let count = tile.count {
                    Text("\(count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(style.tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(style.soft))
                }
            }
            Spacer(minLength: 8)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.primary)
            Text(tile.subtitle)
                .font(.footnote)
                .lineLimit(1)
                // "Until 14 Mar 2029" is a little too wide for a tile.
                .minimumScaleFactor(0.85)
                .foregroundStyle(tile.badge == .expiring ? Color.dsWarning : .secondary)
        }
        .padding(12)
        .frame(width: 132, height: 120, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.dsSurface))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
