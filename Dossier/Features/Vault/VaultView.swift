import AppIntents
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Home: every document you added, on shelves, with your Key documents on top.
///
/// This view is the only one that reads the documents. It makes a `VaultLibrary` from them, and the views below
/// draw that. So a change to a document is worked out once, and what you type, drag or scroll never is.
struct VaultView: View {
    @Query(sort: \SourceDocument.ingestedAt, order: .reverse) private var documents: [SourceDocument]
    /// Key documents you pinned, took out or reordered (`KeyDocuments` as JSON).
    @AppStorage(KeyDocuments.storageKey) private var keyDocumentsJSON = ""
    @AppStorage(CategoryList.storageKey) private var categoriesJSON = ""
    @State private var maker = VaultLibraryMaker()

    var body: some View {
        let library = maker.library(of: documents, keys: keyDocumentsJSON, categories: categoriesJSON)
        VaultScreen(library: library, documents: documents)
            .environment(\.vaultLibrary, library)
    }
}

/// The Vault's screen: its navigation, search, selection, and the sheets and menus for documents.
private struct VaultScreen: View {
    let library: VaultLibrary
    /// The same documents, to open one or to act on it.
    let documents: [SourceDocument]

    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Environment(IncomingFiles.self) private var incoming
    @State private var actions = VaultActions()
    @State private var searchText = ""
    /// Set by the search button, or by pulling the Vault down past its top, which opens search.
    @State private var isSearchPresented = false
    /// The search field has the keyboard: set with isSearchPresented when you pull down.
    @FocusState private var isSearchFocused: Bool
    /// Shared by the deck and the card brought forward, so a card flies between them.
    @Namespace private var walletSpace
    @State private var isPickingFiles = false
    /// A folder dropped on the Vault, to choose files from.
    @State private var pickedFolder: URL?
    @State private var isScanning = false
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<PersistentIdentifier>()
    /// What's open on top of the Vault, kept here so Back always returns one screen.
    @State private var path: [VaultRoute] = []

    private var isSelecting: Bool { editMode.isEditing }

    /// What the search finds. Nil when nothing is typed: then every document shows.
    private var found: Set<PersistentIdentifier>? {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return nil }
        return Set(documents.filter { $0.matches(query) }.map(\.persistentModelID))
    }

    /// The Vault as a wallet and shelves: nothing typed, not selecting, and some documents sorted.
    private var showsLibrary: Bool { searchText.isEmpty && !isSelecting && !library.shelves.isEmpty }

    var body: some View {
        let found = found
        NavigationStack(path: $path) {
            Group {
                if showsLibrary {
                    // Wallet first, then Siri's tip and anything that needs you, then the shelves. A scroll view,
                    // not a list: the cards fly out of it when one comes forward, and you can drag them to reorder.
                    VaultShelves(library: library, actions: actions, namespace: walletSpace)
                } else {
                    VaultList(
                        library: library, found: found, isSearching: !searchText.isEmpty, isSelecting: isSelecting, actions: actions,
                        selection: $selection, isPickingFiles: $isPickingFiles, isScanning: $isScanning
                    )
                    .environment(\.editMode, $editMode)
                }
            }
            // Pull to search: dragging the Vault well past its top opens the search field.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < -70
            } action: { _, isPulled in
                if isPulled, !isSelecting, !library.isEmpty, !isSearchPresented {
                    isSearchPresented = true
                    isSearchFocused = true
                }
            }
            .navigationTitle(isSelecting ? selectionTitle : "Vault")
            .navigationBarTitleDisplayMode(.inline)
            // Every link in the Vault pushes a value, so the stack stays in step: a link that pushes a view
            // directly can't sit under a link that pushes a value.
            .navigationDestination(for: VaultRoute.self) { route in
                switch route {
                case .folder(let folder): LibraryFolderView(folder: folder)
                case .category(let category): LibraryCategoryView(route: category)
                case .document(let id): destination(id)
                case .field(let id, let fact): destination(id, focus: fact)
                }
            }
            // Hidden above the wallet until you tap Search or pull the Vault down.
            .searchable(text: $searchText, isPresented: $isSearchPresented, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search documents and facts")
            .searchFocused($isSearchFocused)
            .searchSuggestions {
                if searchText.isEmpty {
                    ForEach(library.suggestions, id: \.self) { name in
                        Label(name, systemImage: "folder").searchCompletion(name)
                    }
                }
            }
            .toolbar {
                if isSelecting {
                    ToolbarItem(placement: .topBarLeading) {
                        let shown = library.shown(found)
                        Button(selection.count == shown.count ? "Deselect All" : "Select All") {
                            selection = selection.count == shown.count ? [] : Set(shown)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { endSelecting() }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        ReadSelectedButton(selected: selected) { endSelecting() }
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        RemoveSelectedButton(selected: selected) { endSelecting() }
                    }
                } else {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Menu {
                            AddDocumentsMenuItems(isPickingFiles: $isPickingFiles, isScanning: $isScanning)
                        } label: {
                            Label("Add Documents", systemImage: "plus")
                        }
                    }
                    if !library.isEmpty {
                        ToolbarItem(placement: .topBarTrailing) {
                            VaultMoreMenu(documents: documents) { withAnimation { editMode = .active } }
                        }
                    }
                }
            }
            .toolbar(isSelecting || actions.focused != nil ? .hidden : .automatic, for: .tabBar)
            .addDocuments(choosingFiles: $isPickingFiles, folder: $pickedFolder)
            .onDrop(of: [.item], isTargeted: nil) { providers in
                Task { await receive(providers) }
                return true
            }
            .fullScreenCover(isPresented: $isScanning) { DocumentScanner() }
            .sheet(item: $actions.moving) { request in
                MoveDocumentSheet(documents: request.documents, category: request.category)
            }
            .removeDocuments($actions.removing) { endSelecting() }
            .onChange(of: library.count) { _, count in
                if count == 0 { endSelecting() }
            }
        }
        // A tapped card comes forward over the whole Vault, its title bar too, like a card in Apple Wallet.
        .overlay {
            let card = showsLibrary ? focusedCard : nil
            WalletFocusView(
                focused: card, document: card.flatMap { document($0.id) }, namespace: walletSpace,
                onClose: { then in actions.putCardsBack(then: then) },
                onOpen: { path.append(.document($0.id)) }
            )
            .ignoresSafeArea(edges: .bottom)
        }
        .onChange(of: documents, initial: true) {
            actions.update(documents, importer: importer, context: modelContext)
        }
    }

    // MARK: Documents

    private func document(_ id: PersistentIdentifier) -> SourceDocument? {
        documents.first { $0.persistentModelID == id }
    }

    @ViewBuilder private func destination(_ id: PersistentIdentifier, focus: PersistentIdentifier? = nil) -> some View {
        if let document = document(id) {
            DocumentDetailView(document: document, focus: focus)
        } else {
            ContentUnavailableView("Document removed", systemImage: "doc")
        }
    }

    /// The card brought forward, with what its document shows now.
    private var focusedCard: VaultCard? {
        actions.focused.map { focused in library.cards.first { $0.id == focused.id } ?? focused }
    }

    /// Files dropped on the Vault are added where they are; a folder opens so you can choose files in it.
    /// Copies (from Mail, say) are handled like files shared to Dossier.
    private func receive(_ providers: [NSItemProvider]) async {
        var files: [URL] = []
        for provider in providers {
            switch await DroppedItem.load(provider) {
            case .file(let url): files.append(url)
            case .folder(let url): pickedFolder = url
            case .copy(let url): incoming.receive(url)
            case nil: break
            }
        }
        if !files.isEmpty { importer.add(files, context: modelContext, preferPrivateCloud: Settings.usesPrivateCloud) }
    }

    // MARK: Selecting

    private var selected: [SourceDocument] {
        documents.filter { selection.contains($0.persistentModelID) }
    }

    private var selectionTitle: String {
        selection.isEmpty ? "Select documents" : selection.count == 1 ? "1 selected" : "\(selection.count) selected"
    }

    private func endSelecting() {
        withAnimation {
            editMode = .inactive
            selection = []
        }
    }
}

// MARK: Actions on several documents

/// Actions on documents as a group. One-document actions are on the row (swipe, or touch and hold) and on
/// the document's page.
private struct VaultMoreMenu: View {
    let documents: [SourceDocument]
    let onSelect: () -> Void

    @Environment(ImportCoordinator.self) private var importer
    @State private var rereading: [SourceDocument] = []
    @State private var removing: [SourceDocument] = []

    var body: some View {
        Menu {
            Button("Select", systemImage: "checkmark.circle") { onSelect() }
            Button("Read All Again", systemImage: "arrow.clockwise") { rereading = documents }
                .disabled(importer.isRunning)
            Divider()
            Button("Remove All Documents", systemImage: "trash", role: .destructive) { removing = documents }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .rereadDocuments($rereading)
        .removeDocuments($removing)
    }
}

private struct ReadSelectedButton: View {
    let selected: [SourceDocument]
    let onRead: () -> Void

    @Environment(ImportCoordinator.self) private var importer
    @State private var rereading: [SourceDocument] = []

    var body: some View {
        Button("Read Again…", systemImage: "arrow.clockwise") { rereading = selected }
            .disabled(selected.isEmpty || importer.isRunning)
            .readAgainSheet($rereading, onReread: onRead)
    }
}

private struct RemoveSelectedButton: View {
    let selected: [SourceDocument]
    let onRemove: () -> Void

    @State private var removing: [SourceDocument] = []

    var body: some View {
        Button("Remove", systemImage: "trash", role: .destructive) { removing = selected }
            .tint(.red)
            .disabled(selected.isEmpty)
            .removeDocuments($removing, onRemove: onRemove)
    }
}

extension SourceDocument {
    /// Whether a search finds this document: its title, file, type, place in the library, or a fact you can
    /// read without Face ID. Numbers stay hidden, so their last digits don't match.
    func matches(_ query: String) -> Bool {
        let fields = [title, fileName, kind.displayName, libraryCategory, libraryFolder, libraryPerson].compactMap { $0 }
        if fields.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
        return facts.contains { fact in
            guard fact.status != .superseded, !fact.isSensitive else { return false }
            if fact.displayLabel.localizedCaseInsensitiveContains(query) { return true }
            return VaultReader.value(of: fact)?.localizedCaseInsensitiveContains(query) ?? false
        }
    }
}

/// Where a link in the Vault goes.
nonisolated enum VaultRoute: Hashable, Sendable {
    case folder(LibraryFolderRoute)
    /// A category's See all, from its shelf.
    case category(LibraryCategoryRoute)
    case document(PersistentIdentifier)
    /// A document opened on one of its fields.
    case field(document: PersistentIdentifier, fact: PersistentIdentifier)
}

/// One library folder, as a shelf of the Vault shows it.
nonisolated struct LibraryFolderRoute: Hashable, Sendable {
    var category: String
    var folder: String
}

/// One category's shelf, as the Vault shows it.
nonisolated struct LibraryCategoryRoute: Hashable, Sendable {
    var category: String
}
