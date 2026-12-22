import SwiftData
import SwiftUI

/// The Vault's search. It reads the documents once, in short turns, and then finds what you type away from the
/// main actor, so typing never waits for it.
@Observable
final class VaultSearch {
    private(set) var isOpen = false
    /// What you type. Only the search field reads it, so a letter draws the field and nothing else. The Vault draws
    /// again when there are results.
    var text = ""
    /// The documents found for what's typed. Nil when nothing is typed, and until the first results are there:
    /// what was on screen stays for that moment.
    private(set) var found: Set<PersistentIdentifier>?
    /// Grows when documents change while you search, and the search then runs again.
    private(set) var changes = 0
    /// The answer to what's typed, which goes on top of the documents.
    let answers = VaultAnswers()

    @ObservationIgnored private var documents: [SourceDocument] = []
    @ObservationIgnored private var making: Task<SearchText, Never>?

    /// The documents to search.
    func update(_ documents: [SourceDocument]) {
        self.documents = documents
        documentsChanged()
    }

    /// Something was saved: what the search read may be old.
    func documentsChanged() {
        guard isOpen else { return }
        dropText()
        readAnswers()
        changes += 1
    }

    /// The search field opened. The text gets ready now, so that the first letter already finds something.
    func begin() {
        isOpen = true
        readAnswers()
        Task { _ = await text() }
    }

    /// What's typed by then is searched again when the answers are ready.
    private func readAnswers() {
        answers.read(documents) { [weak self] in self?.changes += 1 }
    }

    /// The field closed: the text of your documents goes, and the Vault shows everything again.
    func end() {
        isOpen = false
        text = ""
        dropText()
        answers.end()
        found = nil
    }

    /// Finds the documents for `query`. Cancel its task when something else is typed.
    func find(_ query: String) async {
        guard !query.isEmpty else {
            found = nil
            answers.show(VaultAnswers.Found())
            return
        }
        // Letters typed one right after the other are searched once. The first one doesn't wait.
        if found != nil { try? await Task.sleep(for: .milliseconds(80)) }
        guard !Task.isCancelled else { return }
        let mark = Speed.start(.search)
        defer { mark.end() }
        let text = await text()
        guard !Task.isCancelled else { return }
        let answered = await answers.find(query)
        let found = await text.documents(with: query).union(answered.documents)
        guard !Task.isCancelled else { return }
        answers.show(answered)
        if found != self.found { self.found = found }
    }

    // MARK: The text

    /// The text of the documents: from memory, or made now. Searches that come while it's being made wait for
    /// the same one.
    private func text() async -> SearchText {
        if let text = VaultReader.searchText { return text }
        let making = making ?? Task { await Self.makeText(of: documents) }
        self.making = making
        let text = await making.value
        // Not when the documents changed meanwhile, or the search ended.
        if self.making == making {
            self.making = nil
            VaultReader.keep(text)
        }
        return text
    }

    private static func makeText(of documents: [SourceDocument]) async -> SearchText {
        var sources: [SearchText.Source] = []
        var turns = ShortTurns()
        for document in documents {
            await turns.pause()
            if Task.isCancelled { break }
            if !document.isGone { sources.append(SearchText.Source(document)) }
        }
        return await SearchText.make(sources)
    }

    private func dropText() {
        making?.cancel()
        making = nil
        VaultReader.dropSearchText()
    }
}

// MARK: The field

/// How far you pulled the Vault down past its top. Only the search field follows it.
@Observable
final class SearchPull {
    fileprivate(set) var distance: CGFloat = 0

    /// Past this, the search opens.
    static let toOpen: CGFloat = 70

    /// Keeps the distance up to date. True when you pulled far enough.
    func update(_ distance: CGFloat) -> Bool {
        let distance = max(distance, 0)
        if self.distance != distance { self.distance = distance }
        return distance > Self.toOpen
    }
}

/// The Vault's search field. It comes out from under the title when you pull the Vault down, and then takes the
/// title's place, with the keyboard up.
struct VaultSearchBar: View {
    @Bindable var search: VaultSearch
    let pull: SearchPull
    let metrics: VaultMetrics
    let stage: VaultStage
    /// The return key.
    let onSubmit: () -> Void

    @FocusState private var isFocused: Bool

    /// Another letter, or a change to the documents, searches again.
    private struct Request: Equatable {
        var query: String
        var changes: Int
    }

    var body: some View {
        // A document that opened from the search covers it. The search is still there when you come back.
        let isOn = search.isOpen && !stage.isOpen
        let query = search.text.trimmingCharacters(in: .whitespaces)
        HStack(spacing: 10) {
            field(isOn: isOn)
            if search.isOpen {
                Button { withAnimation(.snappy) { search.end() } } label: { Label("Cancel", systemImage: "xmark") }
                    .glassCircle()
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .frame(width: metrics.width, height: VaultMetrics.barHeight)
        .frame(width: metrics.screen.width)
        .opacity(isOn ? 1 : search.isOpen ? 0 : min(max((pull.distance - 14) / 40, 0), 1))
        .offset(y: metrics.top + (search.isOpen ? 0 : pull.distance))
        .allowsHitTesting(isOn)
        .accessibilityHidden(!isOn)
        .task(id: Request(query: query, changes: search.changes)) { if search.isOpen { await search.find(query) } }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in search.documentsChanged() }
    }

    private static let prompt = "Search documents and facts"

    private func field(isOn: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            if isOn {
                TextField(Self.prompt, text: $search.text)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(onSubmit)
                    .accessibilityAddTraits(.isSearchField)
                    // Coming back from a document, you look at what was found. The keyboard would cover it.
                    .onAppear { isFocused = search.text.isEmpty }
            } else {
                // While you pull, and under a document that is open. VoiceOver finds a text field also when it's hidden.
                Text(search.text.isEmpty ? Self.prompt : search.text)
                    .foregroundStyle(search.text.isEmpty ? AnyShapeStyle(.placeholder) : AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isOn, !search.text.isEmpty {
                Button {
                    search.text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, -14)
                .accessibilityLabel("Clear text")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}
