import PDFKit
import SwiftUI
import UIKit

/// The original file, zoomable and pannable, with the selected fact outlined where it was read.
struct DocumentPreview: UIViewRepresentable {
    let pdf: PDFDocument
    /// Where the selected fact was read.
    var highlight: PageSpot?

    final class Coordinator {
        /// What the view shows. An update that brings nothing new changes nothing.
        fileprivate var shown: Shown?
        /// The outline on the page now.
        private var outline: (page: PDFPage, annotation: PDFAnnotation)?
        /// The highlight last zoomed to, so re-renders don't undo your own zooming.
        fileprivate var lastHighlight: PageSpot?

        fileprivate func add(_ annotation: PDFAnnotation, to page: PDFPage) {
            page.addAnnotation(annotation)
            outline = (page, annotation)
        }

        fileprivate func removeOutline() {
            if let outline { outline.page.removeAnnotation(outline.annotation) }
            outline = nil
        }
    }

    fileprivate struct Shown: Equatable {
        var pdf: ObjectIdentifier
        var highlight: PageSpot?
        /// The outline is drawn in the tint for light or dark.
        var colorScheme: ColorScheme
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemGroupedBackground
        view.document = pdf
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        let shown = Shown(pdf: ObjectIdentifier(pdf), highlight: highlight, colorScheme: context.environment.colorScheme)
        guard coordinator.shown != shown else { return }
        coordinator.shown = shown

        if view.document !== pdf { view.document = pdf }
        coordinator.removeOutline()
        guard let highlight, let page = pdf.page(at: highlight.page - 1) else { return }
        let bounds = page.bounds(for: .mediaBox)
        let r = highlight.rect
        let box = CGRect(
            x: bounds.minX + r.minX * bounds.width,
            y: bounds.minY + (1 - r.maxY) * bounds.height,
            width: r.width * bounds.width,
            height: r.height * bounds.height
        ).insetBy(dx: -4, dy: -3)

        let annotation = PDFAnnotation(bounds: box, forType: .square, withProperties: nil)
        let tint = UIColor(Color.dsTint)
        annotation.color = tint
        annotation.interiorColor = tint.withAlphaComponent(0.15)
        let border = PDFBorder()
        border.lineWidth = 2
        annotation.border = border
        coordinator.add(annotation, to: page)

        // Zoom in on a newly selected fact so the value is legible next to what was extracted.
        guard coordinator.lastHighlight != highlight else { return }
        coordinator.lastHighlight = highlight
        let fit = view.scaleFactorForSizeToFit
        if fit > 0 {
            view.autoScales = false
            view.scaleFactor = min(fit * 2.5, view.maxScaleFactor)
        }
        view.go(to: box.insetBy(dx: -24, dy: -24), on: page)
    }

    /// The file stays open for the next preview of it (`PreviewFile`), which draws its own outline.
    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        coordinator.removeOutline()
    }

    // MARK: Loading

    /// Opens a document's file as a PDF; a photo becomes a one-page PDF.
    @concurrent
    static func load(bookmark: Data?, fileName: String) async throws -> PDFDocument {
        guard let bookmark, let url = FileAccess.resolve(bookmark)?.url else { throw CocoaError(.fileNoSuchFile) }
        let data = try FileAccess.read(url)
        if let pdf = PDFDocument(data: data), pdf.pageCount > 0 { return pdf }
        guard let image = try PageReader.renderPage(0, of: data, fileName: fileName), let page = PDFPage(image: UIImage(cgImage: image)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let pdf = PDFDocument()
        pdf.insert(page, at: 0)
        return pdf
    }
}

/// The file of the document on screen, opened once for the page. It stays open while the preview is folded into one
/// line, so dragging it back out doesn't read the file again. It goes with the page, and one that shows a number also
/// goes when Dossier locks.
@Observable
final class PreviewFile {
    private(set) var pdf: PDFDocument?
    private(set) var errorMessage: String?
    /// The file that `pdf` was opened from.
    @ObservationIgnored private var version: Version?
    /// The file that the page asked for last. Nil after `close()`.
    @ObservationIgnored private var wanted: Version?

    typealias Load = (_ bookmark: Data?, _ fileName: String) async throws -> PDFDocument
    @ObservationIgnored private let load: Load

    init(load: @escaping Load = DocumentPreview.load) { self.load = load }

    /// A file as it was read: Edit Pages and a scan write new pages into the same file, and reading them gives the
    /// document another hash.
    struct Version: Equatable {
        var bookmark: Data?
        var hash: String

        /// Whether `other` has the same pages. A file that waited to be read gets its first hash from reading it.
        func hasPages(of other: Version) -> Bool {
            bookmark == other.bookmark && (hash == other.hash || other.hash.hasPrefix(SourceDocument.pendingPrefix))
        }
    }

    /// Opens the file, if its pages aren't open already. The pages on screen stay until the new ones are there.
    func open(_ version: Version, fileName: String) async {
        wanted = version
        guard !hasPages(of: version) else { return }
        let pages = try? await load(version.bookmark, fileName)
        // Files can open in another order than they were asked for, and Dossier can lock meanwhile.
        guard let wanted, wanted.hasPages(of: version), !hasPages(of: wanted) else { return }
        pdf = pages
        self.version = wanted
        errorMessage = pages == nil ? "The file can’t be opened. It may have been moved or deleted." : nil
    }

    /// Whether the pages of this version are open. They count as this version from then on.
    private func hasPages(of version: Version) -> Bool {
        guard pdf != nil, let opened = self.version, version.hasPages(of: opened) else { return false }
        self.version = version
        return true
    }

    /// Dossier locked: pages that show a number in full don't stay in memory.
    func close() {
        wanted = nil
        version = nil
        pdf = nil
        errorMessage = nil
    }
}

/// The preview pane on a document's screen. A document with a document number shows its file only after
/// Face ID, because the file shows the number in full. The screen's Face ID unlock covers the file and the
/// numbers together.
struct PreviewPane: View {
    let document: SourceDocument
    let file: PreviewFile
    let highlight: PageSpot?
    let needsFaceID: Bool
    let reveal: RevealState
    let onUnlock: () -> Void

    @Environment(AppLock.self) private var appLock

    private var isUnlocked: Bool { reveal.isUnlocked }
    /// The file to have open. Nil while Dossier is locked, if it shows a number.
    private var version: PreviewFile.Version? {
        needsFaceID && appLock.isLocked ? nil : PreviewFile.Version(bookmark: document.bookmark, hash: document.contentHash)
    }

    var body: some View {
        ZStack {
            Color(uiColor: .secondarySystemGroupedBackground)
            if needsFaceID, !isUnlocked {
                // The document page asks for Face ID once when it opens; the file appears when that passes.
                // There's no separate lock here: if you cancelled, tapping runs the page's check again.
                VStack(spacing: 6) {
                    Image(systemName: "doc.text").font(.title2).foregroundStyle(.tertiary)
                    if !reveal.isAuthenticating {
                        Text("Locked · tap to unlock").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: onUnlock)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Locked")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Unlocks this document with Face ID.")
            } else if let pdf = file.pdf {
                DocumentPreview(pdf: pdf, highlight: highlight)
            } else if let errorMessage = file.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.secondary).padding()
            } else {
                OpeningNote()
            }
        }
        .task(id: version) {
            if let version { await file.open(version, fileName: document.fileName) }
        }
        .animation(.easeOut(duration: 0.2), value: isUnlocked)
    }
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
