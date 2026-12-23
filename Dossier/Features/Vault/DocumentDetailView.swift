import SwiftData
import SwiftUI

/// One document: its first page as a sheet of paper, and below it the facts read from it, each with a button to copy
/// it. Tap a fact to see the line it was read from. Facts Dossier wasn't sure about are marked, counted at the top,
/// and can be confirmed or corrected right in their row; confirming a name or birth date here confirms the same
/// reading on your other documents. Tap the paper to read the whole file.
///
/// The page grows out of the Vault, from a paper in an open folder or from a Key document's card (`PageFlight`). Other
/// screens push it.
///
/// This view reads the facts, once each time the document changes. What you do on the page changes the state of
/// `DocumentScreen`, which draws plain values.
struct DocumentDetailView: View {
    let document: SourceDocument
    /// A field to show when the document opens (from Personal information): it's scrolled to and open.
    var focus: PersistentIdentifier?
    /// Where the page grows from. Nil when it was pushed.
    var flight: PageFlight?

    var body: some View {
        DocumentScreen(document: document, page: DocumentPage(document), focus: focus, flight: flight)
            // The Vault under it doesn't scroll. The page does, and so do the sheets that it opens.
            .environment(\.isScrollEnabled, true)
    }
}

private struct DocumentScreen: View {
    let document: SourceDocument
    let page: DocumentPage
    let focus: PersistentIdentifier?
    let flight: PageFlight?

    @Environment(\.modelContext) private var modelContext
    @Environment(ImportCoordinator.self) private var importer
    @Environment(AppLock.self) private var appLock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Settings.usePrivateCloudKey) private var usePrivateCloud = true
    @AppStorage(KeyDocuments.storageKey) private var keyDocumentsJSON = ""
    @State private var reveal = RevealState()
    /// The field that is open: it shows where it was read. Reading the document again replaces its fields, and then
    /// none is open.
    @State private var opened: PersistentIdentifier?
    /// The field you came for.
    @State private var marked: PersistentIdentifier?
    /// The field you copied a moment ago.
    @State private var copied: PersistentIdentifier?
    @State private var copies = 0
    @State private var onlyUncertain = false
    /// The whole file, for the viewer.
    @State private var file = PreviewFile()
    @State private var viewing: Viewing?
    @Namespace private var paper
    @State private var scroll = ScrollSpot()
    /// What the page says about the file: where it is, and whether it's a PDF. Nil until Dossier looked.
    @State private var source: SourceFile?
    /// The fact being edited and its current value. By its ID: reading the document again deletes the fact.
    @State private var editing: (fact: PersistentIdentifier, value: String)?
    /// "Also confirmed on …", shown for a moment after a confirmation reaches other documents.
    @State private var sharedNote: String?
    @State private var showingMissing = false
    @State private var showingDecision = false
    @State private var removing: [SourceDocument] = []
    @State private var isPlacing = false
    @State private var isEditingPages = false
    @State private var isScanningReplacement = false
    @State private var isChoosingReplacement = false
    /// A scan waiting for you to confirm it replaces the file, or (for a photo) to choose where it's saved.
    @State private var replacementScan: [ScannedPage]?
    @State private var fileError: String?
    /// Face ID was asked for on this visit (and maybe cancelled): don't ask again until you tap a number.
    @State private var askedToUnlock = false
    /// Set to open Read Again with its choice of fields.
    @State private var readingAgain: [SourceDocument] = []
    /// Why Private Cloud Compute can't be used now; nil when it can.
    @State private var cloudStatus: String?

    /// The viewer is open, on a field's place if there is one.
    private struct Viewing: Identifiable {
        let spot: PageSpot?
        let id = UUID()
    }

    /// The file shows no number, or Face ID passed.
    private var canShowFile: Bool { !page.needsFaceID || reveal.isUnlocked }

    private var picture: PagePictures.Source {
        PagePictures.Source(hash: document.contentHash, bookmark: document.sourceMissing ? nil : document.bookmark, fileName: document.fileName)
    }

    var body: some View { addActions(to: screen) }

    private var screen: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if flight == nil { restingPaper }
                    contents
                }
                .padding(.top, flight?.contentTop ?? 8)
                .padding(.bottom, 40)
                .environment(\.vaultGroupsInScroll, true)
                .modifier(RisesWithPage(flight: flight))
                // Over the rest, and always there: it has to fly back also when you scrolled far down.
                .overlay(alignment: .topLeading) {
                    if let flight { hero(flight) }
                }
            }
            .swipeActionsContainer()
            .tracksScroll(scroll)
            .task(id: focus) {
                guard let focus, let field = page.field(focus) else { return }
                onlyUncertain = false
                opened = field.id
                marked = field.id
                // Let the page land and lay out its rows before scrolling to one.
                try? await Task.sleep(for: .milliseconds(flight == nil ? 350 : 520))
                withAnimation(.snappy) { proxy.scrollTo(RowID(field), anchor: .center) }
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeOut(duration: 0.5)) { marked = nil }
            }
        }
        .modifier(PageChrome(title: document.title, flight: flight) { moreMenu })
        .overlay(alignment: .bottom) { note }
        .onAppear { flight?.stage.pageScroll = scroll }
        // Opening a document asks for Face ID once, which shows the file and every number together. They stay
        // shown until you leave the page or Dossier locks; editing or scanning from here isn't leaving.
        .task {
            // With Reduce Motion, this page is made again when it opens and when it goes back. Only the one that stays asks.
            if reduceMotion, let flight {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, flight.isOpen else { return }
            }
            unlockAutomatically()
        }
        .onChange(of: appLock.isLocked) { _, locked in
            if locked {
                reveal.hide()
                if page.needsFaceID { file.close() }
                askedToUnlock = false
            } else {
                // Just unlocked the app: that check opens the document too, without asking again.
                unlockAutomatically()
            }
        }
        // With the app lock off, nothing covers a file that is open when you come back to Dossier.
        .onChange(of: canShowFile) { _, canShow in
            guard !canShow, !appLock.isEnabled else { return }
            viewing = nil
            file.close()
        }
        // A number that was edited or read again shows in full like the others.
        .onChange(of: page.numbers) { reveal.update(facts) }
        .onDisappear {
            guard !isPresentingOnTop else { return }
            reveal.hide()
            askedToUnlock = false
        }
        .sensoryFeedback(.success, trigger: copies)
        .task(id: document.bookmark) { source = await SourceFile.load(document.bookmark) }
        // The file is open before you tap the paper. Only after the page landed: what moves comes first.
        .task(id: PreviewFile.Version(document)) {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, canShowFile, document.bookmark != nil else { return }
            await file.open(PreviewFile.Version(document), fileName: document.fileName)
        }
        // Only the note on a document that was read on this iPhone needs it.
        .task(id: document.engine) {
            if document.engine == .onDevice { cloudStatus = await DocumentExtractor.checkPrivateCloud() }
        }
    }

    // MARK: The paper

    /// The paper or the card that grew into this page.
    @ViewBuilder private func hero(_ flight: PageFlight) -> some View {
        switch flight {
        case .paper(let flight):
            FlyingPaper(
                flight: flight, picture: picture, pageScroll: scroll, isUnlocked: reveal.isUnlocked, pages: document.pageCount, namespace: paper, onTap: openFile
            )
        case .card(let flight):
            FlyingCard(flight: flight, pageScroll: scroll)
        }
    }

    /// The paper on a page that was pushed.
    private var restingPaper: some View {
        let aspect = PagePictures.shared.aspect(of: document.contentHash) ?? document.kind.likelyAspect
        return PaperButton(
            picture: picture, symbol: document.kind.symbol, showsNumber: page.needsFaceID, isUnlocked: reveal.isUnlocked,
            pages: document.pageCount, namespace: paper, onTap: openFile
        )
        .aspectRatio(PaperGrid.shape(aspect), contentMode: .fit)
        .frame(maxWidth: 440)
        .padding(.horizontal, PaperGrid.isWide(aspect) ? 20 : 44)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 18)
    }

    /// Opens the whole file, after Face ID when it shows a number.
    private func openFile() { showFile(at: nil) }

    private func showFile(at spot: PageSpot?) {
        guard document.bookmark != nil else { return }
        withUnlock { viewing = Viewing(spot: spot) }
    }

    // MARK: The facts

    /// A row by its field and whether that needs a look: swipe actions keep what they had when the row came on screen,
    /// so a row that changed gets a new identity.
    private struct RowID: Hashable {
        let field: PersistentIdentifier
        let needsReview: Bool

        init(_ field: DocumentField) {
            self.field = field.id
            needsReview = field.needsReview
        }
    }

    private func shown(_ fields: [DocumentField]) -> [DocumentField] {
        onlyUncertain ? fields.filter(\.needsReview) : fields
    }

    @ViewBuilder private var contents: some View {
        if flight?.isCard != true { title }
        notes
        if page.isEmpty, document.isReady { GroupFooter { Text("No fields read from this document yet.") } }
        rows(shown(page.main)) {
            StatusLine(isReady: document.isReady, check: page.strongestCheck, uncertainCount: page.uncertainCount, onlyUncertain: $onlyUncertain)
        } footer: {
            if page.uncertainCount > 0 {
                Text("Confirming a name, birth date or place of birth also confirms it on your other documents.")
            }
        }
        askedFields
        DocumentReminderRow(document: document)
        groups(page.sections)
        rows(shown(page.details)) { Text("More details") }
        groups(page.family)
        if case .card(let flight) = flight, document.bookmark != nil { scan(of: flight) }
        about
    }

    /// The document's name, and what matters most about it now.
    private var title: some View {
        let (text, tone) = summary
        return VStack(alignment: .leading, spacing: 1) {
            Text(document.title)
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 4) {
                if let symbol = tone.symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(text)
            }
            .font(.subheadline)
            .foregroundStyle(tone.color)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }

    private var summary: (String, SubtitleTone) {
        if case .paper(let flight) = flight { return (flight.paper.subtitle, flight.paper.tone) }
        let item = VaultItem(document)
        if let paper = item.paper(item.entry.status, soon: VaultItem.Dates().soonDay) { return (paper.subtitle, paper.tone) }
        let row = item.row()
        return (row.subtitle, row.tone)
    }

    /// What needs you, or what to know about how it was read.
    @ViewBuilder private var notes: some View {
        if let row = page.row {
            VaultGroup {
                DocumentRow(row: row)
                if document.state == .failed {
                    Button("Try again", systemImage: "arrow.clockwise") { reread() }
                }
                if document.state == .awaitingDecision {
                    Button(document.decision == .duplicate ? "Choose which file to keep" : "Review the update", systemImage: "arrow.left.arrow.right") {
                        showingDecision = true
                    }
                } else if document.sourceMissing {
                    Button("Attach a new file", systemImage: "paperclip") { showingMissing = true }
                }
            }
            .tint(Color.dsTint)
            .groupSpacing()
        }
        if document.isReady, document.engine == .onDevice {
            VaultGroup {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Read on this iPhone, so some fields may be missing.", systemImage: "iphone")
                        .font(.subheadline)
                    if usePrivateCloud {
                        Button(cloudStatus == nil ? "Read Again with the Cloud" : "Cloud not available now") {
                            importer.reread(document, context: modelContext, preferPrivateCloud: true)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.dsTint)
                        .disabled(cloudStatus != nil || importer.isRunning)
                    }
                }
            } footer: {
                if let note = document.engineNote { Text(note) }
            }
            .groupSpacing()
        }
    }

    @ViewBuilder private var askedFields: some View {
        let asked = page.asked.filter { !onlyUncertain || $0.field?.needsReview == true }
        if !asked.isEmpty {
            GroupHeader { Text(page.askedTitle) }
            ForEach(Array(asked.enumerated()), id: \.element.id) { index, item in
                Group {
                    if let field = item.field {
                        row(field)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.footnote).foregroundStyle(.secondary)
                            Text("Not found in this document").foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                .groupedRow(index, of: asked.count)
            }
            GroupFooter { Text("Every field you asked for gets a row, in your order. Dossier never guesses a value that isn’t printed.") }
        }
    }

    @ViewBuilder private func groups(_ groups: [DocumentPage.Group]) -> some View {
        ForEach(groups) { group in
            rows(shown(group.fields)) { Text(group.title) }
        }
    }

    /// Fields in one group. Each row is made when it comes on screen, so a health record with a hundred results opens
    /// as fast as a passport.
    @ViewBuilder private func rows(
        _ fields: [DocumentField], @ViewBuilder header: () -> some View, @ViewBuilder footer: () -> some View = { EmptyView() }
    ) -> some View {
        if !fields.isEmpty {
            GroupHeader(content: header)
            ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                row(field).groupedRow(index, of: fields.count).id(RowID(field))
            }
            GroupFooter(content: footer)
        }
    }

    private func row(_ field: DocumentField) -> some View {
        FactRow(
            field: field, reveal: reveal, file: canShowFile && document.bookmark != nil ? picture : nil,
            isOpen: opened == field.id, isCopied: copied == field.id, isMarked: marked == field.id,
            onOpen: { withAnimation(.snappy(duration: 0.3)) { opened = opened == field.id ? nil : field.id } },
            onReveal: { showNumbers() },
            onConfirm: { confirm(field, value: $0) },
            onEdit: { edit(field) },
            onCopy: { copy(field) },
            onShowPage: { showFile(at: field.spot) }
        )
        .swipeActions(edge: .leading) {
            if field.needsReview, !field.isConflict {
                Button("Looks Right", systemImage: "checkmark") { confirm(field, value: nil) }
                    .tint(Color.dsTintFill)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { delete(field) }
            Button("Edit", systemImage: "pencil") { edit(field) }
        }
        .contextMenu { menu(for: field) }
    }

    @ViewBuilder
    private func menu(for field: DocumentField) -> some View {
        if field.needsReview, !field.isConflict {
            Button("Looks Right", systemImage: "checkmark") { confirm(field, value: nil) }
        }
        Button("Edit", systemImage: "pencil") { edit(field) }
        if !field.isNumber || reveal.value(for: field) != nil {
            Button("Copy for 60 Seconds", systemImage: "doc.on.doc") { copy(field) }
        }
        Divider()
        Button("Delete Field", systemImage: "trash", role: .destructive) { delete(field) }
    }

    // MARK: The rest

    /// A card's page shows the document itself under its fields.
    private func scan(of flight: CardFlight) -> some View {
        let aspect = PagePictures.shared.aspect(of: document.contentHash) ?? document.kind.likelyAspect
        return PaperButton(
            picture: picture, symbol: document.kind.symbol, showsNumber: page.needsFaceID, isUnlocked: reveal.isUnlocked,
            pages: document.pageCount, cornerRadius: 12, namespace: paper, onTap: openFile
        )
        .aspectRatio(PaperGrid.shape(aspect), contentMode: .fit)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }

    /// Its place in the library, its file, and removing it.
    @ViewBuilder private var about: some View {
        if let placement = document.placement {
            VaultGroup {
                InfoRow("Name", placement.name)
                InfoRow("Folder", [placement.person, placement.category, placement.folder].joined(separator: " › "))
                Button("Rename or Move", systemImage: "folder") { isPlacing = true }.foregroundStyle(Color.dsTint)
            } header: {
                Text("In your library")
            } footer: {
                Text(document.placementIsYours
                    ? "You chose this name and folder, so Dossier keeps them."
                    : "Dossier chose this name and folder from what it read. Your file isn’t renamed or moved.")
            }
            .groupSpacing()
        }

        VaultGroup {
            InfoRow("File", document.fileName)
            InfoRow("Location", document.sourceMissing ? "Removed" : (source.map { $0.location ?? "Unknown" } ?? ""))
            InfoRow("Pages read", "\(document.pageCount)")
            Button {
                readingAgain = [document]
            } label: {
                HStack(spacing: 6) {
                    Text("Fields")
                    Spacer(minLength: 16)
                    FieldTag(page.fieldSource, short: true)
                    VaultChevron()
                }
                .contentShape(Rectangle())
            }
            .disabled(document.bookmark == nil)
            InfoRow("Read by", document.engine == .onDevice ? "This iPhone" : "Private Cloud Compute")
            if canEditFile {
                Button("Edit Pages", systemImage: "square.grid.2x2") { withUnlock { isEditingPages = true } }.foregroundStyle(Color.dsTint)
            }
            replaceMenu.foregroundStyle(Color.dsTint)
            Button("Read again", systemImage: "arrow.clockwise") { reread() }.foregroundStyle(Color.dsTint)
        } header: {
            Text("Source")
        } footer: {
            Text((document.engine == .onDevice ? (document.engineNote.map { "Read on this iPhone: \($0) " } ?? "") : "")
                + "Fields opens the choice of your fields, a category rule or the default, and reads the file again. "
                + (sourceIsPDF || !canEditFile
                ? "Edit Pages saves your changes to the file. Replacing with a file you choose leaves the current file where it is."
                : "This file is a photo. Editing or scanning saves a new PDF to iCloud Drive; the photo isn’t changed."))
        }
        .groupSpacing()

        VaultGroup {
            if isKeyDocument {
                Button("Remove from Key Documents", systemImage: "rectangle.stack.badge.minus") { removeFromKeyDocuments() }
                    .foregroundStyle(Color.dsTint)
                    .accessibilityIdentifier("remove key document")
            }
            Button("Remove from Vault", systemImage: "trash", role: .destructive) { removing = [document] }
                .foregroundStyle(.red)
        } footer: {
            Text("Dossier forgets what it read from this file. The file itself isn’t deleted.")
        }
        .groupSpacing()
    }

    @ViewBuilder private var note: some View {
        if let sharedNote {
            Label(sharedNote, systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task {
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation { self.sharedNote = nil }
                }
        }
    }

    /// What you can do with the document.
    private var moreMenu: some View {
        Menu {
            Button("Read Again", systemImage: "arrow.clockwise") { reread() }
            if document.bookmark != nil {
                Button("Open the File", systemImage: "doc.viewfinder") { openFile() }
            }
            if canEditFile {
                Button("Edit Pages", systemImage: "square.grid.2x2") { withUnlock { isEditingPages = true } }
            }
            replaceMenu
            if document.placement != nil {
                Button("Rename or Move", systemImage: "folder") { isPlacing = true }
                if isKeyDocument {
                    Button("Remove from Key Documents", systemImage: "rectangle.stack.badge.minus") { removeFromKeyDocuments() }
                } else {
                    Button("Add to Key Documents", systemImage: "rectangle.stack.badge.plus") { KeyDocuments.update { $0.add(document.contentHash) } }
                }
            }
            if !document.dismissedFields.isEmpty {
                Button("Restore Deleted Fields", systemImage: "arrow.uturn.backward") {
                    document.dismissedFields = []
                    reread()
                }
            }
            Divider()
            Button("Remove from Vault", systemImage: "trash", role: .destructive) { removing = [document] }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }

    private var replaceMenu: some View {
        Menu {
            Button("Scan New Pages", systemImage: "doc.viewfinder") { isScanningReplacement = true }
            Button("Choose Another File", systemImage: "folder") { isChoosingReplacement = true }
        } label: {
            Label("Replace File", systemImage: "arrow.triangle.2.circlepath")
        }
    }

    /// The sheets, questions and messages of the page.
    private func addActions(to content: some View) -> some View {
        addFileActions(to: content)
            .alert("Couldn’t reveal", isPresented: Binding(get: { reveal.error != nil }, set: { if !$0 { reveal.error = nil } })) {
                Button("OK") { reveal.error = nil }
            } message: {
                Text(reveal.error ?? "")
            }
            .sheet(isPresented: Binding(get: { editing.flatMap { fact($0.fact) } != nil }, set: { if !$0 { editing = nil } })) {
                if let editing, let fact = fact(editing.fact) {
                    FactEditSheet(fact: fact, value: editing.value, showsCrop: !fact.cropNeedsFaceID || reveal.value(for: fact) != nil) {
                        confirm(fact, value: $0)
                    }
                }
            }
            .fullScreenCover(item: $viewing) { viewing in
                DocumentViewer(document: document, file: file, spot: viewing.spot, needsFaceID: page.needsFaceID)
                    .navigationTransition(.zoom(sourceID: PaperButton.sourceID, in: paper))
            }
            .removeDocuments($removing, leavingScreen: true)
            .sheet(isPresented: $showingMissing) { MissingSourceSheet(document: document) }
            .sheet(isPresented: $showingDecision) { DocumentDecisionSheet(document: document) }
            .sheet(isPresented: $isPlacing) { LibraryPlacementSheet(document: document) }
            .readAgainSheet($readingAgain)
            .environment(\.pageStage, flight?.stage)
    }

    private func addFileActions(to content: some View) -> some View {
        content
            .fullScreenCover(isPresented: $isEditingPages) { PageEditor(document: document) }
            .fullScreenCover(isPresented: $isScanningReplacement) {
                DocumentScanner(onPages: { pages in
                    // A photo is never written over. The page knows what the file is long before you finish a scan.
                    if source == nil { source = SourceFile(document.bookmark) }
                    replacementScan = pages
                }, finishTitle: "Use")
            }
            .fileImporter(isPresented: $isChoosingReplacement, allowedContentTypes: FileAccess.readableTypes) { result in
                do {
                    try importer.attach(try result.get(), to: document, context: modelContext, preferPrivateCloud: usePrivateCloud)
                } catch {
                    fileError = error.localizedDescription
                }
            }
            .confirmationDialog(
                "Replace \(document.fileName)?",
                isPresented: Binding(get: { replacementScan != nil && sourceIsPDF }, set: { if !$0 { replacementScan = nil } }),
                titleVisibility: .visible
            ) {
                Button(replacementScan?.count == 1 ? "Replace with 1 Page" : "Replace with \(replacementScan?.count ?? 0) Pages", role: .destructive) {
                    if let pages = replacementScan { replaceFile(with: pages) }
                    replacementScan = nil
                }
            } message: {
                Text("The file in iCloud Drive gets the scanned pages instead of its current ones, and Dossier reads it again.")
            }
            .sheet(isPresented: Binding(get: { replacementScan != nil && !sourceIsPDF }, set: { if !$0 { replacementScan = nil } })) {
                if let pages = replacementScan {
                    SavePDFSheet(
                        title: "Save Scan",
                        previews: pages.map(\.page),
                        suggestedName: (document.fileName as NSString).deletingPathExtension,
                        makePDF: { await SaveScanSheet.makePDF(pages) }
                    ) { file, folder in
                        replacementScan = nil
                        do {
                            try importer.attach(file, within: folder, to: document, context: modelContext, preferPrivateCloud: usePrivateCloud)
                        } catch {
                            fileError = error.localizedDescription
                        }
                    }
                }
            }
            .alert("Couldn’t change the file", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
                Button("OK") { fileError = nil }
            } message: {
                Text(fileError ?? "")
            }
    }

    // MARK: Facts

    /// The facts in use. For what you do on the page, never for drawing it.
    private var facts: [Fact] { document.facts.filter { $0.status != .superseded } }

    /// The fact behind a field, or nil if the document was read again meanwhile.
    private func fact(_ field: DocumentField) -> Fact? { fact(field.id) }

    private func fact(_ id: PersistentIdentifier) -> Fact? {
        document.facts.first { $0.persistentModelID == id }
    }

    /// Shows the file and every number, after Face ID if it's needed.
    private func showNumbers(then: @escaping () -> Void = {}) {
        reveal.reveal(facts, reason: "Unlock \(document.title)", then: then)
    }

    /// Deletes a field and remembers it, so reading the document again doesn't bring it back.
    private func delete(_ field: DocumentField) {
        guard let fact = fact(field) else { return }
        if opened == field.id { opened = nil }
        let id = fact.fieldID
        if !document.dismissedFields.contains(id) { document.dismissedFields.append(id) }
        withAnimation { modelContext.delete(fact) }
        try? modelContext.save()
    }

    // MARK: Actions

    private func reread() {
        importer.reread(document, context: modelContext, preferPrivateCloud: usePrivateCloud)
    }

    private var isKeyDocument: Bool {
        if flight?.isCard == true { return true }
        return KeyDocuments(json: keyDocumentsJSON).contains(
            hash: document.contentHash, kind: document.kind, isInUse: !VaultItem(document).entry.status.isEnded
        )
    }

    private func removeFromKeyDocuments() {
        let hash = document.contentHash, kind = document.kind
        let remove = { withAnimation(VaultStage.spring) { KeyDocuments.update { $0.remove(hash, kind: kind) } } }
        // A card goes back to the deck first, and leaves it from there.
        if let flight, flight.isCard { flight.stage.close(then: remove) } else { remove() }
    }

    /// Something from this page is covering it (an editor, the scanner, a sheet), so it hasn't been left.
    private var isPresentingOnTop: Bool {
        isEditingPages || isScanningReplacement || isChoosingReplacement || replacementScan != nil || viewing != nil
            || editing != nil || showingMissing || showingDecision || !removing.isEmpty || !readingAgain.isEmpty
    }

    private func unlockAutomatically() {
        guard page.needsFaceID, !reveal.isUnlocked, !askedToUnlock, !appLock.isLocked else { return }
        #if DEBUG
        // UI tests run on simulators without Face ID, where the prompt is a passcode sheet over the app.
        if SampleVault.isRequested { return }
        #endif
        askedToUnlock = true
        reveal.reveal(facts, reason: "Unlock \(document.title)", reusing: appLock.recentUnlock())
    }

    /// The file is there to edit.
    private var canEditFile: Bool {
        document.bookmark != nil && !document.sourceMissing && [.ready, .failed].contains(document.state)
    }

    private var sourceIsPDF: Bool { source?.isPDF ?? true }

    /// The pages of a file that shows a number appear only after Face ID.
    private func withUnlock(_ action: @escaping () -> Void) {
        if canShowFile {
            action()
        } else {
            showNumbers(then: action)
        }
    }

    /// Writes a scan over the PDF in place, then reads it again.
    private func replaceFile(with pages: [ScannedPage]) {
        guard let url = document.bookmark.flatMap(FileAccess.resolve)?.url else { return }
        Task {
            guard let pdf = await SaveScanSheet.makePDF(pages) else {
                fileError = "The scan couldn’t be saved."
                return
            }
            do {
                try FileAccess.write(pdf, to: url)
                reread()
            } catch {
                fileError = error.localizedDescription
            }
        }
    }

    private func confirm(_ field: DocumentField, value: String?) {
        if let fact = fact(field) { confirm(fact, value: value) }
    }

    private func confirm(_ fact: Fact, value: String?) {
        let others = FactEditor.confirm(fact, value: value, context: modelContext)
        guard !others.isEmpty else { return }
        withAnimation {
            sharedNote = others.count == 1 ? "Also confirmed on \(others[0])" : "Also confirmed on \(others.count) other documents"
        }
    }

    /// Numbers are revealed with Face ID before they can be edited.
    private func edit(_ field: DocumentField) {
        guard fact(field) != nil else { return }
        if !field.isNumber {
            editing = (field.id, field.value ?? "")
        } else if let value = reveal.value(for: field) {
            editing = (field.id, value)
        } else {
            showNumbers {
                if let value = reveal.value(for: field) { editing = (field.id, value) }
            }
        }
    }

    private func copy(_ field: DocumentField) {
        guard let value = field.isNumber ? reveal.value(for: field) : field.value else { return }
        VaultReader.copy(value, sensitive: field.isNumber)
        copies += 1
        let count = copies
        withAnimation(.snappy(duration: 0.25)) { copied = field.id }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if count == copies { withAnimation(.snappy(duration: 0.25)) { copied = nil } }
        }
    }
}

// MARK: Rows and groups

/// "Verified · checked against the MRZ", or how many fields need a look with a filter.
private struct StatusLine: View {
    let isReady: Bool
    let check: FactCheck
    let uncertainCount: Int
    @Binding var onlyUncertain: Bool

    var body: some View {
        HStack(spacing: 6) {
            if uncertainCount > 0 {
                Image(systemName: "questionmark.circle.fill").foregroundStyle(Color.dsBadgeNeutral)
                Text(uncertainCount == 1 ? "1 field needs a look" : "\(uncertainCount) fields need a look")
                Spacer()
                Button(onlyUncertain ? "Show all" : "Show only these") { withAnimation { onlyUncertain.toggle() } }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.dsTint)
            } else if isReady {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.dsTint)
                Text("Verified · \(check.summary)")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// A fact about the file: its name on the left, and its value on the right.
private struct InfoRow: View {
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(name)
            Spacer(minLength: 0)
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The line above a group of rows, in a lazy stack.
private struct GroupHeader<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
    }
}

/// The space under a group of rows, with its note if it has one.
private struct GroupFooter<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        // Also without a note, the stack takes the space.
        VStack(alignment: .leading) { content }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 16)
    }
}

private extension View {
    /// Draws this row's part of its group: the first and the last row have the round corners.
    func groupedRow(_ index: Int, of count: Int) -> some View {
        let top: CGFloat = index == 0 ? 24 : 0, bottom: CGFloat = index == count - 1 ? 24 : 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
        return overlay(alignment: .top) {
            if index > 0 { Divider().padding(.leading, 16) }
        }
        .background(Color.dsSurface, in: shape)
        .clipShape(shape)
        .padding(.horizontal, 16)
    }

    func groupSpacing() -> some View { padding(.bottom, 22) }
}
