import AppIntents
import SwiftData
import SwiftUI

/// The Vault as one list: when searching, selecting, or before anything is sorted.
struct VaultList: View {
    let library: VaultLibrary
    /// What the search found. Nil without a search: every document shows.
    let found: Set<PersistentIdentifier>?
    let isSelecting: Bool
    let actions: VaultActions
    @Binding var selection: Set<PersistentIdentifier>
    @Binding var isPickingFiles: Bool
    @Binding var isScanning: Bool
    let answers: VaultAnswers
    let onOpen: (VaultRoute) -> Void

    private var isSearching: Bool { found != nil }

    var body: some View {
        // Rows are selectable only in Select mode. A list that can select treats a tap on a row as a
        // selection as well as the link's push, so a folder row (which has no selection tag) opened twice
        // and the stack got out of step with the path: Back then did nothing.
        List(selection: isSelecting ? $selection : nil) {
            if isSearching, !isSelecting { VaultAnswerSection(answers: answers, onOpen: onOpen) }

            // Rows above the documents stay put while documents are read, so a tap lands on the row you
            // aimed at: reading progress is shown at the end of the list.
            if !isSearching, !isSelecting {
                SiriTipSection(hasReadDocuments: library.hasReadDocuments)
                AttentionSection(notices: library.notices, actions: actions)
            }

            if library.isEmpty {
                Section {
                    EmptyVault(isPickingFiles: $isPickingFiles, isScanning: $isScanning)
                }
                .listRowBackground(Color.clear)
            } else {
                documents
            }

            if !isSelecting {
                ImportStatusSection()
            }
        }
    }

    /// Expired and renewed documents get their own section, below the current ones.
    @ViewBuilder private var documents: some View {
        let current = library.current.filter(isShown), ended = library.ended.filter(isShown)
        Section {
            if current.isEmpty, ended.isEmpty {
                Text("No matches.").foregroundStyle(.secondary)
            } else if current.isEmpty {
                Text("Every document here has expired or been renewed.").foregroundStyle(.secondary)
            }
            ForEach(current) { VaultListRow(row: $0, actions: actions).tag($0.id) }
        } header: {
            Text("Documents")
        } footer: {
            if isSelecting {
                Text("Removing a document deletes what Dossier read from it. The file stays where it is, so you can add it again.")
            } else if library.toCheck > 0, !isSearching {
                Text(library.toCheck == 1
                    ? "1 document has fields to check. Open it to compare them with the file and confirm or correct them."
                    : "\(library.toCheck) documents have fields to check. Open one to compare them with the file and confirm or correct them.")
            }
        }

        if !ended.isEmpty {
            Section {
                ForEach(ended) { VaultListRow(row: $0, actions: actions).tag($0.id) }
            } header: {
                Text("Expired and renewed")
            } footer: {
                Text("Kept for your records. They still count for your timeline, like past addresses and trips.")
            }
        }
    }

    private func isShown(_ row: VaultRow) -> Bool { found?.contains(row.id) ?? true }
}

/// A document in the list: a tap opens it, and a swipe or a long press reads it again or removes it.
private struct VaultListRow: View {
    let row: VaultRow
    let actions: VaultActions

    var body: some View {
        NavigationLink(value: VaultRoute.document(row.id)) {
            DocumentRow(row: row)
        }
        .accessibilityIdentifier("document \(row.name)")
        .swipeActions {
            Button("Remove", systemImage: "trash", role: .destructive) { actions.remove(row.id) }
                .tint(.red)
            Button("Read again", systemImage: "arrow.clockwise") { actions.reread(row.id) }
                .tint(Color.dsTintFill)
        }
        .contextMenu {
            Button("Read again", systemImage: "arrow.clockwise") { actions.reread(row.id) }
            Button("Remove from Vault", systemImage: "trash", role: .destructive) { actions.remove(row.id) }
        }
    }
}

struct DocumentRow: View {
    let row: VaultRow

    var body: some View {
        TileRow(symbol: row.symbol, badge: row.badge, title: row.title, subtitle: row.subtitle, subtitleTone: row.tone)
    }
}

/// Siri's tip ("Ask Dossier…") until you close it: nobody guesses Siri phrases. In the list it's a section; in
/// the wallet layout it goes under the Key documents.
struct SiriTipSection: View {
    /// Documents read before count while they're read again, so the tip doesn't come and go and move the rows.
    let hasReadDocuments: Bool

    @AppStorage("showsSiriTip") private var isShown = true
    @Environment(\.vaultGroupsInScroll) private var inScroll

    private static let example = "Or ask Siri to “find my blood type in Dossier”."

    var body: some View {
        if isShown, hasReadDocuments {
            if inScroll {
                VStack(alignment: .leading, spacing: 6) {
                    SiriTipView(intent: AskDossierIntent(), isVisible: $isShown)
                    Text(Self.example)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
            } else {
                Section {
                    SiriTipView(intent: AskDossierIntent(), isVisible: $isShown)
                } footer: {
                    Text(Self.example)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
    }
}

/// The documents in one library folder: in use first, then expired and renewed ones.
struct LibraryFolderView: View {
    let folder: LibraryFolderRoute

    @Environment(\.vaultLibrary) private var library

    var body: some View {
        let rows = library.folder(folder)?.rows ?? []
        List {
            ForEach(rows) { LibraryRow(row: $0) }
        }
        .overlay {
            if rows.isEmpty { ContentUnavailableView("No documents here now", systemImage: "folder") }
        }
        .navigationTitle(folder.folder)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Every document in one category, a section per folder.
struct LibraryCategoryView: View {
    let route: LibraryCategoryRoute

    @Environment(\.vaultLibrary) private var library

    var body: some View {
        let shelf = library.shelf(route.category)
        List {
            ForEach(shelf?.folders ?? []) { folder in
                Section(folder.name) {
                    ForEach(folder.rows) { LibraryRow(row: $0) }
                }
            }
        }
        .overlay {
            if shelf == nil { ContentUnavailableView("No documents here now", systemImage: "folder") }
        }
        .navigationTitle(route.category)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let name = CategoryList.current.resolve(route.category) {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        CategoryDetailView(name: name)
                    } label: {
                        Label("Edit Category", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("edit category")
                }
            }
        }
    }
}

/// A document in a folder's or a category's list.
private struct LibraryRow: View {
    let row: VaultRow

    var body: some View {
        NavigationLink(value: VaultRoute.document(row.id)) {
            DocumentRow(row: row)
        }
        .accessibilityIdentifier("document \(row.name)")
    }
}
