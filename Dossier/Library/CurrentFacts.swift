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
    /// The document's pages show a number that Face ID protects.
    private(set) var showsNumber = false
    /// Every detail in use, also what the document records under its own headings.
    private var allDetails: [Fact] = []

    init(_ document: SourceDocument) {
        if let known = VaultFacts.inUse?.facts[ObjectIdentifier(document)] {
            self = known
            return
        }
        for fact in document.facts {
            isEmpty = false
            if !showsNumber { showsNumber = fact.isSensitive || fact.cropRevealsNumber }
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
    /// The ones read last, for whatever reads the whole vault next. After a launch that is one thing after the
    /// other: Personal, the Vault, AutoFill, Siri. The values in them are sealed.
    private static var last: VaultFacts?
    /// The facts are in memory with their documents. Otherwise each fact is fetched from the database by itself.
    private static var isFetched = false

    fileprivate let facts: [ObjectIdentifier: CurrentFacts]
    /// Kept with their facts, so that they stay in memory.
    private let documents: [SourceDocument]
    private let saves: Int
    // See `prepareProfile`.
    private(set) var timeline: LifeTimeline?
    private(set) var profile: Profile?
    private(set) var details: ProfileDetails?

    /// Nil when the task was cancelled, or when something was saved meanwhile.
    static func read(_ documents: [SourceDocument]) async -> VaultFacts? {
        guard !Task.isCancelled else { return nil }
        if let last, last.isCurrent(for: documents) { return last }
        let mark = Speed.start(.facts)
        defer { mark.end() }
        var facts: [ObjectIdentifier: CurrentFacts] = [:]
        var turns = VaultTurns()
        for start in stride(from: 0, to: documents.count, by: fetchCount) {
            guard await turns.pause() else { return nil }
            let some = documents[start..<min(start + fetchCount, documents.count)]
            if !isFetched { fetch(some) }
            for document in some {
                guard await turns.pause() else { return nil }
                if !document.isGone { facts[ObjectIdentifier(document)] = CurrentFacts(document) }
            }
        }
        isFetched = true
        let read = VaultFacts(facts: facts, documents: documents, saves: VaultSaves.count)
        last = read
        return read
    }

    /// Runs `work`, which reads all these documents in one go, with the facts read last. When there are none, or
    /// when something changed since, it reads them itself.
    static func reuse<Result>(for documents: [SourceDocument], _ work: () throws -> Result) rethrows -> Result {
        if let last, last.isCurrent(for: documents) {
            // A view doesn't read the facts itself now, so it has to know when they change.
            _ = ShownSaves.shared.count
            if let result = try last.use(work) { return result }
        }
        if !isFetched {
            fetch(documents[...])
            isFetched = true
        }
        return try work()
    }

    /// The iPhone needs memory, or the vault was emptied.
    static func forget() {
        last = nil
        isFetched = false
    }

    /// How many documents to fetch with their facts at once: a few short waits, and no long one.
    private static let fetchCount = 25

    /// Fetches the facts and trips of these documents together.
    private static func fetch(_ documents: ArraySlice<SourceDocument>) {
        let documents = documents.filter { !$0.isGone }
        guard let context = documents.first?.modelContext else { return }
        let hashes = documents.map(\.contentHash)
        var together = FetchDescriptor<SourceDocument>(predicate: #Predicate { hashes.contains($0.contentHash) })
        together.relationshipKeyPathsForPrefetching = [\.facts, \.travel]
        _ = try? context.fetch(together)
    }

    /// Nothing was saved or changed since they were read, and they have all these documents.
    private func isCurrent(for documents: [SourceDocument]) -> Bool {
        saves == VaultSaves.count && documents.first?.modelContext?.hasChanges == false
            && documents.allSatisfy { facts[ObjectIdentifier($0)] != nil }
    }

    /// Runs `work` with these facts. Nil when something was saved since they were read.
    func use<Result>(_ work: () throws -> Result) rethrows -> Result? {
        guard saves == VaultSaves.count else { return nil }
        let outer = Self.inUse
        Self.inUse = self
        defer { Self.inUse = outer }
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
