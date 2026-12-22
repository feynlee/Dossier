import SwiftData
import SwiftUI

/// One document: the file itself above the facts read from it. Tap a fact to see where on the page it was
/// read. Facts Dossier wasn't sure about are marked, counted at the top, and can be confirmed or corrected right
/// in their row; confirming a name or birth date here confirms the same reading on your other documents.
///
/// This view reads the facts, once each time the document changes. What you do on the page changes the state of
/// `DocumentScreen`, which draws plain values.
struct DocumentDetailView: View {
    let document: SourceDocument
    /// A field to show when the document opens (from Personal information): it's scrolled to and selected, so
    /// its row is highlighted and the page shows where it was read.
    var focus: PersistentIdentifier? = nil

    var body: some View {
        DocumentScreen(document: document, page: DocumentPage(document), focus: focus)
    }
}

private struct DocumentScreen: View {
    let document: SourceDocument
    let page: DocumentPage
    let focus: PersistentIdentifier?

    @Environment(\.modelContext) private var modelContext
    @Environment(ImportCoordinator.self) private var importer
    @Environment(AppLock.self) private var appLock
    @AppStorage(Settings.usePrivateCloudKey) private var usePrivateCloud = true
    @State private var reveal = RevealState()
    @State private var copied = false
    /// The field you tapped, shown on the file. Reading the document again replaces its fields, and then no
    /// field is the selected one.
    @State private var selected: PersistentIdentifier?
    @State private var onlyUncertain = false
    /// How much of the screen the file takes: you choose with the handle, and it's remembered.
    @AppStorage("documentPreviewSize") private var previewSize = PreviewSize.medium
    /// The file, opened for the preview.
    @State private var preview = PreviewFile()
    /// What the page says about the file: where it is, and whether it's a PDF. Nil until Dossier looked.
    @State private var file: SourceFile?
    /// The fact being edited and its current value.
    @State private var editing: (fact: Fact, value: String)?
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
    /// Face ID was asked for on this visit (and maybe cancelled): don't ask again until you tap Unlock.
    @State private var askedToUnlock = false
    /// Set to open Read Again with its choice of fields.
    @State private var readingAgain: [SourceDocument] = []
    /// Why Private Cloud Compute can't be used now; nil when it can.
    @State private var cloudStatus: String?

    private func shown(_ fields: [DocumentField]) -> [DocumentField] {
        onlyUncertain ? fields.filter(\.needsReview) : fields
    }

    private func row(_ field: DocumentField) -> some View {
        FactRow(
            field: field, reveal: reveal, isSelected: selected == field.id,
            onReveal: { showNumbers() },
            onConfirm: { confirm(field, value: $0) },
            onEdit: { edit(field) },
            onCopy: { copy(field) }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.snappy) {
                selected = field.id
                // Show where it was read: open the preview if you'd collapsed it.
                if previewSize == .collapsed, field.spot != nil { previewSize = .medium }
            }
        }
        .accessibilityAddTraits(.isButton)
        .listRowBackground(selected == field.id ? Color.dsTintSoft : nil)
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

    var body: some View {
        PreviewSplit(size: $previewSize, hasFile: document.bookmark != nil) {
            PreviewPane(document: document, file: preview, highlight: selected.flatMap(page.field)?.spot, needsFaceID: page.needsFaceID, reveal: reveal) {
                showNumbers()
            }
            .overlay(alignment: .topTrailing) {
                Button("Hide Document", systemImage: "eye.slash") {
                    withAnimation(.snappy) { previewSize = .collapsed }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .padding(8)
            }
        } folded: {
            CollapsedPreviewBar(document: document, isLocked: page.needsFaceID && !reveal.isUnlocked) {
                withAnimation(.snappy) { previewSize = .medium }
            }
        } fields: {
            factList
        }
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        // The file and its fields fill the screen; the tab bar would cover the end of the list.
        .toolbar(.hidden, for: .tabBar)
        .screenCheck(reason: "Open \(document.title)")
        // Opening a document asks for Face ID once, which shows the file and every number together. They stay
        // shown until you leave the page or Dossier locks; editing or scanning from here isn't leaving.
        .task { unlockAutomatically() }
        .onChange(of: appLock.isLocked) { _, locked in
            if locked {
                reveal.hide()
                if page.needsFaceID { preview.close() }
                askedToUnlock = false
            } else {
                // Just unlocked the app: that check opens the document too, without asking again.
                unlockAutomatically()
            }
        }
        // A number that was edited or read again shows in full like the others.
        .onChange(of: page.numbers) { reveal.update(facts) }
        .onDisappear {
            guard !isPresentingOnTop else { return }
            reveal.hide()
            askedToUnlock = false
        }
        .alert("Couldn’t reveal", isPresented: Binding(get: { reveal.error != nil }, set: { if !$0 { reveal.error = nil } })) {
            Button("OK") { reveal.error = nil }
        } message: {
            Text(reveal.error ?? "")
        }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let editing {
                FactEditSheet(fact: editing.fact, value: editing.value, showsCrop: !editing.fact.cropNeedsFaceID || reveal.value(for: editing.fact) != nil) {
                    confirm(editing.fact, value: $0)
                }
            }
        }
        .overlay(alignment: .bottom) {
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
        .sensoryFeedback(.success, trigger: copied)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Read Again", systemImage: "arrow.clockwise") {
                        importer.reread(document, context: modelContext, preferPrivateCloud: usePrivateCloud)
                    }
                    if canEditFile {
                        Button("Edit Pages", systemImage: "square.grid.2x2") { withUnlock { isEditingPages = true } }
                    }
                    replaceMenu
                    if !document.dismissedFields.isEmpty {
                        Button("Restore Deleted Fields", systemImage: "arrow.uturn.backward") {
                            document.dismissedFields = []
                            importer.reread(document, context: modelContext, preferPrivateCloud: usePrivateCloud)
                        }
                    }
                    Divider()
                    Button("Remove from Vault", systemImage: "trash", role: .destructive) { removing = [document] }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .removeDocuments($removing, leavingScreen: true)
        .fullScreenCover(isPresented: $isEditingPages) { PageEditor(document: document) }
        .fullScreenCover(isPresented: $isScanningReplacement) {
            DocumentScanner(onPages: { pages in
                // A photo is never written over. The page knows what the file is long before you finish a scan.
                if file == nil { file = SourceFile(document.bookmark) }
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
        .sheet(isPresented: $showingMissing) { MissingSourceSheet(document: document) }
        .sheet(isPresented: $showingDecision) { DocumentDecisionSheet(document: document) }
        .sheet(isPresented: $isPlacing) { LibraryPlacementSheet(document: document) }
        .readAgainSheet($readingAgain)
        .task(id: document.bookmark) { file = await SourceFile.load(document.bookmark) }
        // Only the note on a document that was read on this iPhone needs it.
        .task(id: document.engine) {
            if document.engine == .onDevice { cloudStatus = await DocumentExtractor.checkPrivateCloud() }
        }
    }

    private var factList: some View {
        ScrollViewReader { proxy in
            factListContent
                .task(id: focus) {
                    guard let focus, let field = page.field(focus) else { return }
                    onlyUncertain = false
                    selected = field.id
                    if previewSize == .collapsed, field.spot != nil { previewSize = .medium }
                    // Let the list lay out its rows before scrolling to one.
                    try? await Task.sleep(for: .milliseconds(350))
                    withAnimation(.snappy) { proxy.scrollTo(field.id, anchor: .center) }
                }
        }
    }

    private var factListContent: some View {
        List {
            if let row = page.row {
                Section {
                    DocumentRow(row: row)
                    if document.state == .failed {
                        Button("Try again", systemImage: "arrow.clockwise") {
                            importer.reread(document, context: modelContext, preferPrivateCloud: usePrivateCloud)
                        }
                    }
                    if document.state == .awaitingDecision {
                        Button(document.decision == .duplicate ? "Choose which file to keep" : "Review the update", systemImage: "arrow.left.arrow.right") {
                            showingDecision = true
                        }
                    } else if document.sourceMissing {
                        Button("Attach a new file", systemImage: "paperclip") { showingMissing = true }
                    }
                }
            }

            if document.isReady, document.engine == .onDevice {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Read on this iPhone, so some fields may be missing.", systemImage: "iphone")
                            .font(.subheadline)
                        if usePrivateCloud {
                            Button(cloudStatus == nil ? "Read Again with the Cloud" : "Cloud not available now") {
                                importer.reread(document, context: modelContext, preferPrivateCloud: true)
                            }
                            .font(.subheadline.weight(.semibold))
                            .disabled(cloudStatus != nil || importer.isRunning)
                        }
                    }
                } footer: {
                    if let note = document.engineNote { Text(note) }
                }
            }

            Section {
                ForEach(shown(page.main)) { row($0) }
            } header: {
                StatusLine(isReady: document.isReady, check: page.strongestCheck, uncertainCount: page.uncertainCount, onlyUncertain: $onlyUncertain)
                    .textCase(nil)
            } footer: {
                if !page.isEmpty {
                    Text("Tap a field to see where it was read. Confirming a name, birth date or place of birth also confirms it on your other documents.")
                }
            }

            let asked = page.asked.filter { !onlyUncertain || $0.field?.needsReview == true }
            if !asked.isEmpty {
                Section {
                    ForEach(asked) { asked in
                        if let field = asked.field {
                            row(field)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(asked.name).font(.footnote).foregroundStyle(.secondary)
                                Text("Not found in this document").foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    Text(page.askedTitle)
                } footer: {
                    Text("Every field you asked for gets a row, in your order. Dossier never guesses a value that isn’t printed.")
                }
            }

            DocumentReminderRow(document: document, isSection: true)

            groups(page.sections)

            if !shown(page.details).isEmpty {
                Section("More details") {
                    ForEach(shown(page.details)) { row($0) }
                }
            }

            groups(page.family)

            if let placement = document.placement {
                Section {
                    LabeledContent("Name", value: placement.name)
                    LabeledContent("Folder", value: ([placement.person, placement.category, placement.folder]).joined(separator: " › "))
                    Button("Rename or Move", systemImage: "folder") { isPlacing = true }
                } header: {
                    Text("In your library")
                } footer: {
                    Text(document.placementIsYours
                        ? "You chose this name and folder, so Dossier keeps them."
                        : "Dossier chose this name and folder from what it read. Your file isn’t renamed or moved.")
                }
            }

            Section {
                LabeledContent("File", value: document.fileName)
                LabeledContent("Location", value: document.sourceMissing ? "Removed" : (file.map { $0.location ?? "Unknown" } ?? ""))
                LabeledContent("Pages read", value: "\(document.pageCount)")
                Button {
                    readingAgain = [document]
                } label: {
                    LabeledContent("Fields") {
                        HStack(spacing: 6) {
                            FieldTag(page.fieldSource, short: true)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                }
                .foregroundStyle(.primary)
                .disabled(document.bookmark == nil)
                LabeledContent("Read by", value: document.engine == .onDevice ? "This iPhone" : "Private Cloud Compute")
                if canEditFile {
                    Button("Edit Pages", systemImage: "square.grid.2x2") { withUnlock { isEditingPages = true } }
                }
                replaceMenu
                Button("Read again", systemImage: "arrow.clockwise") {
                    importer.reread(document, context: modelContext, preferPrivateCloud: usePrivateCloud)
                }
            } header: {
                Text("Source")
            } footer: {
                Text((document.engine == .onDevice ? (document.engineNote.map { "Read on this iPhone: \($0) " } ?? "") : "")
                    + "Fields opens the choice of your fields, a category rule or the default, and reads the file again. "
                    + (sourceIsPDF || !canEditFile
                    ? "Edit Pages saves your changes to the file. Replacing with a file you choose leaves the current file where it is."
                    : "This file is a photo. Editing or scanning saves a new PDF to iCloud Drive; the photo isn’t changed."))
            }

            Section {
                Button("Remove from Vault", role: .destructive) { removing = [document] }
                    .frame(maxWidth: .infinity)
            } footer: {
                Text("Dossier forgets what it read from this file. The file itself isn’t deleted.")
            }
        }
    }

    private func groups(_ groups: [DocumentPage.Group]) -> some View {
        ForEach(groups) { group in
            if !shown(group.fields).isEmpty {
                Section(group.title) {
                    ForEach(shown(group.fields)) { row($0) }
                }
            }
        }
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

    // MARK: Facts

    /// The facts in use. For what you do on the page, never for drawing it.
    private var facts: [Fact] { document.facts.filter { $0.status != .superseded } }

    /// The fact behind a field, or nil if the document was read again meanwhile.
    private func fact(_ field: DocumentField) -> Fact? {
        document.facts.first { $0.persistentModelID == field.id }
    }

    /// Shows the file and every number, after Face ID if it's needed.
    private func showNumbers(then: @escaping () -> Void = {}) {
        reveal.reveal(facts, reason: "Unlock \(document.title)", then: then)
    }

    /// Deletes a field and remembers it, so reading the document again doesn't bring it back.
    private func delete(_ field: DocumentField) {
        guard let fact = fact(field) else { return }
        if selected == field.id { selected = nil }
        let id = fact.fieldID
        if !document.dismissedFields.contains(id) { document.dismissedFields.append(id) }
        withAnimation { modelContext.delete(fact) }
        try? modelContext.save()
    }

    // MARK: Actions

    /// Something from this page is covering it (an editor, the scanner, a sheet), so it hasn't been left.
    private var isPresentingOnTop: Bool {
        isEditingPages || isScanningReplacement || isChoosingReplacement || replacementScan != nil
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

    private var sourceIsPDF: Bool { file?.isPDF ?? true }

    private var replaceMenu: some View {
        Menu {
            Button("Scan New Pages", systemImage: "doc.viewfinder") { isScanningReplacement = true }
            Button("Choose Another File", systemImage: "folder") { isChoosingReplacement = true }
        } label: {
            Label("Replace File", systemImage: "arrow.triangle.2.circlepath")
        }
    }

    /// The pages of a file that shows a number appear only after Face ID, like its preview.
    private func withUnlock(_ action: @escaping () -> Void) {
        if !page.needsFaceID || reveal.isUnlocked {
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
                importer.reread(document, context: modelContext, preferPrivateCloud: usePrivateCloud)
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
        guard let fact = fact(field) else { return }
        if !field.isNumber {
            editing = (fact, field.value ?? "")
        } else if let value = reveal.value(for: field) {
            editing = (fact, value)
        } else {
            showNumbers {
                if let value = reveal.value(for: field) { editing = (fact, value) }
            }
        }
    }

    private func copy(_ field: DocumentField) {
        guard let value = field.isNumber ? reveal.value(for: field) : field.value else { return }
        VaultReader.copy(value, sensitive: field.isNumber)
        copied = true
    }
}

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
            } else if isReady {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.dsTint)
                Text("Verified · \(check.summary)")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
