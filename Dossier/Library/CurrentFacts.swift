import Foundation
import SwiftData

/// A document's facts by key, from one pass over them. Each property of a stored document or fact takes time to
/// read, so code that needs several facts reads them through this, and not with one search for each.
struct CurrentFacts {
    /// The fact in use for each key: the same one as `SourceDocument.fact(_:)` finds.
    private var facts: [FactKey: Fact] = [:]
    /// Nothing was read from the document yet.
    private(set) var isEmpty = true
    /// Fields that Dossier wasn't sure about.
    private(set) var toCheck = 0
    /// Every detail in use, also what the document records under its own headings.
    private var allDetails: [Fact] = []

    /// What `VaultFacts` read, while its `use` runs. Empty at any other time.
    fileprivate static var readBefore: [ObjectIdentifier: CurrentFacts] = [:]

    init(_ document: SourceDocument) {
        if let known = Self.readBefore[ObjectIdentifier(document)] {
            self = known
            return
        }
        for fact in document.facts {
            isEmpty = false
            let status = fact.status
            if status == .needsReview { toCheck += 1 }
            guard status != .superseded else { continue }
            let key = fact.key
            if facts[key] == nil { facts[key] = fact }
            if key == .detail { allDetails.append(fact) }
        }
    }

    subscript(key: FactKey) -> Fact? { facts[key] }

    /// An ordinary value. Nil when it's blank or a number.
    func text(_ key: FactKey) -> String? { facts[key].flatMap { VaultReader.value(of: $0) }?.nilIfEmpty }

    func date(_ key: FactKey) -> SimpleDate? { facts[key]?.plainDate.map { SimpleDate(utc: $0) } }

    /// Details about people, not what a document records (test results, vaccine doses).
    var details: [Fact] { allDetails.filter { $0.section == nil } }

    /// When the document starts and ends, as printed. Each kind prints its dates under its own names.
    func period(of kind: DocumentKind) -> DocumentPeriod {
        var period = switch kind {
        case .lease:
            DocumentPeriod(from: date(.leaseStartDate), until: date(.leaseEndDate))
        case .employmentAuthorization:
            DocumentPeriod(from: date(.validFrom) ?? date(.issueDate), until: date(.validUntil) ?? date(.expiryDate))
        case .uscisNotice:
            DocumentPeriod(from: date(.validFrom), until: date(.validUntil), single: date(.noticeDate))
        case .i94:
            DocumentPeriod(from: nil, until: date(.admitUntil))
        case .greenCard:
            DocumentPeriod(from: date(.residentSince), until: date(.expiryDate))
        default:
            DocumentPeriod(from: date(.issueDate), until: date(.expiryDate))
        }
        if period.isEmpty { period.single = date(.noticeDate) ?? date(.issueDate) }
        return period
    }
}

/// The facts of every document, read in short turns on the main actor.
///
/// Your personal information, your timeline and the values for AutoFill are each put together from all the
/// documents in one go. Run that inside `use`: it then finds the facts that were read here, and takes a moment
/// in place of a read of the whole vault.
struct VaultFacts {
    private let facts: [ObjectIdentifier: CurrentFacts]
    private let saves: Int

    /// Nil when the task was cancelled, or when something was saved meanwhile: a fact can be gone then. What
    /// shows the vault starts again after a save.
    static func read(_ documents: [SourceDocument]) async -> VaultFacts? {
        if let context = documents.first?.modelContext { VaultStore.readAhead(in: context) }
        let saves = VaultSaves.count
        var facts: [ObjectIdentifier: CurrentFacts] = [:]
        var turns = ShortTurns()
        for document in documents {
            await turns.pause()
            guard !Task.isCancelled, saves == VaultSaves.count else { return nil }
            if !document.isGone { facts[ObjectIdentifier(document)] = CurrentFacts(document) }
        }
        return VaultFacts(facts: facts, saves: saves)
    }

    /// Runs `work` with these facts. Nil when something was saved since they were read.
    func use<Result>(_ work: () throws -> Result) rethrows -> Result? {
        guard saves == VaultSaves.count else { return nil }
        CurrentFacts.readBefore = facts
        defer { CurrentFacts.readBefore = [:] }
        return try work()
    }
}

/// The dates a document covers.
nonisolated struct DocumentPeriod: Hashable, Sendable {
    var from: SimpleDate?
    var until: SimpleDate?
    /// A single date, for a document without a period (a notice, a record).
    var single: SimpleDate?

    var isEmpty: Bool { from == nil && until == nil && single == nil }
    var dates: [SimpleDate] { [from, until, single].compactMap { $0 } }
}
