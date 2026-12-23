import Foundation

/// The answer to what you type in the Vault's search: one fact, and the document it's from.
///
/// Plain rules on the facts that Siri uses, so it's there at once and offline, and nothing is made up. When it
/// isn't clear what you ask for, there's no answer. A document's name ("passport", "Mei's EAD") finds the
/// document, and nothing more.
nonisolated struct VaultAnswer: Equatable, Sendable {
    var main: VaultFact
    /// Other facts that fit what you typed, three at most.
    var others: [VaultFact] = []

    var facts: [VaultFact] { [main] + others }
}

/// One fact of an answer, as the card writes it.
nonisolated struct VaultFact: Equatable, Sendable, Identifiable {
    enum Doubt: Sendable { case notSure, disagreement }

    let id: String
    /// "Passport number".
    let name: String
    /// "Passport number · Li". Whose it is, only when the vault has documents of more people.
    let label: String
    /// An ordinary value, with dates as "14 Mar 2029". Nil for a number, which stays sealed until a view draws it.
    let text: String?
    /// More about it, under the value: "In 3 months", or the dates of three doses.
    var detail: String?
    /// A number or a date, for letters that can't be mixed up.
    var isCode = false
    var doubt: Doubt?
    let person: String
    let source: KnowledgeSource
    /// "Passport · Li".
    let sourceLabel: String
    /// "Expired 2 Apr 2019", when its document isn't in use any more.
    var ended: String?
    /// Where the value is stored, to open its document there.
    let field: String
    let factID: String?
    /// A number's sealed value, which `VaultAnswers` adds.
    var number: SealedNumber?

    var isNumber: Bool { text == nil }
}

// MARK: Finding

nonisolated extension VaultAnswer {
    /// The answer to `text`. Nil when it isn't clearly asked for.
    static func find(_ text: String, in knowledge: Knowledge) -> VaultAnswer? {
        if let answer = VaultQuestion(text, knowledge).answer { return answer }
        guard let before = beforeUnfinishedWord(text, in: knowledge) else { return nil }
        return VaultQuestion(before, knowledge).answer
    }

    /// The documents that `text` names and nothing more, by content hash: "Mei's EAD", "our lease", "where is my
    /// passport". The words of a question aren't in any document, so the search can't find these on its own.
    static func documents(named text: String, in knowledge: Knowledge) -> Set<String> {
        VaultQuestion(text, knowledge).namedDocuments
    }

    /// Questions that have an answer in these documents, to try: "my passport number".
    static func examples(in knowledge: Knowledge, limit: Int = 3) -> [String] {
        let family = knowledge.people.first { !$0.isOwner }?.name.possessive
        let questions = [
            "My passport number", family.map { "\($0) passport number" }, "When does my license expire", family.map { "\($0) birthday" },
            "How much is my rent", "What expires next", "My address", "My A-Number",
        ]
        return Array(questions.compactMap { $0 }.filter { find($0, in: knowledge) != nil }.prefix(limit))
    }

    /// "Rent at p" on the way to "Rent at Pine Ave": the text before the last word, while that word can still become
    /// one of your documents' words. So an answer stays while you type on, and doesn't come and go with each letter.
    private static func beforeUnfinishedWord(_ text: String, in knowledge: Knowledge) -> String? {
        let words = text.split(separator: " ")
        guard words.count > 1, let last = words.last, text.hasSuffix(last) else { return nil }
        let start = last.lowercased()
        // "The passport number of my son" isn't yours.
        guard KnowledgeTerms.relation(start) == nil else { return nil }
        let isName = knowledge.people.contains { $0.name.lowercased().hasPrefix(start) }
        // From four letters on, the start of a word finds it already.
        let isWord = start.count < 4 && (KnowledgeQuestion.stopWords.contains { $0.hasPrefix(start) } || knowledge.topics.contains { $0.terms.contains { $0.hasPrefix(start) } })
        return isName || isWord ? words.dropLast().joined(separator: " ") : nil
    }
}

/// What you typed, read as a question about your documents.
private nonisolated struct VaultQuestion {
    let knowledge: Knowledge
    /// Its words as you typed them.
    private let raw: Set<String>
    private let question: KnowledgeQuestion

    init(_ text: String, _ knowledge: Knowledge) {
        self.knowledge = knowledge
        // iOS types a curly apostrophe. Then everyday ways to ask, in the words of the documents: the answer to
        // "how old is Emma" is her birth date, with her age under it.
        let text = text.replacingOccurrences(of: "’", with: "'")
            .replacing(#/\bhow old\b/#.ignoresCase(), with: "birthday")
            .replacing(#/\b(ssn|ss#|social(?!\s+s))/#.ignoresCase(), with: "social security number")
        var question = KnowledgeQuestion(text, knowledge: knowledge)
        // "Mei's name": all of it.
        if question.words == ["name"], question.isMine || !question.named.isEmpty { question.words = ["full", "name"] }
        (self.raw, self.question) = (Set(KnowledgeText.words(text)), question)
    }

    private var named: [String] { question.named }
    private var isMine: Bool { question.isMine }

    var answer: VaultAnswer? {
        guard !question.words.isEmpty, !question.isAboutSomeoneElse, !question.hasMoreYears, !isDocumentName else { return nil }
        return comingUp ?? trips ?? home ?? move ?? fact
    }

    // MARK: Documents by name

    /// Words that go with a document without saying which.
    private static let documentWords: Set<String> = [
        "document", "documents", "card", "cards", "file", "files", "paper", "papers", "pdf", "scan", "copy", "photo", "picture", "where", "where's",
        "open", "new", "old", "current", "latest", "first", "last", "s",
    ]

    /// Words of a document's name that don't name it on their own: "work" isn't the work permit.
    private static let partWords: Set<String> = ["work", "employment", "authorization", "travel", "history", "record", "state", "permanent", "resident", "agreement"]

    private struct Document {
        let id: String
        let person: String
        /// What people call its kind, and the words of its title.
        let kindWords: Set<String>
        let words: Set<String>
        let source: KnowledgeSource
    }

    private var documents: [Document] {
        var found: [String: Document] = [:]
        for source in knowledge.topics.lazy.flatMap(\.claims).map(\.source) where found[source.documentID] == nil {
            guard let person = knowledge.holders[source.documentID] else { continue }
            let kind = source.kind.everydayWords
            let words = kind.union(KnowledgeText.words(source.title + " " + (source.country ?? "")))
            found[source.documentID] = Document(id: source.documentID, person: person, kindWords: kind, words: words, source: source)
        }
        return Array(found.values)
    }

    /// Whether the words are a document's name: the search finds it, and there's nothing to answer. "My insurance"
    /// can still ask for more than the document called Insurance card; "my passport" can't.
    private var isDocumentName: Bool {
        let words = nameWords
        guard words.count != 1 || !Self.partWords.contains(words[0]) else { return false }
        let asks = !raw.isDisjoint(with: ["my", "what", "what's", "whats", "who", "who's", "how", "when", "is", "was", "did", "does"])
        return documents.contains { document in
            isMeant(document) && words.allSatisfy { matches($0, asks ? document.kindWords : document.words) }
        }
    }

    /// Of the country and the year in the question, if there is one.
    private func isMeant(_ document: Document) -> Bool {
        (!question.isUS || document.source.isUS) && (question.year == nil || document.source.year == question.year) && !question.hasMoreYears
    }

    var namedDocuments: Set<String> {
        let words = nameWords
        // Some of it has to say which: a person, or a word of the document.
        guard !words.isEmpty || !named.isEmpty, words.count != 1 || !Self.partWords.contains(words[0]) else { return [] }
        let people = !named.isEmpty ? named : isMine ? [knowledge.owner].compactMap { $0 } : []
        return Set(documents.filter { document in
            (people.isEmpty || people.contains(document.person)) && isMeant(document) && words.allSatisfy { matches($0, document.words) }
        }.map(\.id))
    }

    /// The words that can be a document's name.
    private var nameWords: [String] { question.words.filter { !Self.documentWords.contains($0) } }

    /// The word, or the start of it: "pass" while you type "passport". "Rent" isn't the start of a rental agreement:
    /// it's a fact.
    private func matches(_ word: String, _ words: Set<String>) -> Bool {
        if words.contains(word) { return true }
        return word.count >= 3 && words.contains { $0.hasPrefix(word) }
            && !knowledge.topics.contains { KnowledgeText.words($0.name.components(separatedBy: " · ").last ?? "").contains(word) }
    }

    // MARK: One fact

    private var fact: VaultAnswer? {
        let matches = matches
        guard let top = matches.first, !isTie(matches) else { return nil }
        guard let claim = RuleAnswerer.picked(from: top.topic, question) else { return nil }
        var main = fact(top.topic, claim)
        if question.wantsCount, top.topic.behavior == .event { main = count(top.topic) ?? main }

        // Your other documents of the kind that are in use, when you didn't say which: a visa for each country. A second
        // scan has the same dates.
        var claims = [claim]
        if top.topic.behavior == .credential, !question.wantsPast, !question.wantsFirst {
            for other in RuleAnswerer.claims(of: top.topic, question) where other.validUntil != nil && !other.isEnded {
                if RuleAnswerer.overlap(other, question) >= RuleAnswerer.overlap(claim, question),
                   !claims.contains(where: { RuleAnswerer.sameAnswer($0.value, other.value) || ($0.validFrom, $0.validUntil) == (other.validFrom, other.validUntil) }) { claims.append(other) }
            }
        }
        // Each dose of a year.
        if top.topic.behavior == .event, question.wantsEach, !question.wantsCount {
            claims += RuleAnswerer.counted(in: top.topic, question).filter { $0.date != claim.date }
        }
        var others = claims.dropFirst().prefix(3).map { fact(top.topic, $0) }
        func add(_ topic: KnowledgeTopic) {
            guard others.count < 3, let claim = RuleAnswerer.picked(from: topic, question) else { return }
            // You all live at one address, but two people born in one country are two answers.
            let isTheirOwn = topic.behavior == .identity && topic.person != top.topic.person
            guard isTheirOwn || !claims.contains(where: { RuleAnswerer.sameAnswer($0.value, claim.value) }) else { return }
            let fact = fact(topic, claim)
            // Another address of the same person is an old one, or a mistake.
            guard !([main] + others).contains(where: { $0.person == fact.person && $0.name == fact.name }) else { return }
            claims.append(claim)
            others.append(fact)
        }
        // The same for the others you named, or for the rest of the family when you didn't say whose.
        for topic in knowledge.topics where topic.person != top.topic.person && Self.kind(of: topic) == Self.kind(of: top.topic) {
            if named.isEmpty ? !isMine : named.contains(topic.person) { add(topic) }
        }
        for match in matches.dropFirst() where match.score > top.score * 0.5 && isAlsoNamed(match.topic) { add(match.topic) }
        return VaultAnswer(main: main, others: others)
    }

    /// The topics that are about all of what you typed, best first.
    private var matches: [KnowledgeMatch] {
        let found = fitting(question)
        guard found.isEmpty else { return found }
        // "Passport number" when only Mei has one.
        guard named.isEmpty, !isMine else { return [] }
        var everyone = question
        everyone.isEveryone = true
        return fitting(everyone)
    }

    private func fitting(_ question: KnowledgeQuestion) -> [KnowledgeMatch] {
        KnowledgeSearch.search(question, in: knowledge, limit: 24).filter { match in
            match.topic.current != nil && RuleAnswerer.covers(match.topic, question) && asks(question, for: match.topic)
        }
    }

    /// Whether the words ask for this fact, and don't only name its document: "passport number", not "passport".
    private func asks(_ question: KnowledgeQuestion, for topic: KnowledgeTopic) -> Bool {
        // "Valid until" asks for the end.
        let asked = Set(question.words), generic = RuleAnswerer.genericWords.subtracting(["valid", "until"])
        guard !asked.isSubset(of: generic) else { return false }
        let field = Self.fieldWords(of: topic)
        // An amount isn't the answer to "when do I pay the rent".
        if question.asksWhen, topic.behavior != .event, topic.current?.value.text.flatMap(KnowledgeText.date) == nil { return false }
        let name = Self.nameWords(of: topic)
        return asked.contains { word in
            // "Rent" is the rent, also when a document has it in its title.
            if field.exact.contains(word), !generic.contains(word) || !name.contains(word) { return true }
            guard !name.contains(word) else { return false }
            return field.all.contains(word) || !generic.contains(word) && (
                !KnowledgeTerms.related(word).subtracting(generic).isDisjoint(with: field.all)
                    || word.count >= 4 && field.all.contains { $0.count >= 4 && ($0.hasPrefix(word) || word.hasPrefix($0)) }
            )
        }
    }

    /// Whether another fact is about what you typed too, in these very words: "employer address" for "employer". A
    /// word like "number" isn't enough, and every other word has to be in it or in the name of its document.
    private func isAlsoNamed(_ topic: KnowledgeTopic) -> Bool {
        let words = Set(question.words).subtracting(RuleAnswerer.genericWords)
        let field = Self.fieldWords(of: topic).all, name = Self.nameWords(of: topic)
        func has(_ word: String, _ words: Set<String>) -> Bool { words.contains(word) || word.count >= 4 && words.contains { $0.hasPrefix(word) } }
        return words.contains { has($0, field) } && words.allSatisfy { has($0, field) || has($0, name) }
    }

    /// The words that name the document a topic's answer is from.
    private static func nameWords(of topic: KnowledgeTopic) -> Set<String> {
        guard let source = topic.current?.source else { return [] }
        return source.kind.everydayWords.union(KnowledgeText.words(source.title))
    }

    /// The words for a topic's fact, without the ones for its document.
    private static func fieldWords(of topic: KnowledgeTopic) -> (exact: Set<String>, all: Set<String>) {
        let parts = topic.name.components(separatedBy: " · ")
        // Without a form's box: "Box 16 · State wages".
        let exact = Set(KnowledgeText.words(parts.last ?? topic.name)).subtracting(KnowledgeQuestion.stopWords)
        var all = Set(KnowledgeText.words(parts.count > 1 ? parts.dropFirst().joined(separator: " ") : topic.name))
        if topic.id.contains("|vaccine|"), let family = topic.id.components(separatedBy: "|").last {
            all.formUnion(KnowledgeVaccines.synonyms(family).flatMap(KnowledgeText.words))
        } else if topic.behavior == .event {
            let sources = topic.claims.flatMap { KnowledgeText.words($0.source.title) } + KnowledgeText.words(parts[0])
            all.formUnion(Set(topic.terms).subtracting(sources + ["when"]))
        } else if let key = topic.current.flatMap({ FactKey(rawValue: $0.field) }) {
            all.formUnion(KnowledgeText.words(key.label))
        }
        return (exact, all)
    }

    /// Too close to call, and they don't say the same. The same fact of two people isn't a tie: each has its name.
    private func isTie(_ matches: [KnowledgeMatch]) -> Bool {
        guard let top = matches.first else { return false }
        // Without what the search takes off for a long name: "tax" is as much the income tax as the tax year.
        func score(_ match: KnowledgeMatch) -> Double { match.score * (1 + Double(KnowledgeText.words(match.topic.name).count) * 0.05) }
        // The whole name of one fact is that fact: "member ID" isn't Member services, nor "employer" its address.
        func isWhole(_ topic: KnowledgeTopic) -> Bool {
            let name = Self.fieldWords(of: topic).exact
            return !name.isEmpty && name.allSatisfy { word in question.words.contains { $0 == word || $0 == word + "s" || word == $0 + "s" } }
        }
        let isTopWhole = isWhole(top.topic)
        return matches.dropFirst().contains { match in
            (isTopWhole ? isWhole(match.topic) && match.score > top.score * 0.92 : max(match.score / top.score, score(match) / score(top)) > 0.92)
                && !RuleAnswerer.sameAnswer(match.topic.current?.value, top.topic.current?.value)
                && (match.topic.person == top.topic.person || Self.kind(of: match.topic) != Self.kind(of: top.topic))
        }
    }

    /// A topic without its person: "passport|documentNumber".
    private static func kind(of topic: KnowledgeTopic) -> Substring {
        topic.id.drop { $0 != "|" }
    }

    // MARK: More than one fact

    /// "What expires next", "expiring": the documents that end, the next one first.
    private var comingUp: VaultAnswer? {
        guard RuleAnswerer.asksWhatEnds(question) else { return nil }
        let facts = RuleAnswerer.upcoming(question, knowledge).prefix(4).map { fact($0.topic, $0.claim) }
        return facts.first.map { VaultAnswer(main: $0, others: Array(facts.dropFirst())) }
    }

    /// Days away in a year, or trips since one: a fact for each person asked about.
    private var trips: VaultAnswer? {
        let facts = RuleAnswerer.tripCounts(question, knowledge).compactMap { count -> VaultFact? in
            guard let topic = knowledge.topics.first(where: { $0.person == count.person && $0.id.hasSuffix("|travel|trips") }), let claim = topic.current else { return nil }
            switch count.counted {
            case .days(let days, let trips, let year):
                return fact(topic, claim, label: "Days outside the US in \(year)", text: "\(days) \(days == 1 ? "day" : "days")", detail: trips > 1 ? "\(trips) trips" : nil)
            case .trips(let trips, let period):
                return fact(topic, claim, label: "Trips abroad\(period)", text: "\(trips)")
            }
        }
        return facts.first.map { VaultAnswer(main: $0, others: Array(facts.dropFirst().prefix(3))) }
    }

    /// "How many flu shots": the number, and when they were.
    private func count(_ topic: KnowledgeTopic) -> VaultFact? {
        let claims = RuleAnswerer.counted(in: topic, question)
        guard let claim = claims.first else { return nil }
        let dates = claims.compactMap(\.date).sorted().map(\.display)
        let name = topic.name.components(separatedBy: " · ").last ?? topic.name
        let label = (topic.id.contains("|vaccine|") ? "\(name) doses" : name) + (question.year.map { " in \($0)" } ?? "")
        return fact(topic, claim, label: label, text: "\(claims.count)", detail: KnowledgeSpeech.list(dates))
    }

    /// "Where did I live in 2021".
    private var home: VaultAnswer? {
        guard let year = question.year, let found = RuleAnswerer.addressInYear(question, knowledge) else { return nil }
        return single(found, label: "Address in \(year)")
    }

    /// "When did we move out of Pine Ave": the end of that lease.
    private var move: VaultAnswer? { RuleAnswerer.moveDate(question, knowledge).flatMap { single($0) } }

    private func single(_ answer: KnowledgeAnswer, label: String? = nil) -> VaultAnswer? {
        guard let topic = answer.topicIDs.first.flatMap(knowledge.topic), let claim = topic.claims.first(where: { answer.sources.contains($0.source) }) else { return nil }
        return VaultAnswer(main: fact(topic, claim, label: label))
    }

    // MARK: Writing it

    private func fact(_ topic: KnowledgeTopic, _ claim: KnowledgeClaim, label: String? = nil, text: String? = nil, detail: String? = nil) -> VaultFact {
        let today = knowledge.today
        let source = claim.origin
        let isEdited = source.kind == .addedByYou
        // A lease is the household's.
        let isShared = claim.source.kind == .lease || knowledge.people.count < 2
        let label = label ?? self.label(of: topic, claim)
        let isHidden = claim.value.isSensitive && text == nil
        let key = FactKey(rawValue: claim.field)
        let value = isHidden ? nil : text ?? Self.written(topic.behavior == .event && claim.value.text?.isEmpty != false ? claim.date?.display ?? "" : claim.value.text ?? claim.value.spoken)
        var fact = VaultFact(
            id: "\(topic.id)#\(claim.id)#\(claim.date?.iso ?? "")", name: label, label: isShared ? label : "\(label) · \(topic.person)", text: value, detail: detail,
            person: topic.person, source: source,
            sourceLabel: isShared || isEdited ? source.title : "\(source.title) · \(topic.person)",
            field: claim.field, factID: claim.value.factID
        )
        fact.isCode = isHidden || (text == nil && (key?.isMonospaced == true || value.map(Self.isCode) == true))
        if claim.value.strength == .doubtful {
            fact.doubt = .notSure
        } else if topic.isConflict {
            fact.doubt = .disagreement
        }
        guard text == nil else { return fact }
        let date = claim.value.text.flatMap(KnowledgeText.date)
        let isEnd = key.map { [.expiryDate, .validUntil, .leaseEndDate, .admitUntil].contains($0) } ?? false
        if isEnd, let date {
            fact.detail = Self.away(date, from: today)
        } else if topic.id.hasSuffix("|identity|dateOfBirth"), question.year == nil, let date, date < today {
            let years = today.year - date.year - ((today.month, today.day) < (date.month, date.day) ? 1 : 0)
            fact.detail = years == 1 ? "1 year old" : years > 1 ? "\(years) years old" : nil
        }
        // An old passport still has the right birth date.
        if !isEnd, topic.behavior != .identity, topic.behavior != .event, let end = claim.validUntil, end < today {
            let isCard = [.passport, .greenCard, .employmentAuthorization, .visa, .driversLicense, .stateID, .other].contains(claim.source.kind)
            fact.ended = "\(isCard ? "Expired" : "Ended") \(end.display)"
        }
        return fact
    }

    /// The label, with which one it is: "Last trip abroad", "COVID-19, first on file", "Monthly rent in 2022".
    private func label(of topic: KnowledgeTopic, _ claim: KnowledgeClaim) -> String {
        let isFirst = RuleAnswerer.wantsFirst(topic, question) && question.year == nil
        guard topic.behavior == .event else {
            let label = Self.label(of: topic, claim, today: knowledge.today)
            guard topic.behavior != .identity, FactKey(rawValue: claim.field)?.isDate != true else { return label }
            if isFirst { return "\(label), first on file" }
            return label + (claim.id == topic.current?.id ? "" : question.year.map { " in \($0)" } ?? "")
        }
        let isEarliest = isFirst && claim.date == topic.claims.last?.date, isLast = claim.date == topic.current?.date
        if topic.id.contains("|vaccine|"), let vaccine = topic.name.components(separatedBy: " · ").last {
            return isEarliest ? "\(vaccine), first on file" : isLast ? "\(vaccine), last dose" : "\(vaccine) dose"
        }
        let name = KnowledgeSpeech.topicName(topic)
        return isEarliest ? "First \(name) on file" : isLast ? "Last \(name)" : name.capitalizedFirst
    }

    /// "Passport number", "Lease ends", "Rent", "Mother’s maiden name".
    private static func label(of topic: KnowledgeTopic, _ claim: KnowledgeClaim, today: SimpleDate) -> String {
        let parts = topic.name.components(separatedBy: " · ")
        guard parts.count > 1, let last = parts.last else { return topic.name }
        let group = parts[0]
        switch topic.behavior {
        case .identity, .state: return "\(group.possessive) \(last.prefix(1).lowercased())\(last.dropFirst())"
        case .credential, .event: break
        }
        let isPast = claim.value.text.flatMap(KnowledgeText.date).map { $0 < today } ?? false
        switch FactKey(rawValue: claim.field) {
        case .documentNumber? where claim.source.kind != .i94 && claim.source.kind != .uscisNotice: return "\(group) number"
        case .expiryDate?: return "\(group) \(isPast ? "expired" : "expires")"
        case .issueDate?: return "\(group) issued"
        case .leaseStartDate?: return isPast ? "Lease started" : "Lease starts"
        case .leaseEndDate?: return isPast ? "Lease ended" : "Lease ends"
        case .validFrom?, .validUntil?, .uscisCategory?, .licenseClass?, .issuingAuthority?: return "\(group) \(last.lowercased())"
        default: return last
        }
    }

    /// Dates as "14 Mar 2029", also inside a longer value.
    private static func written(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).replacing(#/\b\d{4}-\d{2}-\d{2}\b/#) { SimpleDate(iso: String($0.output))?.display ?? String($0.output) }
    }

    /// A date alone, or something like "0047731" or "GRP-90".
    private static func isCode(_ text: String) -> Bool {
        if text.wholeMatch(of: #/\d{1,2} [A-Z][a-z]{2} \d{4}/#) != nil { return true }
        return text.count >= 5 && text.contains(where: \.isNumber) && text.allSatisfy { $0.isNumber || $0.isUppercase || $0 == "-" }
    }

    /// "In 12 days", "In 3 months", "2 years ago".
    static func away(_ date: SimpleDate, from today: SimpleDate) -> String? {
        let days = KnowledgeText.days(from: today, to: date)
        func written(_ count: Int, _ unit: String) -> String { "\(count) \(unit)\(count == 1 ? "" : "s")" }
        let length: String
        switch abs(days) {
        case 0: return "Today"
        case 1: return days > 0 ? "Tomorrow" : "Yesterday"
        case ..<60: length = written(abs(days), "day")
        case ..<730: length = written(Int((Double(abs(days)) / 30.44).rounded(.down)), "month")
        default: length = written(Int((Double(abs(days)) / 365.25).rounded(.down)), "year")
        }
        return days > 0 ? "In \(length)" : "\(length) ago"
    }
}

private nonisolated extension DocumentKind {
    /// What people call a document of this kind.
    var everydayWords: Set<String> {
        let names: [String] = switch self {
        case .passport: ["passport", "passports"]
        case .greenCard: ["green", "card", "permanent", "resident", "gc", "i-551"]
        case .employmentAuthorization: ["ead", "card", "work", "permit", "employment", "authorization", "i-766"]
        case .visa: ["visa", "visas"]
        case .driversLicense: ["driver", "drivers", "driver's", "driving", "license", "licence", "dl"]
        case .stateID: ["state", "id"]
        case .lease: ["lease", "leases", "rental", "tenancy", "agreement", "contract"]
        case .uscisNotice: ["uscis", "notice", "i-797"]
        case .i94: ["i-94", "i94", "record", "travel", "history"]
        case .other, .addedByYou: []
        }
        return Set(names)
    }
}
