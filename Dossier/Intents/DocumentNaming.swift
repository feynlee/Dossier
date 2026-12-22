import Foundation

/// What Siri and Shortcuts call a document, and what they say about it.
nonisolated struct NamedDocument: Identifiable, Equatable, Sendable {
    let id: String
    /// In a list: "Passport", "Mei’s passport", "Old passport".
    let title: String
    /// Under the title, to tell documents with the same name apart: "Expires 14 Mar 2029".
    let detail: String?
    /// In a sentence: "your passport", "Mei’s passport", "your old passport".
    let phrase: String
    /// Other ways to ask for it: "my passport", "my work permit".
    let synonyms: [String]

    /// "Mei’s passport expires 14 March 2029."
    func expiry(_ date: SimpleDate, today: SimpleDate) -> String {
        "\(phrase.capitalizedFirst) \(date < today ? "expired" : "expires") \(date.spoken)."
    }

    /// "Your passport number ends in 4 8 2 1 and it expires 14 March 2029." Never more than its last characters.
    func number(endingIn hint: String, expiry: SimpleDate?, today: SimpleDate) -> String {
        let number = hint.isEmpty ? "number is in Dossier" : "number ends in \(hint.map(String.init).joined(separator: " "))"
        let end = expiry.map { " and it \($0 < today ? "expired" : "expires") \($0.spoken)" } ?? ""
        return "\(phrase.capitalizedFirst) \(number)\(end)."
    }
}

/// Names the documents in the vault for Siri. Pure, so it's tested without SwiftData.
///
/// Your documents and the household's go by their type, so "my passport" is yours. A family member's says whose it
/// is. When a document in use has the same name as one that ended, the ended one is the old one: "my passport" is
/// always the passport you use.
nonisolated enum DocumentNaming {
    /// What the names are made from, for one document.
    struct Source: Sendable {
        var id: String
        var kind: DocumentKind
        /// The document's own title, for the kinds that have no name of their own.
        var title: String
        /// Whose it is in the library. Nil until it's sorted: it's yours until then.
        var person: String?
        var status: DocumentLifecycle.Status = .current
        var period = DocumentPeriod()
        /// The last characters of its number, for telling two documents apart.
        var hint: String?
        var fileName = ""
    }

    /// The documents by name, the ones you're most likely to mean first: yours in use, the household's, your
    /// family's, then the ones that ended.
    static func names(_ sources: [Source], owner: String?) -> [NamedDocument] {
        let groups = Dictionary(grouping: sources) { Group(whose: whose($0, owner: owner), type: type(of: $0)) }
        var named: [(document: NamedDocument, order: Order)] = []
        for (index, source) in sources.enumerated() {
            let whose = whose(source, owner: owner), type = type(of: source)
            let isOld = isOld(source, among: groups[Group(whose: whose, type: type)] ?? [])
            let title = name(type, whose: whose, isOld: isOld)
            named.append((
                NamedDocument(
                    id: source.id, title: title.capitalizedFirst, detail: detail(source),
                    phrase: whose.name == nil ? "your " + title : title,
                    synonyms: synonyms(source, type: type, whose: whose, isOld: isOld, owner: owner)
                ),
                Order(whose: whose, isEnded: source.status.isEnded, kind: source.kind, isOld: isOld, title: title, index: index)
            ))
        }
        return apart(named.sorted { $0.order < $1.order }.map(\.document), sources: sources)
    }

    /// The documents that text names, the closest first. "Passport" is yours; "Mei passport" is hers.
    static func matching(_ text: String, in names: [NamedDocument]) -> [NamedDocument] {
        let asked = words(text).filter { !["my", "our", "the", "a", "number", "document"].contains($0) }
        guard !asked.isEmpty else { return names }
        let found = names.compactMap { document -> (document: NamedDocument, isExact: Bool)? in
            let all = [document.title] + document.synonyms
            let known = Set(all.flatMap(words))
            guard asked.allSatisfy({ word in known.contains(word) || (word.count >= 3 && known.contains { $0.hasPrefix(word) }) }) else { return nil }
            return (document, all.contains { words($0).filter { $0 != "my" } == asked })
        }
        return found.filter(\.isExact).map(\.document) + found.filter { !$0.isExact }.map(\.document)
    }

    /// The facts that hold a document's own number, the best first. An I-94 also prints the passport's number, and a
    /// notice an A-Number: neither is the number of that document.
    static func numberKeys(of kind: DocumentKind) -> [FactKey] {
        switch kind {
        case .i94: [.i94Number]
        case .uscisNotice: [.receiptNumber, .alienNumber]
        default: [.documentNumber, .alienNumber, .receiptNumber]
        }
    }

    // MARK: Parts of a name

    /// Whose a document is. No name for yours and the household's.
    private struct Whose: Hashable {
        var name: String?
        var isHousehold = false
        /// Yours, then the household's, then your family's.
        var order: Int { name == nil ? (isHousehold ? 1 : 0) : 2 }
    }

    private struct Group: Hashable {
        var whose: Whose
        var type: String
    }

    private struct Order: Comparable {
        var whose: Whose
        var isEnded: Bool
        var kind: DocumentKind
        var isOld: Bool
        var title: String
        /// The order they came in, the last one added first.
        var index: Int

        static func < (a: Order, b: Order) -> Bool {
            if a.isEnded != b.isEnded { return !a.isEnded }
            if a.whose.order != b.whose.order { return a.whose.order < b.whose.order }
            let x = DocumentKind.allCases.firstIndex(of: a.kind) ?? 0, y = DocumentKind.allCases.firstIndex(of: b.kind) ?? 0
            if x != y { return x < y }
            if a.isOld != b.isOld { return !a.isOld }
            if a.title != b.title { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
            return a.index < b.index
        }
    }

    private static func whose(_ source: Source, owner: String?) -> Whose {
        guard let person = source.person, person != owner else { return Whose() }
        return person == LibraryPlacement.household ? Whose(isHousehold: true) : Whose(name: person)
    }

    /// "passport", "driver’s licence", "EAD card", or its title when its kind has no name.
    private static func type(of source: Source) -> String {
        guard source.kind == .other || source.kind == .addedByYou else { return source.kind.displayName.midSentence }
        // A title can say whose it is, which its name does already: "Mei’s school record".
        for start in ["’s ", "'s ", " · "].map({ (source.person ?? "") + $0 }) where source.person != nil {
            if source.title.lowercased().hasPrefix(start.lowercased()) { return String(source.title.dropFirst(start.count)).midSentence }
        }
        return source.title.midSentence
    }

    private static func name(_ type: String, whose: Whose, isOld: Bool) -> String {
        let type = isOld ? "old " + type : type
        return whose.name.map { $0.possessive + " " + type } ?? type
    }

    /// Ended while another one of the same name is in use, or while another one ended later.
    private static func isOld(_ source: Source, among group: [Source]) -> Bool {
        guard source.status.isEnded else { return false }
        if group.contains(where: { !$0.status.isEnded }) { return true }
        guard let ended = source.status.endedOn, let last = group.compactMap(\.status.endedOn).max() else { return false }
        return ended < last
    }

    /// One short fact about it: when it ends or ended, else its date, else the end of its number.
    private static func detail(_ source: Source) -> String? {
        if source.status.isEnded { return source.status.endedOn.map { "Ended \($0.display)" } ?? "Ended" }
        if let until = source.period.until { return (source.kind == .lease ? "Ends " : "Expires ") + until.display }
        if let hint = source.hint?.nilIfEmpty { return "Number ends in \(hint)" }
        if let date = source.period.single ?? source.period.from { return "Dated \(date.display)" }
        return nil
    }

    /// Everyday names for a type, for the ones that people call something else.
    private static func alternatives(_ kind: DocumentKind) -> [String] {
        switch kind {
        case .employmentAuthorization: ["work permit", "EAD"]
        case .driversLicense: ["driver’s license", "driving licence"]
        case .stateID: ["ID card"]
        case .greenCard: ["permanent resident card"]
        case .i94: ["I-94"]
        case .lease: ["rental agreement"]
        case .passport, .visa, .uscisNotice, .other, .addedByYou: []
        }
    }

    private static func synonyms(_ source: Source, type: String, whose: Whose, isOld: Bool, owner: String?) -> [String] {
        let types = [type] + alternatives(source.kind)
        guard whose.name == nil else {
            return types.dropFirst().map { name($0, whose: whose, isOld: isOld) }
        }
        let old = isOld ? "old " : ""
        var names = types.map { "my \(old)\($0)" }
        // You can also say your own name: "Li’s passport".
        if !whose.isHousehold, let owner, source.person == owner { names.append("\(owner.possessive) \(old)\(type)") }
        return names
    }

    /// Gives documents that still look the same (the front and the back of a card) their file names.
    private static func apart(_ names: [NamedDocument], sources: [Source]) -> [NamedDocument] {
        let files = Dictionary(sources.map { ($0.id, $0.fileName) }, uniquingKeysWith: { first, _ in first })
        let same = Dictionary(grouping: names) { [$0.title, $0.detail ?? ""] }
        return names.map { document in
            guard (same[[document.title, document.detail ?? ""]]?.count ?? 0) > 1, let file = files[document.id]?.nilIfEmpty else { return document }
            return NamedDocument(
                id: document.id, title: document.title, detail: [document.detail, file].compactMap { $0 }.joined(separator: " · "),
                phrase: document.phrase, synonyms: document.synonyms
            )
        }
    }

    /// Lowercase words, without "’s": "Mei’s passport" is "mei passport".
    private static func words(_ text: String) -> [String] {
        KnowledgeText.words(text.replacingOccurrences(of: "’", with: "'")).map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : $0 }
    }
}

extension String {
    /// The text as it goes inside a sentence: "Green card" is "green card", but "EAD card" and "I-94 record" stay.
    nonisolated var midSentence: String {
        guard let second = dropFirst().first, second.isLowercase || second == " " else { return self }
        return prefix(1).lowercased() + dropFirst()
    }
}
