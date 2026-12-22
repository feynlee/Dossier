import AppIntents
import SwiftData
import SwiftUI

/// The documents as a list: while you select, and before anything is sorted.
struct VaultList: View {
    let library: VaultLibrary
    let actions: VaultActions
    @Binding var selection: Set<PersistentIdentifier>
    @Binding var isPickingFiles: Bool
    @Binding var isScanning: Bool

    private var isSelecting: Bool { actions.selecting != nil }

    var body: some View {
        // Rows are selectable only in Select mode. A list that can select treats a tap on a row as a selection as
        // well as the row's own tap.
        List(selection: isSelecting ? $selection : nil) {
            // Rows above the documents stay put while documents are read, so a tap lands on the row you aimed at.
            if !isSelecting {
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
                WaitingForCloud()
                ImportMessages()
            }
        }
        .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
    }

    /// Expired and renewed documents get their own section, below the current ones.
    @ViewBuilder private var documents: some View {
        let rows = library.rows(in: actions.selecting)
        let current = rows.filter { !$0.badge.isEnded }, ended = rows.filter(\.badge.isEnded)
        if !current.isEmpty {
            Section {
                ForEach(current) { VaultListRow(row: $0, actions: actions).tag($0.id) }
            } header: {
                Text("Documents")
            } footer: {
                if isSelecting {
                    Text("Removing a document deletes what Dossier read from it. The file stays where it is, so you can add it again.")
                } else {
                    Text("Each document goes to a folder once Dossier has read it.")
                }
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
}

extension VaultLibrary {
    /// The documents to choose from: every one, or those of one category. In use first, then expired and renewed ones.
    func rows(in selecting: VaultActions.Selecting?) -> [VaultRow] {
        let rows = current + ended
        guard case .folder(let category) = selecting else { return rows }
        let papers = Set(folders.first { $0.category == category }?.papers.map(\.id) ?? [])
        return rows.filter { papers.contains($0.id) }
    }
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

/// Siri's tip ("Ask Dossier…") until you close it: nobody guesses Siri phrases. In the list it's a section; in the
/// Vault it goes under the folders.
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
