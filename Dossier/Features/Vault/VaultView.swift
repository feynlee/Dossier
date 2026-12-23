import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The Vault: your Key documents as a deck of cards, and every document in the folder of its category.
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
        VaultScreen(library: maker.library(of: documents, keys: keyDocumentsJSON, categories: categoriesJSON), documents: documents)
    }
}

/// The Vault's screen: its navigation, selection, and the sheets and menus for documents.
private struct VaultScreen: View {
    let library: VaultLibrary
    /// The same documents, to open one or to act on it.
    let documents: [SourceDocument]

    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Environment(IncomingFiles.self) private var incoming
    @State private var actions = VaultActions()
    @State private var stage = VaultStage()
    @State private var search = VaultSearch()
    @State private var isPickingFiles = false
    /// A folder dropped on the Vault, to choose files from.
    @State private var pickedFolder: URL?
    @State private var isScanning = false
    @State private var selection = Set<PersistentIdentifier>()
    /// How much larger than usual text is, in percent.
    @ScaledMetric(relativeTo: .headline) private var text: CGFloat = 100
    @ScaledMetric(relativeTo: .subheadline) private var smallText: CGFloat = 100

    private var isSelecting: Bool { actions.selecting != nil }
    /// The cards and folders are on the screen, and not a list.
    private var isHome: Bool { !isSelecting && !library.folders.isEmpty }

    var body: some View {
        // The size of the screen is read around the navigation. Its bars come and go, and the Vault stays where it is.
        GeometryReader { geometry in
            NavigationStack(path: $actions.path) {
                vault(metrics(geometry))
                    .navigationTitle(isSelecting ? selectionTitle : "Vault")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { toolbar }
                    .modifier(VaultBars(stage: stage, search: search, isSelecting: isSelecting, isHome: isHome))
                    .navigationDestination(for: VaultRoute.self) { destination($0) }
                    .addDocuments(choosingFiles: $isPickingFiles, folder: $pickedFolder)
                    .onDrop(of: [.item], isTargeted: nil) { providers in
                        Task { await receive(providers) }
                        return true
                    }
                    .fullScreenCover(isPresented: $isScanning) { DocumentScanner() }
                    .sheet(item: $actions.moving) { request in
                        MoveDocumentSheet(documents: request.documents, category: request.category)
                    }
                    .removeDocuments($actions.removing)
            }
        }
        .onChange(of: documents, initial: true) {
            actions.update(documents, importer: importer, context: modelContext)
            search.update(documents)
        }
        // Not in the stack: that isn't there any more when the last folder goes.
        .onChange(of: library) { _, library in stage.follow(library) }
        .onChange(of: library.isEmpty) { _, isEmpty in
            if isEmpty { endSelecting() }
        }
    }

    private func metrics(_ geometry: GeometryProxy) -> VaultMetrics {
        let insets = geometry.safeAreaInsets
        return VaultMetrics(
            screen: CGSize(
                width: geometry.size.width + insets.leading + insets.trailing,
                height: geometry.size.height + insets.top + insets.bottom
            ),
            // Held sideways, an iPhone has no status bar, and iOS puts the bar with the title a little lower than the top.
            top: max(insets.top, 24), text: min(max(text / 100, 1), 1.6), smallText: max(smallText / 100, 1)
        )
    }

    /// The cards and folders. A plain list while you select, and before anything is sorted.
    @ViewBuilder private func vault(_ metrics: VaultMetrics) -> some View {
        if isHome {
            VaultHome(library: library, search: search, metrics: metrics, stage: stage, actions: actions)
        } else {
            VaultList(library: library, actions: actions, selection: $selection, isPickingFiles: $isPickingFiles, isScanning: $isScanning)
        }
    }

    // MARK: Screens on top

    @ViewBuilder private func destination(_ route: VaultRoute) -> some View {
        switch route {
        case .document(let id): document(id)
        case .field(let id, let fact): document(id, focus: fact)
        case .editCategory(let name): CategoryDetailView(name: name)
        case .keyDocuments: KeyDocumentsSettingsView()
        }
    }

    @ViewBuilder private func document(_ id: PersistentIdentifier, focus: PersistentIdentifier? = nil) -> some View {
        if let document = documents.first(where: { $0.persistentModelID == id }) {
            DocumentDetailView(document: document, focus: focus)
        } else {
            ContentUnavailableView("Document removed", systemImage: "doc")
        }
    }

    // MARK: Bars

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let shown = library.rows(in: actions.selecting).map(\.id)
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
                Button("Move…", systemImage: "folder") {
                    actions.move(selected.map(\.contentHash))
                    endSelecting()
                }
                .disabled(!selected.contains { $0.placement != nil })
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                RemoveSelectedButton(selected: selected) { endSelecting() }
            }
        } else {
            if !library.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    VaultMoreMenu(documents: documents, actions: actions, search: library.folders.isEmpty ? nil : search)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    AddDocumentsMenuItems(isPickingFiles: $isPickingFiles, isScanning: $isScanning)
                } label: {
                    Label("Add Documents", systemImage: "plus")
                }
            }
        }
    }

    // MARK: Adding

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
        actions.endSelecting()
        selection = []
    }
}

/// The Vault's bars make room for what is open, and the title for the search field. Under the title is what Dossier
/// reads now. A modifier, so that this doesn't draw the Vault again.
///
/// The bars leave at once, and come back when the stack lies still again. iOS needs a moment to bring them back, and a
/// folder on its way would stop for that.
private struct VaultBars: ViewModifier {
    let stage: VaultStage
    let search: VaultSearch
    let isSelecting: Bool
    /// A list has no Back button of its own, so the bars stay.
    let isHome: Bool

    /// Something took their place, or is still leaving it.
    @State private var areAway = false
    @Environment(ImportCoordinator.self) private var importer

    func body(content: Content) -> some View {
        let needsRoom = isHome && (stage.isOpen || search.isOpen), isHidden = needsRoom || areAway
        content
            .navigationSubtitle(isSelecting ? "" : reading)
            .toolbar(isHidden ? .hidden : .automatic, for: .navigationBar)
            // It would show through the keyboard.
            .toolbar(isHidden || isSelecting ? .hidden : .automatic, for: .tabBar)
            .task(id: needsRoom) {
                if needsRoom {
                    areAway = true
                } else if areAway {
                    try? await Task.sleep(for: VaultStage.untilStill)
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { areAway = false } }
                }
            }
    }

    private var reading: String {
        guard let current = importer.current else { return "" }
        return current.remaining == 0 ? "Reading \(current.name)" : "Reading \(current.name), \(current.remaining) more"
    }
}

// MARK: Actions on several documents

/// What you can do with the Vault, and with all documents together. One-document actions are on the paper (touch and
/// hold) and on the document's page.
private struct VaultMoreMenu: View {
    let documents: [SourceDocument]
    let actions: VaultActions
    /// Nil before anything is sorted: there is little to search then.
    let search: VaultSearch?

    @Environment(ImportCoordinator.self) private var importer
    @State private var rereading: [SourceDocument] = []
    @State private var removing: [SourceDocument] = []

    var body: some View {
        Menu {
            if let search {
                Button("Search", systemImage: "magnifyingglass") { search.open() }
            }
            Button("Select", systemImage: "checkmark.circle") { actions.select() }
            Button("Edit Key Documents", systemImage: "rectangle.stack") { actions.path.append(.keyDocuments) }
                .accessibilityIdentifier("edit key documents")
            Divider()
            Button("Read All Again", systemImage: "arrow.clockwise") { rereading = documents }
                .disabled(importer.isRunning)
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
