import SwiftData
import SwiftUI

/// What the reader is doing, and anything it couldn't add.
struct ImportStatusSection: View {
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @AppStorage(Settings.usePrivateCloudKey) private var usePrivateCloud = true

    var body: some View {
        if importer.waitingForCloud > 0 {
            VaultGroup {
                TileRow(
                    symbol: "icloud.slash", badge: nil,
                    title: importer.waitingForCloud == 1 ? "1 file waiting for Private Cloud Compute" : "\(importer.waitingForCloud) files waiting for Private Cloud Compute",
                    subtitle: importer.cloudStatus ?? "Read when it’s available."
                )
                Button("Read on This iPhone Now", systemImage: "iphone") {
                    importer.readWaitingNow(context: modelContext, preferPrivateCloud: usePrivateCloud)
                }
                .foregroundStyle(Color.dsTint)
            } footer: {
                Text("Reading on this iPhone misses more on long files. Dossier reads them again with Private Cloud Compute later, unless you’ve confirmed or edited something.")
            }
        }
        if let current = importer.current {
            VaultGroup {
                TileRow(
                    symbol: "cloud", badge: .reading, title: "Reading \(current.name)",
                    subtitle: current.remaining == 0 ? "Last one" : "\(current.remaining) more after this"
                )
            }
        }
        if !importer.unsupportedFiles.isEmpty || !importer.duplicates.isEmpty {
            VaultGroup {
                if !importer.unsupportedFiles.isEmpty {
                    let files = importer.unsupportedFiles
                    ImportMessage(
                        symbol: "doc.questionmark", title: files.count == 1 ? "1 file isn’t a PDF or photo" : "\(files.count) files aren’t PDFs or photos",
                        text: "Not added: \(ImportMessage.list(files)).", onClose: importer.dismissUnsupported
                    )
                }
                if !importer.duplicates.isEmpty {
                    ImportMessage(
                        symbol: "checkmark.circle", title: "Already in your vault", text: ImportMessage.known(importer.duplicates),
                        onClose: importer.dismissDuplicates
                    )
                }
            }
        }
    }
}

/// A message about files that weren't added. It stays until you close it, or add something else.
struct ImportMessage: View {
    let symbol: String
    let title: String
    let text: String
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: symbol)
                Text(text).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button { withAnimation { onClose() } } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("close import message")
        }
    }

    /// The first three names: "A.pdf, B.pdf, C.pdf and 2 more".
    static func list(_ names: [String]) -> String {
        names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
    }

    /// The files, and for a single one what to look for in the vault: "IMG_2041.pdf is Passport 2019".
    static func known(_ files: [ImportCoordinator.KnownFile]) -> String {
        guard files.count == 1, let only = files.first, (only.file as NSString).deletingPathExtension != only.name else {
            return list(files.map(\.file))
        }
        return "\(only.file) is \(only.name)"
    }
}
