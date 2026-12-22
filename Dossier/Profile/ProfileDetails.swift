import Foundation

/// The details beyond the standard fields, compiled from every document: more about you (height, phone,
/// employer…) and your family (each person's name, date of birth…). The same detail on several documents
/// becomes one entry; confirmed readings win, then the newest document's.
struct ProfileDetails {
    struct Detail: Identifiable {
        var id: String
        var label: String
        /// Every document's reading, best first.
        var facts: [Fact]
        var fact: Fact { facts[0] }
        var isSensitive: Bool { fact.isSensitive }
        /// In the clear, for non-sensitive details.
        var value: String? { VaultReader.value(of: fact) }
        var sources: [String] { Array(Set(facts.compactMap { $0.document?.title })).sorted() }
        /// The documents don't all say the same thing.
        var differs: Bool { Set(facts.compactMap { VaultReader.value(of: $0).map(ProfileDetails.normalize) }).count > 1 }
        var needsReview: Bool { fact.status == .needsReview }
    }

    struct Person: Identifiable {
        var id: String
        var relation: Relation
        var name: String?
        var details: [Detail]

        var title: String { [relation.label, name].compactMap { $0 }.joined(separator: " · ") }
    }

    var you: [Detail]
    var family: [Person]

    var isEmpty: Bool { you.isEmpty && family.isEmpty }

    static func build(documents: [SourceDocument]) -> ProfileDetails {
        if let prepared = VaultFacts.inUse?.details { return prepared }
        var builder = Builder()
        // Only your documents: a family member's document holds their details, not yours.
        for document in documents.owners where !document.isGone && document.isReady { builder.add(document) }
        return builder.details()
    }

    /// Collects the details, one document at a time, from the documents that are yours and ready.
    struct Builder {
        private var readings: [Reading] = []

        mutating func add(_ document: SourceDocument) {
            let added = document.ingestedAt
            for fact in CurrentFacts(document).details { readings.append(Reading(fact, added: added)) }
        }

        func details() -> ProfileDetails {
            let people = Dictionary(grouping: readings.filter { $0.relation != nil }) { reading in
                "\(reading.relation?.rawValue ?? "")|\(normalize(reading.person ?? ""))"
            }
            let family = people.map { id, readings in
                let name = readings.compactMap(\.person).first { !$0.isEmpty }
                let details = Self.merged(readings).sorted { a, b in
                    let an = a.label.lowercased() == "name", bn = b.label.lowercased() == "name"
                    return an != bn ? an : a.label < b.label
                }
                return Person(id: id, relation: readings[0].relation ?? .other, name: name, details: details)
            }
            .sorted { ($0.relation.order, $0.name ?? "") < ($1.relation.order, $1.name ?? "") }
            return ProfileDetails(you: Self.merged(readings.filter { $0.relation == nil }), family: family)
        }

        /// One entry for each label.
        private static func merged(_ readings: [Reading]) -> [Detail] {
            Dictionary(grouping: readings, by: \.name)
                .map { name, readings in
                    let ranked = readings.sorted { $0.isSure != $1.isSure ? $0.isSure : $0.added > $1.added }
                    return Detail(id: name, label: ranked[0].label ?? "Detail", facts: ranked.map(\.fact))
                }
                .sorted { $0.label < $1.label }
        }
    }

    /// A detail on one document, with what decides its place, read once.
    private struct Reading {
        let fact: Fact
        let label: String?
        /// The label without case, spaces and signs.
        let name: String
        let relation: Relation?
        /// For a family member's detail: their name.
        let person: String?
        let isSure: Bool
        /// When its document was added.
        let added: Date

        init(_ fact: Fact, added: Date) {
            self.fact = fact
            label = fact.label
            name = normalize(label ?? "")
            relation = fact.relation
            person = relation == nil ? nil : fact.sealedPersonName.flatMap { VaultReader.open($0) }
            isSure = fact.status != .needsReview
            self.added = added
        }
    }

    /// Letters and digits only, uppercased: "Eye colour" and "EYE COLOUR" are the same detail.
    nonisolated static func normalize(_ value: String) -> String {
        String(value.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}
