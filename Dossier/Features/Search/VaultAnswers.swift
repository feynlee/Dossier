import Foundation
import Observation
import SwiftData
import SwiftUI

/// Answers what you type in the Vault's search (see `VaultAnswer`).
///
/// The documents are read once, in short turns, when the search opens. Each answer is then worked out away from the
/// main actor, so typing never waits for one.
@Observable
final class VaultAnswers {
    /// The answer to what's typed. The last one stays until the next is there.
    private(set) var answer: VaultAnswer?
    /// Questions that your documents answer, to try: "My passport number". Nil until the documents are read.
    private(set) var examples: [String]?

    @ObservationIgnored private var documents: [SourceDocument] = []
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// Runs when the answers are ready: what's typed by then can be asked again.
    @ObservationIgnored private var whenReady: () -> Void = {}

    /// What one text asks for.
    struct Found: Equatable {
        var answer: VaultAnswer?
        /// The documents it names, and the ones that the answer is from. No document has the words "where is my
        /// passport" in it.
        var documents: Set<PersistentIdentifier> = []
    }

    // MARK: Reading

    /// The search opened, or documents changed meanwhile.
    func read(_ documents: [SourceDocument], whenReady: @escaping () -> Void) {
        let isOpen = !self.documents.isEmpty
        (self.documents, self.whenReady) = (documents, whenReady)
        // Reading files saves often: only the last save of a row starts this again.
        read(after: isOpen ? .milliseconds(400) : .zero)
    }

    private func read(after delay: Duration) {
        reading?.cancel()
        guard let context = documents.first?.modelContext else { return }
        reading = Task {
            defer { if !Task.isCancelled { reading = nil } }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let knowledge = await KnowledgeSnapshot.prepare(in: context) else { return }
            let examples = await Self.examples(in: knowledge)
            guard !Task.isCancelled, KnowledgeSnapshot.ready(in: context) != nil else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.examples = examples }
            whenReady()
        }
    }

    /// The search closed: nothing of your documents stays here.
    func end() {
        reading?.cancel()
        reading = nil
        whenReady = {}
        (documents, examples, answer) = ([], nil, nil)
    }

    // MARK: Answering

    /// What `query` asks for. Nothing until the documents are read: the search doesn't wait for that.
    func find(_ query: String) async -> Found {
        guard let context = documents.first?.modelContext else { return Found() }
        guard let knowledge = KnowledgeSnapshot.ready(in: context) else {
            // It was dropped: Dossier locked meanwhile, or iOS was short of memory.
            if reading == nil { read(after: .zero) }
            return Found()
        }
        let (answer, named) = await Self.find(query, in: knowledge)
        guard !Task.isCancelled else { return Found() }
        let open = answer.flatMap(withNumbers)
        let hashes = named.union(open?.facts.map(\.source.documentID) ?? [])
        return Found(answer: open, documents: hashes.isEmpty ? [] : Set(documents.lazy.filter { !$0.isGone && hashes.contains($0.contentHash) }.map(\.persistentModelID)))
    }

    /// Shows the answer, together with the documents that the search found.
    func show(_ found: Found) {
        guard found.answer != answer else { return }
        withAnimation(.spring(duration: 0.42, bounce: 0.2)) { answer = found.answer }
    }

    /// Where a tap on a fact goes: its document, at that field.
    func route(to fact: VaultFact) -> VaultRoute? {
        guard let document = document(fact.source.documentID) else { return nil }
        guard let stored = stored(fact) else { return .document(document.persistentModelID) }
        return .field(document: document.persistentModelID, fact: stored.persistentModelID)
    }

    @concurrent
    private static func find(_ query: String, in knowledge: Knowledge) async -> (VaultAnswer?, Set<String>) {
        (VaultAnswer.find(query, in: knowledge), VaultAnswer.documents(named: query, in: knowledge))
    }

    @concurrent
    private static func examples(in knowledge: Knowledge) async -> [String] {
        VaultAnswer.examples(in: knowledge)
    }

    // MARK: Numbers

    /// The facts don't have the numbers in them. Each comes along sealed, for the view that draws it.
    private func withNumbers(_ answer: VaultAnswer) -> VaultAnswer? {
        func withNumber(_ fact: VaultFact) -> VaultFact? {
            guard fact.isNumber else { return fact }
            guard let number = number(of: fact) else { return nil }
            var fact = fact
            fact.number = number
            return fact
        }
        return withNumber(answer.main).map { VaultAnswer(main: $0, others: answer.others.compactMap(withNumber)) }
    }

    private func number(of fact: VaultFact) -> SealedNumber? {
        if let stored = stored(fact) { return SealedNumber(sealed: stored.sealedValue, hint: stored.sealedHint) }
        // One that you corrected in Personal information is stored there.
        let edits = try? documents.first?.modelContext?.fetch(FetchDescriptor<ProfileOverride>())
        return edits?.first { KnowledgeValue.editedPrefix + $0.keyRaw == fact.factID }.map { SealedNumber(sealed: $0.sealedValue, hint: nil) }
    }

    private func document(_ hash: String) -> SourceDocument? {
        documents.first { !$0.isGone && $0.contentHash == hash }
    }

    private func stored(_ fact: VaultFact) -> Fact? {
        guard let parts = fact.factID?.split(separator: "|", maxSplits: 1), parts.count == 2 else { return nil }
        return document(String(parts[0]))?.facts.first { $0.fieldID == parts[1] }
    }
}
