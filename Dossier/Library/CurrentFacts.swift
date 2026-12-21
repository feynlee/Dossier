import Foundation

/// A document's facts by key, from one pass over them. Each property of a stored document or fact takes time to
/// read, so code that needs several facts reads them through this, and not with one search for each.
struct CurrentFacts {
    /// The fact in use for each key: the same one as `SourceDocument.fact(_:)` finds.
    private var facts: [FactKey: Fact] = [:]
    /// Nothing was read from the document yet.
    private(set) var isEmpty = true
    /// Fields that Dossier wasn't sure about.
    private(set) var toCheck = 0

    init(_ document: SourceDocument) {
        for fact in document.facts {
            isEmpty = false
            let status = fact.status
            if status == .needsReview { toCheck += 1 }
            guard status != .superseded else { continue }
            let key = fact.key
            if facts[key] == nil { facts[key] = fact }
        }
    }

    subscript(key: FactKey) -> Fact? { facts[key] }

    /// An ordinary value. Nil when it's blank or a number.
    func text(_ key: FactKey) -> String? { facts[key].flatMap { VaultReader.value(of: $0) }?.nilIfEmpty }

    func date(_ key: FactKey) -> SimpleDate? { facts[key]?.plainDate.map { SimpleDate(utc: $0) } }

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

/// The dates a document covers.
nonisolated struct DocumentPeriod: Hashable, Sendable {
    var from: SimpleDate?
    var until: SimpleDate?
    /// A single date, for a document without a period (a notice, a record).
    var single: SimpleDate?

    var isEmpty: Bool { from == nil && until == nil && single == nil }
    var dates: [SimpleDate] { [from, until, single].compactMap { $0 } }
}
