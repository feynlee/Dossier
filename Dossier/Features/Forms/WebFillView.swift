import SwiftData
import SwiftUI
import UIKit
import WebKit

/// Choosing a website to fill: common applications, recent sites, or any address.
struct WebFillStart: View {
    @State private var address = ""
    @State private var opening: WebFillTarget?
    @State private var recent = WebFillHistory.recent
    @State private var confirmClear = false

    static let applications: [(name: String, detail: String, url: String)] = [
        ("US visa (DS-160)", "ceac.state.gov", "https://ceac.state.gov/genniv/"),
        ("ESTA", "esta.cbp.dhs.gov", "https://esta.cbp.dhs.gov/"),
        ("USCIS online account", "my.uscis.gov", "https://my.uscis.gov/"),
        ("US passport renewal", "travel.state.gov", "https://travel.state.gov/content/travel/en/passports/have-passport/renew-online.html"),
        ("I-94 records", "i94.cbp.dhs.gov", "https://i94.cbp.dhs.gov/"),
        ("Canada eTA", "canada.ca", "https://www.canada.ca/en/immigration-refugees-citizenship/services/visit-canada/eta/apply.html"),
        ("UK ETA", "gov.uk", "https://www.gov.uk/guidance/apply-for-an-electronic-travel-authorisation-eta"),
    ]

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Website address", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(openAddress)
                    if !address.isEmpty {
                        Button("Open", action: openAddress).fontWeight(.semibold)
                    }
                }
            } footer: {
                Text("Open an application and sign in as usual. On each page, tap Fill: Dossier enters what it knows, and you can undo or review it. You submit the form yourself.")
            }

            if !recent.isEmpty {
                Section("Recent") {
                    ForEach(recent, id: \.self) { url in
                        Button { opening = WebFillTarget(url: url) } label: {
                            Label(url.host() ?? url.absoluteString, systemImage: "clock")
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }

            Section("Applications") {
                ForEach(Self.applications, id: \.url) { app in
                    Button { opening = URL(string: app.url).map(WebFillTarget.init) } label: {
                        TileRow(symbol: "globe", badge: nil, title: app.name, subtitle: app.detail)
                    }
                    .foregroundStyle(.primary)
                }
            }

            Section {
                Button("Clear Website Data", role: .destructive) { confirmClear = true }
            } footer: {
                Text("Sign-ins and cookies from sites you open here stay in Dossier, separate from Safari. Only field labels are sent to Private Cloud Compute to match fields; your values never are.")
            }
        }
        .navigationTitle("Fill a Website")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { recent = WebFillHistory.recent }
        .fullScreenCover(item: $opening) { target in
            WebFillView(start: target.url)
        }
        .confirmationDialog("Clear website data?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Website Data", role: .destructive) {
                Task { await WebFillSession.clearWebsiteData() }
                WebFillHistory.clear()
                FormMemory.forgetAll()
                recent = []
            }
        } message: {
            Text("You’ll be signed out of sites opened in Dossier, and the fields Dossier learned on them are forgotten.")
        }
    }

    private func openAddress() {
        let text = address.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: text.contains("://") ? text : "https://\(text)") else { return }
        opening = WebFillTarget(url: url)
    }
}

struct WebFillTarget: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The browser: the site, with a Fill button that writes what Dossier knows in one tap. A bar then says what it did,
/// with Undo, and Review for checking the values, choosing others and attaching files. When the vault has details for
/// more people than you, a menu says whom the form is for.
struct WebFillView: View {
    let start: URL

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @Query private var documents: [SourceDocument]
    @Query private var overrides: [ProfileOverride]
    @AppStorage(Settings.usePrivateCloudKey) private var usePrivateCloud = true
    @State private var session = WebFillSession()
    @State private var catalog = FormCatalog(entries: [])
    /// Whose forms can be filled, you first, and whom `catalog` is for: nil for you.
    @State private var people: [String] = []
    @State private var other: String?
    /// Grows with each save of the vault.
    @State private var saves = 0
    @State private var note: WebFillNote?
    @State private var review: WebFillPlan?
    /// What you chose in the review. It goes in once the sheet is gone, so you see it happen.
    @State private var chosen: (items: [WebFillItem], files: [String: URL], page: Int)?
    @State private var fills = 0
    @State private var savingPage: Data?
    @State private var answer = ""
    @State private var addressText = ""
    @FocusState private var isEditingAddress: Bool

    var body: some View {
        NavigationStack {
            WebViewHost(webView: session.webView)
                .overlay {
                    if let error = session.loadError {
                        ContentUnavailableView("Can’t open the page", systemImage: "wifi.exclamationmark", description: Text(error))
                            .background(Color(uiColor: .systemBackground))
                    }
                }
                .overlay(alignment: .top) {
                    if session.isLoading {
                        ProgressView(value: session.progress).progressViewStyle(.linear).tint(Color.dsTint)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let note {
                        WebFillBar(note: note, canUndo: session.canUndo, onUndo: { Task { await undo() } }, onReview: { Task { await openReview() } }, onClose: { show(nil) })
                            .id(note.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            .task(id: note.id) { await hide(note) }
                    }
                }
                .toolbar { toolbar }
                .navigationBarTitleDisplayMode(.inline)
        }
        .sensoryFeedback(.success, trigger: fills)
        .task {
            session.onPageLoaded = {
                Task {
                    await update()
                    await session.countFillable(catalog: catalog)
                }
            }
            session.onFieldsChanged = { Task { await session.countFillable(catalog: catalog) } }
            session.open(start.absoluteString)
            UploadFiles.clear()
            await update()
        }
        .onChange(of: session.pageSite) { Task { await update() } }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves += 1 }
        // Someone can leave the vault, or join it, while a page is open.
        .task(id: saves) {
            guard saves > 0, (try? await Task.sleep(for: .seconds(1))) != nil, !session.isFilling, review == nil, chosen == nil,
                  people != VaultPeople.names(in: documents) else { return }
            await update()
        }
        .onDisappear { session.close() }
        .onChange(of: session.isLoading) { _, isLoading in
            // You've gone on to another page. A site that loads right after a fill does it because of that.
            if isLoading, let note, note.date.timeIntervalSinceNow < -2 { show(nil) }
        }
        // The site's own dialogs. A button's action can come after the binding is set, so that waits for it.
        .alert(session.site.isEmpty ? "This page" : session.site, isPresented: Binding(get: { session.dialog != nil }, set: { if !$0 { Task { @MainActor in session.answer(nil) } } }), presenting: session.dialog) { dialog in
            if case .text = dialog.kind { TextField("Answer", text: $answer) }
            if dialog.kind != .message { Button("Cancel", role: .cancel) { session.answer(nil) } }
            Button("OK") { session.answer(answer) }
        } message: { dialog in
            Text(dialog.message)
        }
        .onChange(of: session.dialog?.id) {
            if case .text(let text) = session.dialog?.kind { answer = text } else { answer = "" }
        }
        // A site's upload field opens Dossier's own picker.
        .sheet(item: Binding(get: { session.upload }, set: { if $0 == nil { session.finishUpload(nil) } })) { request in
            UploadPicker(request: request) { urls in session.finishUpload(urls) }
        }
        .sheet(item: $review, onDismiss: fillChosen) { plan in
            WebFillReview(plan: plan, catalog: catalog) { items, files in
                chosen = (items, files, plan.page)
                review = nil
            }
        }
        .sheet(isPresented: Binding(get: { savingPage != nil }, set: { if !$0 { savingPage = nil } })) {
            if let pdf = savingPage {
                SavePDFSheet(
                    title: "Save Page",
                    previews: [],
                    suggestedName: session.title.isEmpty ? "Web page" : session.title,
                    makePDF: { pdf }
                ) { file, folder in
                    savingPage = nil
                    // The unlock screen can't come up over this one.
                    let added = importer.add([file], within: folder, holdsExtra: false, context: modelContext, preferPrivateCloud: usePrivateCloud)
                    show(WebFillNote(added > 0 ? "Saved to your vault" : "Saved to iCloud Drive only. Your free documents are used."))
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Done") { dismiss() }
        }
        ToolbarItem(placement: .principal) {
            TextField("Website address", text: $addressText)
                .focused($isEditingAddress)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .multilineTextAlignment(isEditingAddress ? .leading : .center)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                .onSubmit { session.open(addressText) }
                .onChange(of: isEditingAddress) { _, editing in
                    addressText = editing ? (session.url?.absoluteString ?? "") : (session.url?.host() ?? "")
                }
                .onChange(of: session.url) { _, url in
                    if !isEditingAddress { addressText = url?.host() ?? "" }
                }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button(session.hasFilled ? "Review Fields" : "Review Before Filling", systemImage: "checklist") {
                    Task { await openReview() }
                }
                .disabled(session.isFilling)
                if session.canUndo {
                    Button("Undo Fill", systemImage: "arrow.uturn.backward") { Task { await undo() } }
                }
                Divider()
                Button("Reload", systemImage: "arrow.clockwise") { session.webView.reload() }
                Button("Save Page to Vault", systemImage: "square.and.arrow.down") {
                    Task { savingPage = await session.pagePDF() }
                }
                if let url = session.url {
                    Link(destination: url) { Label("Open in Safari", systemImage: "safari") }
                }
                Divider()
                Button("Forget Matches for This Site", systemImage: "arrow.counterclockwise") {
                    FormMemory.forget(site: session.site)
                    show(WebFillNote("Dossier will match this site’s fields afresh"))
                    Task { await session.countFillable(catalog: catalog) }
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Back", systemImage: "chevron.backward") { session.webView.goBack() }
                .disabled(!session.canGoBack)
            Button("Forward", systemImage: "chevron.forward") { session.webView.goForward() }
                .disabled(!session.canGoForward)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        if people.count > 1 {
            ToolbarItem(placement: .bottomBar) { personMenu }
            ToolbarSpacer(.fixed, placement: .bottomBar)
        }
        ToolbarItem(placement: .bottomBar) {
            Button {
                Task { await fillPage() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isReviewNext ? "checklist" : "wand.and.sparkles")
                    Text(fillLabel)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                .fontWeight(.semibold)
                .padding(.horizontal, 6)
                .opacity(session.isFilling ? 0 : 1)
                .overlay { if session.isFilling { ProgressView() } }
                .animation(.snappy, value: session.fillableCount)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.dsTintFill)
            // A slow page can be filled as soon as its fields show.
            .disabled(session.isFilling || (session.isLoading && session.fillableCount == 0))
        }
    }

    /// Everything Dossier knows is on the page: the button opens the review.
    private var isReviewNext: Bool { session.hasFilled && session.fillableCount == 0 }

    private var fillLabel: String {
        let count = session.fillableCount
        if count == 0, isReviewNext { return "Review" }
        let fill = count > 0 ? "Fill \(count)" : "Fill"
        return other.map { "\(fill) for \($0)" } ?? fill
    }

    // MARK: Whom it's for

    private var personMenu: some View {
        let name = other ?? people.first ?? ""
        return Menu {
            Picker("Filling for", selection: Binding(get: { name }, set: { chosen in Task { await choose(chosen) } })) {
                ForEach(people, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "person")
                Text(name).lineLimit(1)
            }
            .font(.subheadline)
        }
        .disabled(session.isFilling)
        .accessibilityLabel("Filling for: \(name)")
        .accessibilityIdentifier("fill for")
    }

    private func choose(_ name: String) async {
        WebFillChoice.choose(name == people.first ? nil : name, for: session.pageSite)
        show(nil)
        await update()
    }

    /// Reads who is in the vault, and builds the catalog of this site's person. When that's someone else than before,
    /// what's on the page is taken back first. False when the person chosen for this site has left the vault.
    @discardableResult
    private func update() async -> Bool {
        people = VaultPeople.names(in: documents)
        let (name, isGone) = WebFillChoice.person(for: session.pageSite, among: people)
        let isSwitch = name != other
        other = name
        catalog = catalog(for: name)
        if isSwitch {
            await session.takeBack()
            await session.countFillable(catalog: catalog)
        }
        if isGone { show(WebFillNote("Now filling for you", symbol: "person.crop.circle")) }
        return !isGone
    }

    /// Yours, or what someone else's own documents say. Never a mix.
    private func catalog(for name: String?) -> FormCatalog {
        guard let name else { return FormCatalog.build(documents: documents, overrides: overrides) }
        return VaultPeople(documents: documents, overrides: overrides).catalog(for: name)
    }

    // MARK: Filling

    /// One tap: fills what Dossier knows. When that's nothing, the review opens, where Dossier asks the model and you
    /// can choose.
    private func fillPage() async {
        // You asked for someone who is gone: nothing goes in until you've seen that.
        guard await update() else { return }
        let result = await session.fillPage(from: catalog)
        if result.isEmpty { await openReview() } else { show(WebFillNote(result, for: other)) }
    }

    private func openReview() async {
        guard await update() else { return }
        let plan = await session.plan(for: catalog)
        guard !plan.fields.isEmpty else {
            show(WebFillNote("There are no fields on this page", symbol: "rectangle.dashed"))
            return
        }
        show(nil)
        review = plan
    }

    private func fillChosen() {
        guard let chosen else { return }
        self.chosen = nil
        guard chosen.page == session.page else {
            show(WebFillNote("The page has changed, so nothing was filled", symbol: "exclamationmark.circle"))
            return
        }
        Task { show(WebFillNote(await session.fill(chosen.items, attaching: chosen.files, on: chosen.page, from: catalog), for: other)) }
    }

    private func undo() async {
        let count = await session.undo()
        show(WebFillNote(count > 0 ? "Undone" : "The page has changed, so there’s nothing to undo", symbol: "arrow.uturn.backward.circle.fill"))
        await session.countFillable(catalog: catalog)
    }

    // MARK: The bar

    private func show(_ note: WebFillNote?) {
        guard note != nil || self.note != nil else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .snappy(duration: 0.35)) { self.note = note }
        guard let note else { return }
        if note.isFill, !note.isWarning { fills += 1 }
        UIAccessibility.post(notification: .announcement, argument: note.spoken)
    }

    /// Notes go by themselves. With VoiceOver they wait for you, because it takes longer to get to them.
    private func hide(_ note: WebFillNote) async {
        guard !voiceOverEnabled || !note.isFill, (try? await Task.sleep(for: .seconds(note.isFill ? 10 : 4))) != nil else { return }
        if self.note?.id == note.id { show(nil) }
    }
}

/// Hosts the session's web view.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: The bar

/// What the bar over the page says: "Filled 21 fields", and what's left.
struct WebFillNote: Identifiable, Equatable {
    let id = UUID()
    let date = Date.now
    var symbol = "checkmark.circle.fill"
    var title: String
    var details = ""
    /// What to do about rows the page has no room for.
    var hint = ""
    /// It follows a fill: Undo and Review show.
    var isFill = false
    var isWarning = false

    var spoken: String { [title, details, hint].filter { !$0.isEmpty }.joined(separator: ". ") }

    init(_ title: String, symbol: String = "checkmark.circle.fill") {
        self.title = title
        self.symbol = symbol
    }

    /// `name` is whom it was filled for, when that isn't you.
    init(_ result: WebFillResult, for name: String? = nil) {
        func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number) \(number == 1 ? one : many)" }
        isFill = true
        if result.filled > 0 {
            title = "Filled \(count(result.filled, "field", "fields"))" + (name.map { " for \($0)" } ?? "")
        } else if result.attached > 0 {
            title = "Attached \(count(result.attached, "file", "files"))"
        } else {
            title = result.refused > 0 ? "This site didn’t take the values" : "Nothing filled"
            isWarning = true
            symbol = "exclamationmark.triangle.fill"
        }
        let parts = [
            result.filled > 0 && result.attached > 0 ? "\(count(result.attached, "file", "files")) attached" : nil,
            result.uploads > 0 ? "\(count(result.uploads, "file", "files")) to attach" : nil,
            result.filled > 0 && result.refused > 0 ? "\(result.refused) didn’t take a value" : nil,
            result.numbers > 0 ? "\(count(result.numbers, "number needs", "numbers need")) Face ID" : nil,
            result.left > 0 ? "\(result.left) left for you" : nil,
        ]
        details = parts.compactMap { $0 }.joined(separator: " · ")
        let rows = result.remaining.sorted { $0.key < $1.key }.map { "\($0.value) more \($0.key.lowercased())" }
        if !rows.isEmpty { hint = "For \(rows.formatted(.list(type: .and))), use the site’s Add button, then tap Fill." }
    }
}

/// The bar over the bottom of the page. Swipe it down to close it.
struct WebFillBar: View {
    let note: WebFillNote
    let canUndo: Bool
    let onUndo: () -> Void
    let onReview: () -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                Image(systemName: note.symbol)
                    .font(.title3)
                    .foregroundStyle(note.isWarning ? Color.dsWarning : Color.dsTint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title).font(.subheadline.weight(.semibold))
                    if !note.details.isEmpty { Text(note.details).font(.footnote).foregroundStyle(.secondary) }
                    if !note.hint.isEmpty { Text(note.hint).font(.footnote).foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: note.isFill ? .infinity : nil, alignment: .leading)
            if note.isFill {
                HStack(spacing: 6) {
                    if canUndo {
                        Button("Undo", action: onUndo).buttonStyle(.borderless)
                            .padding(.horizontal, 8)
                    }
                    Button("Review", action: onReview)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
                .font(.subheadline.weight(.semibold))
                .tint(Color.dsTint)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, note.isFill ? 10 : 18)
        .padding(.vertical, 11)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .gesture(DragGesture(minimumDistance: 12).onEnded { if $0.translation.height > 16 { onClose() } })
        .accessibilityAction(.escape, onClose)
    }
}

// MARK: Review

/// What goes in each field of the page, and what's there already. Change any value; Dossier remembers the change for
/// this site. The fields its rules don't know are the model's guesses, to check first.
struct WebFillReview: View {
    let plan: WebFillPlan
    let catalog: FormCatalog
    let onFill: ([WebFillItem], [String: URL]) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(Settings.usePrivateCloudKey) private var usePrivateCloud = true
    @State private var matches: [String: FieldMatch]
    /// Fields that stay as they are: the ones you turn off, and those that hold something, unless you say so.
    @State private var skipped: Set<String>
    /// Fields you chose for here.
    @State private var decided: Set<String> = []
    @State private var files: [String: URL] = [:]
    @State private var choosingFor: FieldDescriptor?
    @State private var upload: UploadRequest?
    @State private var isAsking = false

    init(plan: WebFillPlan, catalog: FormCatalog, onFill: @escaping ([WebFillItem], [String: URL]) -> Void) {
        self.plan = plan
        self.catalog = catalog
        self.onFill = onFill
        _matches = State(initialValue: plan.matches)
        _skipped = State(initialValue: Set(plan.fields.filter { !$0.currentValue.isEmpty }.map(\.id)))
    }

    var body: some View {
        let page = current
        let items = page.items(in: catalog)
        let matched = Set(items.map(\.field.id))
        let isThere = { (item: WebFillItem) in !item.field.currentValue.isEmpty && !decided.contains(item.field.id) }
        let isGuess = { (item: WebFillItem) in matches[item.field.id]?.source == .model }
        let uploads = plan.fields.filter { $0.inputType == "file" }
        let known = items.filter { !isThere($0) && !isGuess($0) }
        let guesses = items.filter { !isThere($0) && isGuess($0) }
        let onPage = items.filter(isThere)
        let left = plan.fields.filter { $0.inputType != "file" && !matched.contains($0.id) && ($0.currentValue.isEmpty || decided.contains($0.id)) }
        let chosen = items.filter { !skipped.contains($0.field.id) }

        NavigationStack {
            List {
                if !uploads.isEmpty {
                    Section("Files to attach") {
                        ForEach(uploads) { uploadRow($0) }
                    }
                }
                if !known.isEmpty {
                    Section {
                        ForEach(known, id: \.field.id) { row($0) }
                    } header: {
                        Text("Dossier will enter")
                    } footer: {
                        Text("Tap a field to choose a different value.")
                    }
                }
                if !guesses.isEmpty || isAsking {
                    Section {
                        ForEach(guesses, id: \.field.id) { row($0) }
                        if isAsking {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Looking at the other fields…").foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("Check these")
                    } footer: {
                        if !guesses.isEmpty { Text("Dossier isn’t sure about these. Once you’ve filled them here, it fills them on this site in one tap.") }
                    }
                }
                let remaining = page.remaining(in: catalog).sorted { $0.key < $1.key }
                if !remaining.isEmpty {
                    Section {
                        ForEach(remaining, id: \.key) { name, count in
                            Label("\(count) more \(name.lowercased()) after these", systemImage: "rectangle.stack.badge.plus")
                        }
                    } footer: {
                        Text("Use the site’s Add button for another entry, then tap Fill again: Dossier continues where it left off.")
                    }
                }
                if !left.isEmpty {
                    Section {
                        ForEach(left) { field in
                            Button { choosingFor = field } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name(of: field)).foregroundStyle(.primary).lineLimit(2)
                                    if !field.context.isEmpty { Text(field.context).font(.caption).foregroundStyle(.tertiary).lineLimit(1) }
                                }
                            }
                        }
                    } header: {
                        Text("Left for you")
                    } footer: {
                        Text("Questions, declarations and anything Dossier doesn’t know. Tap one to fill it from your values.")
                    }
                }
                if !onPage.isEmpty {
                    Section {
                        ForEach(onPage, id: \.field.id) { row($0) }
                    } header: {
                        Text("On the page")
                    } footer: {
                        Text("Tap a field to choose a different value. Turn one on to replace what’s there.")
                    }
                }
            }
            .navigationTitle(plan.site.isEmpty ? "Review" : plan.site)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(chosen.isEmpty && files.isEmpty ? "Done" : "Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                if !chosen.isEmpty || !files.isEmpty {
                    Button { fill(chosen) } label: {
                        Text(fillTitle(chosen.count)).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color.dsTintFill)
                    .padding()
                    .background(.bar)
                }
            }
            .sheet(item: $choosingFor) { field in
                SlotPicker(catalog: catalog, current: matches[field.id]?.slot) { choose($0, for: field) }
            }
            .sheet(item: $upload) { request in
                UploadPicker(request: request) { urls in
                    request.finish(urls)
                    upload = nil
                }
            }
        }
        .task { await ask() }
    }

    /// The page with the values as you've chosen them.
    private var current: WebFillPlan {
        var page = plan
        page.matches = matches
        return page
    }

    /// The model's guesses for the empty fields that the rules don't know. Only labels are sent. Fields you told
    /// Dossier to leave alone aren't.
    private func ask() async {
        let memory = FormMemory.matches(for: plan.site)
        let rest = plan.fields.filter { matches[$0.id] == nil && $0.inputType != "file" && $0.currentValue.isEmpty && memory[$0.memoryKey] == nil }
        guard !rest.isEmpty else { return }
        isAsking = true
        let guesses = await FieldAssistant().suggest(for: rest, slots: catalog.slots, preferPrivateCloud: usePrivateCloud)
        withAnimation {
            isAsking = false
            for (id, match) in guesses where !decided.contains(id) { matches[id] = match }
        }
    }

    private func choose(_ slot: String?, for field: FieldDescriptor) {
        FormMemory.remember(slot, for: field, on: plan.site)
        withAnimation {
            matches[field.id] = slot.map { FieldMatch(slot: $0, part: FormMatcher.datePart(field), source: .you) }
            decided.insert(field.id)
            if slot != nil { skipped.remove(field.id) }
        }
    }

    private func fill(_ items: [WebFillItem]) {
        // You've checked these, so next time they go in with the others.
        for item in items where matches[item.field.id]?.source == .model { FormMemory.remember(item.entry.slot, for: item.field, on: plan.site) }
        onFill(items, files)
    }

    private func fillTitle(_ fields: Int) -> String {
        let attach = files.count == 1 ? "Attach 1 File" : "Attach \(files.count) Files"
        guard fields > 0 else { return attach }
        let fill = fields == 1 ? "Fill 1 Field" : "Fill \(fields) Fields"
        return files.isEmpty ? fill : "\(fill), \(attach)"
    }

    private func name(of field: FieldDescriptor) -> String { field.label.isEmpty ? "Unlabeled field" : field.label }

    // MARK: Rows

    private func row(_ item: WebFillItem) -> some View {
        let field = item.field
        // What's on the page now, until you choose something else.
        let isThere = !field.currentValue.isEmpty && !decided.contains(field.id)
        let isSame = isThere && item.isOnPage(in: catalog)
        let value = item.shown(in: catalog)
        return HStack(spacing: 12) {
            Button { choosingFor = field } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name(of: field)).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    Text(isThere && !item.entry.isSensitive ? field.currentValue : value)
                        .font(item.entry.isSensitive || item.entry.kind == .date ? .dsFieldValue : .body)
                        .foregroundStyle(.primary)
                    if isThere, !isSame {
                        Text(item.entry.isSensitive ? "The page has another number" : "Dossier has “\(value)”").font(.caption).foregroundStyle(.secondary)
                    } else if item.entry.group != "You" {
                        Text(item.entry.group).font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isSame {
                Image(systemName: "checkmark").foregroundStyle(Color.dsTint).accessibilityLabel("Filled")
            } else {
                Toggle("Fill \(name(of: field))", isOn: Binding(get: { !skipped.contains(field.id) }, set: { if $0 { skipped.remove(field.id) } else { skipped.insert(field.id) } }))
                    .labelsHidden()
            }
        }
    }

    private func uploadRow(_ field: FieldDescriptor) -> some View {
        let file = files[field.id]
        return HStack(spacing: 12) {
            Button {
                upload = UploadRequest(label: field.label, accept: field.accept, allowsMultiple: false) { urls in
                    if let url = urls?.first { files[field.id] = url }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name(of: field)).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    if let name = file?.lastPathComponent ?? (field.currentValue.isEmpty ? nil : field.currentValue) {
                        Text(name).foregroundStyle(.primary)
                    } else {
                        Text("Choose a file").foregroundStyle(Color.dsTint)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if file != nil {
                Button("Don’t Attach", systemImage: "xmark.circle.fill") { files[field.id] = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            } else if !field.currentValue.isEmpty {
                Image(systemName: "checkmark").foregroundStyle(Color.dsTint).accessibilityLabel("Attached")
            }
        }
    }
}

/// Choosing which of your values a field takes, or none.
struct SlotPicker: View {
    let catalog: FormCatalog
    let current: String?
    let onChoose: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var groups: [(name: String, entries: [FormEntry])] {
        let shown = catalog.entries.filter { $0.row == nil || $0.row == 0 }
            .filter { search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) || $0.group.localizedCaseInsensitiveContains(search) }
        var order: [String] = []
        var grouped: [String: [FormEntry]] = [:]
        for entry in shown {
            let name = entry.row == nil ? entry.group : entry.group.replacingOccurrences(of: " 1", with: "s")
            if grouped[name] == nil { order.append(name) }
            grouped[name, default: []].append(entry)
        }
        return order.map { ($0, grouped[$0]!) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("None of My Values", systemImage: "nosign") { choose(nil) }
                }
                ForEach(groups, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.entries) { entry in
                            Button { choose(entry.slot) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.label).foregroundStyle(.primary)
                                        Text(preview(entry)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if entry.slot == current { Image(systemName: "checkmark").foregroundStyle(Color.dsTint) }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search your values")
            .navigationTitle("Choose a Value")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    /// The value itself, or the last digits of a number.
    private func preview(_ entry: FormEntry) -> String {
        entry.isSensitive ? entry.masked ?? "•••• ••" : catalog.value(of: entry, context: nil) ?? ""
    }

    private func choose(_ slot: String?) {
        onChoose(slot)
        dismiss()
    }
}
