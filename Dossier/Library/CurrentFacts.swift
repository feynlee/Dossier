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

    init(_ document: SourceDocument) {
        if let known = VaultFacts.inUse?.facts[ObjectIdentifier(document)] {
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
/// Your timeline, your personal information and the values for AutoFill are each put together from all the
/// documents in one go. Run that inside `use`: it then finds what was read and prepared here, and takes a
/// moment in place of a read of the whole vault.
struct VaultFacts {
    /// The ones that `use` runs with. Nil at any other time.
    private(set) static var inUse: VaultFacts?

    fileprivate let facts: [ObjectIdentifier: CurrentFacts]
    private let saves: Int
    // See `prepareProfile`.
    private(set) var timeline: LifeTimeline?
    private(set) var profile: Profile?
    private(set) var details: ProfileDetails?

    /// Nil when the task was cancelled, or when something was saved meanwhile.
    static func read(_ documents: [SourceDocument]) async -> VaultFacts? {
        if let context = documents.first?.modelContext { VaultStore.readAhead(in: context) }
        var facts: [ObjectIdentifier: CurrentFacts] = [:]
        var turns = VaultTurns()
        for document in documents {
            guard await turns.pause() else { return nil }
            if !document.isGone { facts[ObjectIdentifier(document)] = CurrentFacts(document) }
        }
        return VaultFacts(facts: facts, saves: VaultSaves.count)
    }

    /// Runs `work` with these facts. Nil when something was saved since they were read.
    func use<Result>(_ work: () throws -> Result) rethrows -> Result? {
        guard saves == VaultSaves.count else { return nil }
        Self.inUse = self
        defer { Self.inUse = nil }
        return try work()
    }

    /// One step of longer work: `use`, after a pause when it's time for one. Nil also when the task was cancelled.
    func step<Result>(_ turns: inout ShortTurns, _ work: () -> Result) async -> Result? {
        await turns.pause()
        return Task.isCancelled ? nil : use(work)
    }

    /// Puts together your timeline, your personal information and your other details, step by step. Inside
    /// `use`, `TimelineLoader`, `Profile` and `ProfileDetails` then give these at once. False when it stopped
    /// before the end.
    mutating func prepareProfile(of documents: [SourceDocument], overrides: [ProfileOverride]) async -> Bool {
        var turns = ShortTurns()
        var rows = TimelineLoader.Rows()
        var details = ProfileDetails.Builder()
        let owners = documents.owners.filter { !$0.isGone && $0.isReady }
        for document in owners {
            let isRead: Void? = await step(&turns) {
                rows.add(document)
                details.add(document)
            }
            guard isRead != nil else { return false }
        }
        let timeline = rows.timeline(today: .today)
        guard let builder = await step(&turns, { Profile.Builder(owners: owners, overrides: overrides, timeline: timeline) }) else { return false }
        var entries: [Profile.Entry] = []
        for key in ProfileKey.allCases {
            guard let entry = await step(&turns, { builder.entry(key) }) else { return false }
            entries.append(entry)
        }
        guard let details = await step(&turns, details.details) else { return false }
        self.timeline = timeline
        self.details = details
        profile = Profile(entries: entries)
        return true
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

extension SourceDocument {
    /// Whether this document and another name different people: by their given names, or else by their birth dates.
    func namesSomeoneElse(than other: SourceDocument) -> Bool {
        let a = CurrentFacts(self), b = CurrentFacts(other)
        if let x = a.text(.givenNames), let y = b.text(.givenNames) {
            return !Reconciler.equivalent(Reconciler.normalize(x, for: .givenNames), Reconciler.normalize(y, for: .givenNames), key: .givenNames)
        }
        if let x = a.text(.dateOfBirth), let y = b.text(.dateOfBirth) { return x != y }
        return false
    }
}
