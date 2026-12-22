import SwiftData
import SwiftUI

/// The Vault's search. It reads the documents once, in short turns, and then finds what you type away from the
/// main actor, so typing never waits for it.
@Observable
final class VaultSearch {
    /// The documents found for what's typed. Nil when nothing is typed, and until the first results are there:
    /// what was on screen stays for that moment.
    private(set) var found: Set<PersistentIdentifier>?
    /// Grows when documents change while you search, and the search then runs again.
    private(set) var changes = 0
    /// The answer to what's typed, which goes on top of the documents.
    let answers = VaultAnswers()

    @ObservationIgnored private var documents: [SourceDocument] = []
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var making: Task<SearchText, Never>?

    /// The documents to search.
    func update(_ documents: [SourceDocument]) {
        self.documents = documents
        documentsChanged()
    }

    /// Something was saved: what the search read may be old.
    func documentsChanged() {
        guard isOn else { return }
        dropText()
        readAnswers()
        changes += 1
    }

    /// The search field opened. The text gets ready now, so that the first letter already finds something.
    func begin() {
        isOn = true
        readAnswers()
        Task { _ = await text() }
    }

    /// What's typed by then is searched again when the answers are ready.
    private func readAnswers() {
        answers.read(documents) { [weak self] in self?.changes += 1 }
    }

    /// The field closed: the text of your documents goes, and the Vault shows everything again.
    func end() {
        isOn = false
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

/// The Vault's search field. It's hidden above the wallet until you tap Search or pull the Vault down.
///
/// What you type is state of this modifier, so a letter draws the field and nothing else. The Vault draws again
/// when `search` has results.
struct VaultSearchField: ViewModifier {
    let search: VaultSearch
    /// Folder names to jump to from an empty search.
    let suggestions: [String]
    /// Whether pulling the Vault down well past its top opens the field.
    let opensWhenPulled: Bool

    @State private var text = ""
    /// Set by the search button, or by pulling the Vault down.
    @State private var isPresented = false
    /// The field has the keyboard: set with `isPresented` when you pull down.
    @FocusState private var isFocused: Bool

    private var isSearching: Bool { isPresented || !text.isEmpty }

    /// Another letter, or a change to the documents, searches again.
    private struct Request: Equatable {
        var query: String
        var changes: Int
    }

    func body(content: Content) -> some View {
        let query = text.trimmingCharacters(in: .whitespaces)
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < -70
            } action: { _, isPulled in
                if isPulled, opensWhenPulled, !isPresented {
                    isPresented = true
                    isFocused = true
                }
            }
            .searchable(text: $text, isPresented: $isPresented, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search documents and facts")
            .searchFocused($isFocused)
            .searchSuggestions {
                if text.isEmpty {
                    ForEach(search.answers.examples, id: \.self) { question in
                        Label(question, systemImage: "text.magnifyingglass").searchCompletion(question)
                    }
                    ForEach(suggestions, id: \.self) { name in
                        Label(name, systemImage: "folder").searchCompletion(name)
                    }
                }
            }
            .onChange(of: isSearching) { _, isSearching in
                if isSearching { search.begin() } else { search.end() }
            }
            .task(id: Request(query: query, changes: search.changes)) { await search.find(query) }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in search.documentsChanged() }
    }
}
