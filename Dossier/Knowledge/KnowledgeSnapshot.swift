import Foundation
import LocalAuthentication
import SwiftData

/// Reads the vault into the knowledge layer's plain snapshots. Non-sensitive values are opened with the vault
/// key; sensitive ones stay sealed and only their last four characters and fingerprint come along.
enum KnowledgeSnapshot {
    /// The facts as they were put together last, for the questions that come next. They hold ordinary values
    /// in the clear, so `VaultReader` keeps them, and drops them, with the other open values.
    struct Kept {
        let knowledge: Knowledge
        fileprivate let saves: Int
        fileprivate let context: ObjectIdentifier

        /// Nothing was saved or changed since, and it's still the same day.
        fileprivate func isCurrent(in context: ModelContext, today: SimpleDate) -> Bool {
            self.context == ObjectIdentifier(context) && saves == VaultSaves.count && knowledge.today == today && !context.hasChanges
        }
    }

    static func documents(_ sources: [SourceDocument], overrides: [ProfileOverride] = []) -> [KnowledgeDocument] {
        // One that waits to be read again counts with its last reading, or the document before it would answer.
        var documents = sources.filter { !$0.isGone && $0.hasBeenRead }.map { document($0) }
        if let edited = edits(overrides) { documents.append(edited) }
        return documents
    }

    static func knowledge(in context: ModelContext, today: SimpleDate = .today) throws -> Knowledge {
        if let kept = VaultReader.knowledge, kept.isCurrent(in: context, today: today) { return kept.knowledge }
        let sources = try context.fetch(FetchDescriptor<SourceDocument>())
        let overrides = try context.fetch(FetchDescriptor<ProfileOverride>())
        // Siri asks while Dossier isn't on screen, so the vault key stays in memory only for this read.
        let documents = VaultKeys.shared.keepingStandardKey { documents(sources, overrides: overrides) }
        let knowledge = KnowledgeBuilder.build(documents, today: today)
        keep(knowledge, of: context)
        return knowledge
    }

    /// The facts, if they were put together already and nothing changed since.
    static func ready(in context: ModelContext) -> Knowledge? {
        VaultReader.knowledge.flatMap { $0.isCurrent(in: context, today: .today) ? $0.knowledge : nil }
    }

    /// The same as `knowledge(in:)`, but the documents are read in short turns, and the facts are put together
    /// away from the main actor. Do this before something asks for them, and they are there at once.
    ///
    /// Nil when the task was cancelled, or when something was saved meanwhile.
    static func prepare(in context: ModelContext, today: SimpleDate = .today) async -> Knowledge? {
        if let kept = VaultReader.knowledge, kept.isCurrent(in: context, today: today) { return kept.knowledge }
        guard let sources = try? context.fetch(FetchDescriptor<SourceDocument>()),
              let overrides = try? context.fetch(FetchDescriptor<ProfileOverride>()) else { return nil }
        var documents: [KnowledgeDocument] = []
        var turns = VaultTurns()
        for source in sources {
            guard await turns.pause() else { return nil }
            if !source.isGone, source.hasBeenRead { documents.append(document(source)) }
        }
        if let edited = edits(overrides) { documents.append(edited) }
        let knowledge = await build(documents, today: today)
        guard await turns.pause() else { return nil }
        keep(knowledge, of: context)
        return knowledge
    }

    @concurrent
    private static func build(_ documents: [KnowledgeDocument], today: SimpleDate) async -> Knowledge {
        KnowledgeBuilder.build(documents, today: today)
    }

    private static func keep(_ knowledge: Knowledge, of context: ModelContext) {
        VaultReader.keep(Kept(knowledge: knowledge, saves: VaultSaves.count, context: ObjectIdentifier(context)))
    }

    static func document(_ source: SourceDocument) -> KnowledgeDocument {
        var fields: [FactKey: KnowledgeValue] = [:]
        var entries: [KnowledgeEntry] = []
        let facts = source.facts.map { (fact: $0, position: $0.position) }.sorted { $0.position < $1.position }.map(\.fact)
        for fact in facts where fact.status != .superseded {
            let key = fact.key
            if key == .detail {
                entries.append(KnowledgeEntry(
                    section: fact.section, label: fact.label ?? "Detail", value: value(of: fact, in: source), relation: fact.relation,
                    personName: fact.sealedPersonName.flatMap { VaultReader.open($0) }
                ))
            } else if fields[key] == nil {
                fields[key] = value(of: fact, in: source)
            }
        }
        let travel = source.travel.compactMap { event -> KnowledgeTravelRow? in
            guard let date = VaultReader.open(event.sealedDate).flatMap(SimpleDate.init(iso:)),
                  let port = VaultReader.open(event.sealedPort) else { return nil }
            return KnowledgeTravelRow(date: date, isArrival: event.isArrival, port: port)
        }
        return KnowledgeDocument(
            id: source.contentHash, kind: source.kind, title: source.title, person: source.placement?.person,
            fields: fields, entries: entries, travel: travel, addedAt: source.ingestedAt
        )
    }

    static func value(of fact: Fact, in source: SourceDocument) -> KnowledgeValue {
        let isSensitive = fact.isSensitive
        let strength: KnowledgeStrength
        switch (fact.status, fact.check) {
        case (.needsReview, _), (_, .conflict): strength = .doubtful
        case (_, .userConfirmed): strength = .confirmed
        case (_, .mrz), (_, .barcode): strength = .checksum
        case (_, .pageText): strength = .pageText
        default: strength = .model
        }
        return KnowledgeValue(
            text: VaultReader.value(of: fact),
            hint: isSensitive ? fact.sealedHint.flatMap { VaultReader.open($0) }?.nilIfEmpty : nil,
            isSensitive: isSensitive, strength: strength,
            factID: "\(source.contentHash)|\(fact.fieldID)",
            fingerprint: fact.fingerprint?.base64EncodedString()
        )
    }

    /// Values you edited in Personal information: they win over every document.
    static func edits(_ overrides: [ProfileOverride]) -> KnowledgeDocument? {
        var fields: [FactKey: KnowledgeValue] = [:]
        var newest = Date.distantPast
        for override in overrides where !override.isSensitive && !override.isDeleted {
            guard let key = ProfileKey(rawValue: override.keyRaw), let text = VaultReader.open(override.sealedValue) else { continue }
            let factKey = key == .currentAddress ? FactKey.address : key.factKey
            guard let factKey else { continue }
            fields[factKey] = KnowledgeValue(text: text, strength: .confirmed)
            newest = max(newest, override.editedAt)
        }
        guard !fields.isEmpty else { return nil }
        fields[.issueDate] = KnowledgeValue(text: SimpleDate(utc: newest).iso, strength: .confirmed)
        return KnowledgeDocument(id: "edited-by-you", kind: .addedByYou, title: "Edited by you", person: nil, fields: fields, addedAt: newest)
    }

    /// Opens a sensitive value an answer referred to, after Face ID.
    static func reveal(_ factID: String, in context: ModelContext, authentication: LAContext) throws -> String? {
        let parts = factID.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let hash = parts[0], fieldID = parts[1]
        let documents = try context.fetch(FetchDescriptor<SourceDocument>(predicate: #Predicate { $0.contentHash == hash }))
        guard let fact = documents.first?.facts.first(where: { $0.fieldID == fieldID }) else { return nil }
        return try VaultReader.reveal(fact, context: authentication)
    }
}

