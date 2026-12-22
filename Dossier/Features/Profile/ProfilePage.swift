import Foundation
import SwiftData

/// What Personal information shows, worked out once each time the vault changes. A stored fact is slow to read
/// and its value is sealed, so the rows never go back to the facts. Numbers stay sealed here too: a row opens
/// one when it draws it (`NumberReader`).
nonisolated struct ProfilePage: Equatable, Sendable {
    struct Group: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        var items: [ProfileItem] = []
    }

    /// Identity, numbers and address. One with nothing in it isn't here, so no heading stands alone.
    var standard: [Group] = []
    /// The other details about you on your documents.
    var more: [ProfileItem] = []
    /// Each family member's details.
    var family: [Group] = []
    /// There's a number to open with Face ID.
    var hasNumbers = false

    func item(_ key: ProfileKey) -> ProfileItem? {
        standard.lazy.flatMap(\.items).first { $0.key == key }
    }
}

/// One value, as its row shows it.
nonisolated struct ProfileItem: Identifiable, Equatable, Sendable {
    let id: String
    /// Which of the standard values it is. Nil for another detail on your documents.
    let key: ProfileKey?
    let label: String
    /// Ready to read: dates as "14 Mar 2029". Nil when there's none.
    let value: FieldValue?
    /// An ordinary value as it's stored, to edit it.
    let stored: String?
    /// Numbers and dates line up.
    let isMonospaced: Bool
    /// "03/14/2029", the way US forms ask for a date.
    let usDate: String?
    /// You edited it, so it isn't taken from a document.
    let isEdited: Bool
    /// The readings to choose from, when your documents disagree.
    let choices: [Choice]
    /// Your documents disagree, and you haven't chosen.
    let needsChoice: Bool
    /// "3 documents agree".
    let status: String
    let sources: [ProfileSource]
    /// "3 documents" or "Edited".
    let sourceLabel: String
    let badge: Badge?
    /// What deleting a detail does.
    let deletionNote: String

    enum Badge: Sendable { case agreed, question }

    /// One reading, with the documents that show it.
    struct Choice: Identifiable, Equatable, Sendable {
        let id: String
        let value: FieldValue?
        let stored: String?
        let sources: String
    }
}

/// A document that shows a value, for the button and the menu that open it.
nonisolated struct ProfileSource: Identifiable, Equatable, Sendable {
    /// The document, and the field on it.
    let id: PersistentIdentifier
    let fact: PersistentIdentifier?
    let title: String
    let symbol: String
    /// What it says, and when it was issued, so you can tell documents apart before you open one.
    let note: String?
    /// False when it says something else than the value shown.
    let agrees: Bool
}

/// Makes the page when the vault changes. The documents are read in short turns, and what's on screen stays
/// until the new page is ready.
@Observable
final class ProfilePageMaker {
    private(set) var page = ProfilePage()

    /// The facts behind each detail, to edit or delete it.
    @ObservationIgnored private var facts: [ProfileItem.ID: [Fact]] = [:]
    /// When the page was made: `VaultSaves.count`, and the day, because an address can end.
    @ObservationIgnored private var made: (saves: Int, day: SimpleDate)?

    private static let groups: [(title: String, keys: [ProfileKey])] = [
        ("Identity", [.surname, .givenNames, .dateOfBirth, .sex, .placeOfBirth, .nationality]),
        ("Numbers", [.alienNumber, .passportNumber, .licenceNumber]),
        ("Address", [.currentAddress]),
    ]

    /// Reads the documents, when something was saved since the last time or it's another day.
    func update(in context: ModelContext) async {
        let saves = VaultSaves.count, day = SimpleDate.today
        if let made, made.saves == saves, made.day == day { return }
        guard let documents = try? context.fetch(FetchDescriptor<SourceDocument>()),
              let overrides = try? context.fetch(FetchDescriptor<ProfileOverride>()),
              var vault = await VaultFacts.read(documents),
              await vault.prepareProfile(of: documents, overrides: overrides),
              let profile = vault.profile, let details = vault.details else { return }

        var page = ProfilePage(), facts: [ProfileItem.ID: [Fact]] = [:]
        var writer = ProfileItemWriter(), turns = ShortTurns()
        for (title, keys) in Self.groups {
            var group = ProfilePage.Group(id: title, title: title)
            for entry in keys.compactMap(profile.entry) where entry.status != .missing || entry.override != nil {
                guard let item = await vault.step(&turns, { writer.item(entry) }) else { return }
                group.items.append(item)
                if entry.key.isSensitive, entry.fact != nil || entry.override != nil { page.hasNumbers = true }
            }
            if !group.items.isEmpty { page.standard.append(group) }
        }

        /// The rows of one person's details. Nil when the read has to stop.
        func items(_ details: [ProfileDetails.Detail], of person: String) async -> [ProfileItem]? {
            var items: [ProfileItem] = []
            for detail in details {
                guard let item = await vault.step(&turns, { writer.item(detail, of: person) }) else { return nil }
                items.append(item)
                facts[item.id] = detail.facts
                if case .number = item.value { page.hasNumbers = true }
            }
            return items
        }
        guard let more = await items(details.you, of: "you") else { return }
        page.more = more
        for person in details.family {
            guard let items = await items(person.details, of: person.id) else { return }
            page.family.append(.init(id: person.id, title: person.title, items: items))
        }

        self.facts = facts
        if page != self.page { self.page = page }
        made = (saves, day)
    }

    /// Every document's fact for a detail, the one that's shown first. Without the ones that are gone since.
    func facts(of item: ProfileItem) -> [Fact] {
        (facts[item.id] ?? []).filter { !$0.isDeleted && $0.modelContext != nil }
    }
}

/// Writes entries and details as rows. What the menus say about a document is read once for all rows.
private struct ProfileItemWriter {
    private var documents: [PersistentIdentifier: (title: String, symbol: String, issued: String?)] = [:]

    mutating func item(_ entry: Profile.Entry) -> ProfileItem {
        let key = entry.key, override = entry.override
        let value: FieldValue? = if key.isSensitive {
            (override?.sealedValue).map { .number(SealedNumber(sealed: $0, hint: nil)) } ?? entry.fact.flatMap { FieldValue($0) }
        } else {
            entry.value.map { .text(shown($0, isDate: key.isDate)) }
        }
        let sources = entry.references.map { source($0.document, fact: $0.fact, agrees: $0.agrees) }
        let badge: ProfileItem.Badge? = if entry.needsAttention || entry.status == .uncertain {
            .question
        } else if override == nil, case .agreed = entry.status {
            .agreed
        } else {
            nil
        }
        return ProfileItem(
            id: key.rawValue, key: key, label: key.label, value: value, stored: key.isSensitive ? nil : entry.value,
            isMonospaced: key.isSensitive || key.isDate,
            usDate: key.isDate ? entry.value.flatMap(SimpleDate.init(iso:))?.usDisplay : nil,
            isEdited: override != nil,
            choices: entry.options.map { choice($0, of: key) },
            needsChoice: entry.needsAttention,
            status: entry.status.summary(sources: entry.sources, edited: override != nil),
            sources: sources,
            sourceLabel: override != nil ? "Edited" : sourceLabel(sources, fallback: entry.sources.first),
            badge: badge, deletionNote: ""
        )
    }

    private func choice(_ option: Profile.Option, of key: ProfileKey) -> ProfileItem.Choice {
        ProfileItem.Choice(
            id: option.id,
            value: key.isSensitive ? FieldValue(option.fact) : option.value.map { .text(shown($0, isDate: key.isDate)) },
            stored: option.value, sources: option.sources.joined(separator: ", ")
        )
    }

    /// `person` tells apart the same detail of two people.
    mutating func item(_ detail: ProfileDetails.Detail, of person: String) -> ProfileItem {
        // What each document says, letters and digits only.
        let readings = detail.facts.map { fact in
            (fact: fact, document: fact.document, says: VaultReader.value(of: fact).map(ProfileDetails.normalize))
        }
        let first = readings[0], isNumber = first.fact.isSensitive, fingerprint = first.fact.fingerprint
        let differs = Set(readings.compactMap(\.says)).count > 1

        var sources: [ProfileSource] = [], seen = Set<PersistentIdentifier>()
        for (fact, document, says) in readings {
            guard let document, seen.insert(document.persistentModelID).inserted else { continue }
            let agrees = fact.isSensitive ? (fact.fingerprint == nil || fact.fingerprint == fingerprint) : says == first.says
            sources.append(source(document, fact: fact, agrees: agrees))
        }
        let titles = Set(sources.map(\.title)).sorted()
        let value = VaultReader.value(of: first.fact), date = value.flatMap(SimpleDate.init(iso:))
        return ProfileItem(
            id: "detail|\(person)|\(detail.id)", key: nil, label: detail.label,
            value: isNumber ? FieldValue(first.fact) : value.map { .text(VaultReader.display($0, for: .detail)) }, stored: value,
            isMonospaced: isNumber || date != nil, usDate: date?.usDisplay, isEdited: false, choices: [], needsChoice: false,
            status: differs ? "Documents differ · showing \(first.document?.title ?? "the newest")" : "From \(titles.joined(separator: ", "))",
            sources: sources.filter(\.agrees) + sources.filter { !$0.agrees },
            sourceLabel: sourceLabel(sources, fallback: titles.first),
            badge: detail.needsReview || differs ? .question : nil,
            deletionNote: readings.count == 1
                ? "It’s removed from \(titles.first ?? "its document") and won’t be read again."
                : "It’s removed from the \(readings.count) documents that show it and won’t be read again."
        )
    }

    private func shown(_ value: String, isDate: Bool) -> String {
        isDate ? SimpleDate(iso: value)?.display ?? value : value
    }

    /// "1 document" or "3 documents": a count, never a document's name, so long titles don't push the value
    /// aside. The button still says which document it opens to VoiceOver, and the menu lists them.
    private func sourceLabel(_ sources: [ProfileSource], fallback: String?) -> String {
        let count = sources.isEmpty ? (fallback == nil ? 0 : 1) : sources.count
        switch count {
        case 0: return ""
        case 1: return "1 document"
        default: return "\(count) documents"
        }
    }

    private mutating func source(_ document: SourceDocument, fact: Fact?, agrees: Bool) -> ProfileSource {
        let id = document.persistentModelID
        let about = documents[id] ?? (
            document.title, document.kind.symbol,
            CurrentFacts(document).text(.issueDate).flatMap(SimpleDate.init(iso:)).map { "Issued \($0.display)" }
        )
        documents[id] = about
        let says: String? = fact.flatMap { fact in
            fact.isSensitive ? VaultReader.masked(fact) : VaultReader.value(of: fact).map { VaultReader.display($0, for: fact.key) }
        }
        return ProfileSource(
            id: id, fact: fact?.persistentModelID, title: about.title, symbol: about.symbol,
            note: [says, about.issued].compactMap { $0 }.joined(separator: " · ").nilIfEmpty, agrees: agrees
        )
    }
}

extension SimpleDate {
    /// "03/14/1988", the way US forms ask for a date.
    var usDisplay: String { String(format: "%02d/%02d/%04d", month, day, year) }
}
