import CoreGraphics
import Foundation
import SwiftData

/// The fields of a document as its page shows them, copied once each time the document changes. A stored fact is
/// slow to read and its value is sealed, so what you do on the page (select a field, show only some, drag the
/// handle) never goes back to the facts.
nonisolated struct DocumentPage: Equatable, Sendable {
    /// The document's own fields, such as the expiry date.
    let main: [DocumentField]
    /// The fields you asked for, in your order, each with what was read for it.
    let asked: [Asked]
    /// "Your fields", or the rule they came from.
    let askedTitle: String
    /// What the document records, under its own section headings, in the document's order.
    let sections: [Group]
    /// Other details about its holder.
    let details: [DocumentField]
    /// Each family member's details.
    let family: [Group]
    /// How many fields Dossier wasn't sure about.
    let uncertainCount: Int
    /// The best check that a value on it passed.
    let strongestCheck: FactCheck
    /// The file or a field shows a number, so the page opens with Face ID.
    let needsFaceID: Bool
    /// Every number on the page, still sealed. They change when one is edited or read again.
    let numbers: Set<Data>
    /// Which fields it's read with now.
    let fieldSource: FieldSource
    /// The document as a row, while it's being read or needs you. Nil when it's ready.
    let row: VaultRow?

    /// A field you asked for. `field` is nil when it wasn't found in the document.
    struct Asked: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let field: DocumentField?
    }

    struct Group: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let fields: [DocumentField]
    }

    /// Nothing was read from the document yet.
    var isEmpty: Bool {
        main.isEmpty && details.isEmpty && sections.isEmpty && family.isEmpty && !asked.contains { $0.field != nil }
    }

    func field(_ id: PersistentIdentifier) -> DocumentField? {
        main.first { $0.id == id } ?? details.first { $0.id == id } ?? asked.lazy.compactMap(\.field).first { $0.id == id }
            ?? (sections + family).lazy.flatMap(\.fields).first { $0.id == id }
    }

    // MARK: Reading the facts

    /// A field with what decides its place on the page.
    private struct Entry {
        let field: DocumentField
        let order: Int
        /// Its own name, without whose it is.
        let label: String
        let section: String?
        let relation: Relation?
        /// For a family member's detail: their name.
        let person: String?
        let position: Int

        @MainActor
        init(_ fact: Fact, field: DocumentField) {
            self.field = field
            order = field.key.sortOrder
            label = fact.label ?? ""
            section = fact.section
            relation = fact.relation
            person = relation == nil ? nil : fact.sealedPersonName.flatMap { VaultReader.open($0) }
            position = fact.position
        }

        var isDetail: Bool { field.key == .detail }
        /// About the document's holder.
        var isHolders: Bool { section == nil && relation == nil }
    }

    @MainActor
    init(_ document: SourceDocument) {
        let kind = document.kind
        var entries: [Entry] = []
        var checks: Set<FactCheck> = []
        var uncertainCount = 0, needsFaceID = false, numbers: Set<Data> = []
        for fact in document.facts {
            let isNumber = fact.isSensitive, check = fact.check, status = fact.status
            checks.insert(check)
            if isNumber || fact.cropRevealsNumber { needsFaceID = true }
            guard status != .superseded else { continue }
            if status == .needsReview { uncertainCount += 1 }
            let field = DocumentField(fact, on: kind, isNumber: isNumber, needsReview: status == .needsReview, check: check)
            numbers.formUnion([field.sealedValue, field.sealedAlternate].compactMap { $0 })
            entries.append(Entry(fact, field: field))
        }
        entries.sort { $0.order < $1.order }

        let asked = Self.asked(document.askedFields, in: entries)
        // Everything that isn't under the fields you asked for.
        let shown = Set(asked.compactMap { $0.field?.id })
        let others = shown.isEmpty ? entries : entries.filter { !shown.contains($0.field.id) }

        main = entries.filter { !$0.isDetail }.map(\.field)
        self.asked = asked
        askedTitle = Self.askedTitle(document.fieldSourceRaw)
        sections = Self.sections(others.filter { $0.section != nil })
        details = others.filter { $0.isDetail && $0.isHolders }.sorted { $0.label < $1.label }.map(\.field)
        family = Self.family(others.filter { $0.isDetail && $0.section == nil && $0.relation != nil })
        self.uncertainCount = uncertainCount
        strongestCheck = [FactCheck.mrz, .barcode, .userConfirmed, .pageText].first { checks.contains($0) } ?? .model
        self.needsFaceID = needsFaceID
        self.numbers = numbers
        fieldSource = document.fieldSource
        row = document.isReady && !document.sourceMissing ? nil : VaultItem(document).row()
    }

    private static func asked(_ asked: ReadingFields?, in entries: [Entry]) -> [Asked] {
        guard let asked = asked?.fields, !asked.isEmpty else { return [] }
        let details = entries.filter(\.isDetail)
        return asked.map { field in
            let matching = details.filter { $0.label.caseInsensitiveCompare(field.name) == .orderedSame }
            return Asked(id: field.id, name: field.name, field: (matching.first { $0.isHolders } ?? matching.first)?.field)
        }
    }

    private static func askedTitle(_ source: String?) -> String {
        guard let source, source.hasPrefix("rule:") else { return "Your fields" }
        return "\(source.dropFirst(5)) rule"
    }

    private static func sections(_ entries: [Entry]) -> [Group] {
        var order: [String] = []
        var grouped: [String: [DocumentField]] = [:]
        for entry in entries.sorted(by: { $0.position < $1.position }) {
            let section = entry.section ?? "Other"
            if grouped[section] == nil { order.append(section) }
            grouped[section, default: []].append(entry.field)
        }
        return order.map { Group(id: $0, title: $0, fields: grouped[$0] ?? []) }
    }

    private static func family(_ entries: [Entry]) -> [Group] {
        Dictionary(grouping: entries) { "\($0.relation?.rawValue ?? "")|\(($0.person ?? "").uppercased())" }
            .map { id, entries in
                let title = [entries[0].relation?.label, entries[0].person?.nilIfEmpty].compactMap { $0 }.joined(separator: " · ")
                // Name first, then the rest alphabetically.
                let sorted = entries.sorted { a, b in
                    let aIsName = a.label.lowercased() == "name", bIsName = b.label.lowercased() == "name"
                    return aIsName != bIsName ? aIsName : a.label < b.label
                }
                return (order: entries[0].relation?.order ?? 0, group: Group(id: id, title: title, fields: sorted.map(\.field)))
            }
            .sorted { ($0.order, $0.group.title) < ($1.order, $1.group.title) }
            .map(\.group)
    }
}

/// One field, as its row shows it.
nonisolated struct DocumentField: Identifiable, Equatable, Sendable {
    let id: PersistentIdentifier
    let key: FactKey
    let label: String
    /// An ordinary value as it was read, and a second reading that differed from it. Nil for a number.
    let value: String?
    let alternate: String?
    /// Where the second reading is from: "From the machine-readable zone".
    let alternateSource: String
    /// `•••• •• 4821` for a number, which stays sealed here: the page opens it with Face ID (`RevealState`).
    let masked: String?
    let sealedValue: Data?
    let sealedAlternate: Data?
    /// Dossier wasn't sure about it.
    let needsReview: Bool
    let check: FactCheck
    /// Where it was read.
    let spot: PageSpot?

    var isNumber: Bool { masked != nil }
    /// Two readings differ, and you say which is right.
    var isConflict: Bool { needsReview && check == .conflict }

    @MainActor
    fileprivate init(_ fact: Fact, on kind: DocumentKind, isNumber: Bool, needsReview: Bool, check: FactCheck) {
        id = fact.persistentModelID
        key = fact.key
        label = fact.displayLabel
        value = isNumber ? nil : VaultReader.value(of: fact)
        alternate = isNumber ? nil : VaultReader.alternate(of: fact, context: nil)
        alternateSource = kind == .driversLicense ? "From the licence barcode" : "From the machine-readable zone"
        masked = isNumber ? VaultReader.masked(fact) : nil
        sealedValue = isNumber ? fact.sealedValue : nil
        sealedAlternate = isNumber ? fact.sealedAlternate : nil
        self.needsReview = needsReview
        self.check = check
        spot = if let page = fact.cropPage, let rect = fact.cropRect { PageSpot(page: page, rect: rect) } else { nil }
    }
}

/// A place on a page of a file: the line that a value was read from.
nonisolated struct PageSpot: Equatable, Sendable {
    /// The first page is 1.
    let page: Int
    /// The line's box, normalized, with its origin at the top left.
    let rect: CGRect
}
