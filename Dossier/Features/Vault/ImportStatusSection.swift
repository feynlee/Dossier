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
                    VStack(alignment: .leading, spacing: 2) {
                        Label(files.count == 1 ? "1 file isn’t a PDF or photo" : "\(files.count) files aren’t PDFs or photos", systemImage: "doc.questionmark")
                        Text("Not added: \(files.prefix(3).joined(separator: ", "))\(files.count > 3 ? " and \(files.count - 3) more" : "").")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !importer.duplicates.isEmpty {
                    let files = importer.duplicates
                    VStack(alignment: .leading, spacing: 2) {
                        Label(files.count == 1 ? "1 file was already in your vault" : "\(files.count) files were already in your vault", systemImage: "checkmark.circle")
                        Text(files.prefix(3).joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
