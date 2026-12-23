import Foundation

/// Everyone whose documents are in the vault, as those documents describe them. It makes the catalog for a form that you
/// fill in for someone else: your spouse, a child, a parent.
///
/// Their catalog has the same names for values as yours, so forms are matched in the same way. It holds what their own
/// documents say, and two things from elsewhere: the household's address, and the relatives that a form asks for by
/// relation, such as you as their spouse. A relative is there only when a document names them, and never with a number.
/// Where the documents leave a doubt, the value is missing and the field stays empty.
@MainActor
struct VaultPeople {
    struct Person {
        /// The first name that their documents are filed under.
        let name: String
        let documents: [SourceDocument]
        let profile: Profile
        let details: ProfileDetails
        let timeline: LifeTimeline
    }

    /// You first, then the others by name.
    let people: [Person]
    /// The homes on the documents you share, such as leases.
    private let household: LifeTimeline

    var owner: Person? { people.first }

    init(documents: [SourceDocument], overrides: [ProfileOverride], today: SimpleDate = .today) {
        let ready = documents.filter { !$0.isGone && $0.isReady }
        var people: [Person] = []
        for name in Self.names(in: ready) {
            if people.isEmpty {
                let timeline = TimelineLoader.timeline(from: ready, today: today)
                people.append(Person(
                    name: name, documents: ready.owners, profile: Profile.build(documents: ready, overrides: overrides, timeline: timeline),
                    details: ProfileDetails.build(documents: ready), timeline: timeline
                ))
            } else {
                people.append(Person(name: name, documents: ready.filter { $0.placement?.person == name }, today: today))
            }
        }
        self.people = people
        var rows = TimelineLoader.Rows()
        for document in ready where document.placement?.person == LibraryPlacement.household { rows.add(document) }
        household = rows.timeline(today: today)
    }

    /// Whose forms Dossier can fill: you first, then the others by name. Someone counts when a document of theirs gives
    /// their name.
    static func names(in documents: [SourceDocument]) -> [String] {
        let ready = documents.filter { !$0.isGone && $0.isReady }
        let placed = ready.compactMap { document in document.placement.map { (document, $0) } }
        let owner = LibraryGroups.owner(placed.map(\.1))
        return LibraryGroups.people(placed.map(\.1), owner: owner).filter { name in
            guard name != LibraryPlacement.household else { return false }
            return name == owner || placed.contains { document, placement in
                guard placement.person == name else { return false }
                let facts = CurrentFacts(document)
                return facts.text(.givenNames) != nil || facts.text(.surname) != nil
            }
        }
    }

    /// What goes into a form for one of `people`, who isn't you. For yours, see `FormCatalog.build(documents:overrides:)`.
    func catalog(for name: String) -> FormCatalog {
        guard let person = people.dropFirst().first(where: { $0.name == name }) else { return FormCatalog(entries: []) }
        let home = home(of: person)
        let previous = person.timeline.homes.filter { old in home.map { !Self.isSameHome($0.address, old.address) } ?? true }
        let entries = FormCatalog.entries(of: .init(
            group: person.name, documents: person.documents, profile: person.profile, details: person.details, timeline: person.timeline,
            address: home?.address, addressSince: home?.since, previousHomes: previous
        ))
        var builder = FormCatalog.Builder(entries: entries.filter { !($0.isSensitive && $0.slot.hasPrefix("family.")) })
        addRelatives(of: person, to: &builder)
        return FormCatalog(entries: builder.entries)
    }

    // MARK: Home

    /// Where their own documents say they live, or the household's address. A licence can still show a home that the
    /// household has left: then they moved with it. An address that the household never had is theirs.
    private func home(of person: Person) -> (address: String, since: SimpleDate?)? {
        let own = person.timeline.home(on: person.timeline.today) ?? person.timeline.homes.last
        guard let shared = household.home(on: household.today) else { return own.map { ($0.address, $0.start) } }
        guard let own else { return (shared.address, nil) }
        let hasMoved = own.start < shared.start && household.homes.contains { Self.isSameHome($0.address, own.address) }
        // The lease says since when the household lives there, not since when they do.
        return hasMoved || Self.isSameHome(own.address, shared.address) ? (shared.address, nil) : (own.address, own.start)
    }

    private static func isSameHome(_ a: String, _ b: String) -> Bool { KnowledgeText.street(a) == KnowledgeText.street(b) }

    // MARK: Relatives

    /// Adds the others as this person's relatives, with what their own documents say about them: names, birth and
    /// nationality. What the person's documents say already stays.
    private func addRelatives(of person: Person, to builder: inout FormCatalog.Builder) {
        let relatives = people.compactMap { other in
            other.name == person.name ? nil : Self.relation(of: other, to: person).map { (person: other, relation: $0) }
        }
        for (other, relation) in relatives {
            let repeats = relation == .child || relation == .sibling
            // Two people can't both be the mother: one of the documents is wrong.
            guard repeats || relatives.filter({ $0.relation == relation }).count == 1 else { continue }
            let prefix = "family.\(relation.rawValue)."
            let known = builder.entries.filter { $0.slot.hasPrefix(prefix) }
            let listed = known.first { entry in
                entry.slot == prefix + "fullName" && other.isNamed(try? Sealer.shared.open(entry.sealed), born: nil)
            }
            // Their documents name someone else.
            guard listed != nil || repeats || known.isEmpty else { continue }
            let row = listed == nil && repeats ? (known.compactMap(\.row).max() ?? -1) + 1 : listed?.row
            let group = listed?.group ?? [relation.label, other.fullName].compactMap { $0 }.joined(separator: " · ")
            for (part, label, value, kind) in other.asRelative where !known.contains(where: { $0.slot == prefix + part && $0.row == row }) {
                builder.add(prefix + part, "\(relation.label)’s \(label)", group: group, value, kind: kind, row: row)
            }
        }
    }

    /// What `other` is to `person`: their mother, their spouse. A document of one of them must name the other. Nil when
    /// none does, or when the documents don't agree.
    static func relation(of other: Person, to person: Person) -> Relation? {
        let said = person.details.family.filter { other.isNamed($0.name, born: $0.born) }.map(\.relation)
        let turned = other.details.family.filter { person.isNamed($0.name, born: $0.born) }.compactMap { turned($0.relation, sex: other.value(.sex)) }
        let found = Set(said + turned).subtracting([.other])
        guard found.count == 1, let relation = found.first else { return nil }
        // One spouse at a time. With a second one on the other's documents, one of them is in the past.
        if relation == .spouse, said.isEmpty, other.details.family.contains(where: { $0.relation == .spouse && !person.isNamed($0.name, born: $0.born) }) { return nil }
        // A parent is older than the child. If not, the name is someone else's, such as a grandparent with the same one.
        if let born = person.born, let otherBorn = other.born {
            if relation == .mother || relation == .father, otherBorn >= born { return nil }
            if relation == .child, otherBorn <= born { return nil }
        }
        return relation
    }

    /// A relation seen from the other side: whose child I am is my mother or my father. Nil when that isn't sure.
    nonisolated static func turned(_ relation: Relation, sex: String?) -> Relation? {
        switch relation {
        case .spouse, .sibling: return relation
        case .mother, .father: return .child
        case .child:
            switch sex?.uppercased().first {
            case "F": return .mother
            case "M": return .father
            default: return nil
            }
        case .other: return nil
        }
    }
}

extension VaultPeople.Person {
    /// Someone else than you: only the documents that are filed under their name count.
    fileprivate init(name: String, documents: [SourceDocument], today: SimpleDate) {
        var rows = TimelineLoader.Rows()
        var details = ProfileDetails.Builder()
        for document in documents {
            rows.add(document)
            details.add(document)
        }
        let timeline = rows.timeline(today: today)
        let builder = Profile.Builder(owners: documents, overrides: [], timeline: timeline)
        let profile = Profile(entries: ProfileKey.allCases.map { key in
            let entry = builder.entry(key)
            return entry.status == .missing ? Self.entry(key, from: documents) ?? entry : entry
        })
        self.init(name: name, documents: documents, profile: profile, details: details.details(), timeline: timeline)
    }

    /// A child often has no passport or other ID yet. Then the name and the birth date are those that all their other
    /// documents agree on, such as the birth certificate and the vaccination record.
    private static func entry(_ key: ProfileKey, from documents: [SourceDocument]) -> Profile.Entry? {
        guard let factKey = key.factKey, !key.isSensitive else { return nil }
        let candidates = documents.compactMap { document -> ProfileCandidate? in
            let facts = CurrentFacts(document)
            guard let fact = facts[factKey], let value = facts.text(factKey) else { return nil }
            return ProfileCandidate(
                id: document.contentHash, matchKey: Reconciler.normalize(value, for: key), value: value, sourceTitle: document.title,
                priority: 0, isChecked: fact.check == .userConfirmed, isCertain: fact.status != .needsReview
            )
        }
        let result = Reconciler.reconcile(key, candidates: candidates)
        return Profile.Entry(key: key, status: result.status, value: result.chosen?.value, sources: result.chosen.map { [$0.sourceTitle] } ?? [], options: [])
    }

    func value(_ key: ProfileKey) -> String? { profile.value(key, context: nil)?.nilIfEmpty }

    var born: SimpleDate? { value(.dateOfBirth).flatMap(SimpleDate.init(iso:)) }
    var fullName: String? { [value(.givenNames), value(.surname)].compactMap { $0 }.joined(separator: " ").nilIfEmpty }

    /// Whether a name on someone else's document is this person's: the whole name with the family name first or last, or
    /// the first and the family name. With the same birth date the first name is enough, because a family name can
    /// change. Unsure is no.
    func isNamed(_ name: String?, born: SimpleDate?) -> Bool {
        guard let name, let given = value(.givenNames), let first = given.split(separator: " ").first.map({ PersonResolver.key(String($0)) }), !first.isEmpty else { return false }
        let isSameBirth = born.flatMap { born in self.born.map { $0 == born } }
        guard isSameBirth != false else { return false }
        let whole = PersonResolver.key(name)
        let words = name.split { $0 == " " || $0 == "," }.map { PersonResolver.key(String($0)) }
        guard let surname = value(.surname).map(PersonResolver.key), !surname.isEmpty else { return isSameBirth == true && words.contains(first) }
        if [PersonResolver.key(given) + surname, surname + PersonResolver.key(given)].contains(whole) { return true }
        return words.contains(first) && (isSameBirth == true || whole.hasPrefix(surname) || whole.hasSuffix(surname))
    }

    /// What a form asks about a relative, with the names that `FormCatalog` gives these values. Never a number.
    var asRelative: [(part: String, label: String, value: String?, kind: FormValueKind)] {
        [
            ("fullName", "full name", fullName, .text), ("familyName", "family name", value(.surname), .text),
            ("givenName", "given names", value(.givenNames), .text), ("dateOfBirth", "date of birth", value(.dateOfBirth), .date),
            ("placeOfBirth", "place of birth", value(.placeOfBirth), .text), ("nationality", "nationality", value(.nationality), .country),
        ]
    }
}

private extension ProfileDetails.Person {
    /// The birth date that a document gives for a relative.
    var born: SimpleDate? {
        details.first { FormCatalog.knownSlug(FormCatalog.slugify($0.label)) == "dateOfBirth" }?.value.flatMap(SimpleDate.init(iso:))
    }
}
