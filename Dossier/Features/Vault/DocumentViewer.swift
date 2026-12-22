import PDFKit
import SwiftUI

/// The whole file on the full screen. It grows out of the paper that you tapped, and goes back into it when you close
/// it or pull it down. Opened from a field, it shows where that was read.
///
/// The page that opens it asks for Face ID first when the file shows a number.
struct DocumentViewer: View {
    let document: SourceDocument
    let file: PreviewFile
    /// Where the field was read that you came from.
    let spot: PageSpot?
    let needsFaceID: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(AppLock.self) private var appLock

    /// The file to have open. Nil while Dossier is locked, if it shows a number.
    private var version: PreviewFile.Version? {
        needsFaceID && appLock.isLocked ? nil : PreviewFile.Version(document)
    }

    var body: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground).ignoresSafeArea()
            if let pdf = file.pdf {
                DocumentPreview(pdf: pdf, highlight: spot).ignoresSafeArea()
            } else if let message = file.errorMessage {
                ContentUnavailableView("This file can’t be opened", systemImage: "exclamationmark.triangle", description: Text(message))
            } else {
                OpeningNote()
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
                .glassCircle()
                .padding(.trailing, 16)
                .padding(.top, 4)
                .accessibilityIdentifier("close file")
        }
        .task(id: version) {
            if let version { await file.open(version, fileName: document.fileName) }
        }
    }
}

extension PreviewFile.Version {
    init(_ document: SourceDocument) { self.init(bookmark: document.bookmark, hash: document.contentHash) }
}

/// "Opening the file…". Most files open at once, so it comes only after a moment, and nothing flickers.
private struct OpeningNote: View {
    @State private var isShown = false

    var body: some View {
        ProgressView("Opening the file…")
            .font(.footnote)
            .opacity(isShown ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                isShown = true
            }
    }
}
