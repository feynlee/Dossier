import Foundation
import FoundationModels

/// An answer to a question about your documents, with where it came from.
nonisolated struct KnowledgeAnswer: Sendable, Codable {
    enum Method: String, Sendable, Codable { case rules, onDevice, privateCloud }

    /// What Siri says. Never more than the last four characters of a sensitive number.
    var text: String
    var method: Method
    /// The topics the answer used, best first.
    var topicIDs: [String]
    /// The documents behind it, for the snippet and "open in Dossier".
    var sources: [KnowledgeSource]
    /// A sensitive value the answer refers to, which the snippet can reveal after Face ID.
    var hiddenFactID: String?
    var found: Bool
    /// Why a model's reply was not used, for the answer evaluation: never spoken.
    var note: String?

    static let notFound = "I couldn’t find that in your documents."
}

// MARK: Rules

/// Answers the questions plain rules can: one topic's value, counts of events, a year in your address history,
/// days abroad, what expires next. Instant and offline; the model handles the rest.
nonisolated enum RuleAnswerer {
    static func answer(_ question: KnowledgeQuestion, in knowledge: Knowledge) -> KnowledgeAnswer? {
        guard !question.isAboutSomeoneElse, !question.hasMoreYears else { return nil }
        if question.wantsExpiries, asksWhatEnds(question) { return expiries(question, knowledge) }
        if let trips = travel(question, knowledge) { return trips }
        if let home = addressInYear(question, knowledge) { return home }
        if let moved = moveDate(question, knowledge) { return moved }
        // Only topics that cover what the question is about: "when was my I-485 approved" must not be answered
        // with the one date topic that matches "when".
        let matches = KnowledgeSearch.search(question, in: knowledge, limit: 8).filter { covers($0.topic, question) }
        guard let top = matches.first else { return nil }
        // Too close to call: leave it to the model.
        // (Two topics saying the same thing, such as your birth date on the marriage certificate, aren't a tie.)
        if matches.count > 1, matches[1].score > top.score * 0.92, !sameAnswer(matches[1].topic.current?.value, top.topic.current?.value) { return nil }
        let topic = top.topic
        let subject = KnowledgeSpeech.subject(topic.person, knowledge: knowledge)
        let events = topic.behavior == .event ? counted(in: topic, question) : []
        if !events.isEmpty, question.wantsCount || question.wantsEach && events.count > 1 {
            let dates = events.compactMap(\.date).sorted().map(\.spoken)
            return make("\(subject.capitalizedFirst) \(subject == "you" ? "have" : "has") \(events.count) on file: \(dates.joined(separator: ", ")).", topic, events)
        }
        guard let claim = picked(from: topic, question) else { return nil }
        let end = claim.value.isEdited ? ", edited by you." : claim.source.title.isEmpty ? "." : ", from \(claim.source.title)."
        return make(KnowledgeSpeech.sentence(topic, claim, knowledge: knowledge, question: question) + end, topic, [claim])
    }

    /// Words that say what kind of answer is wanted rather than what it's about.
    static let genericWords: Set<String> = ["when", "where", "who", "date", "day", "number", "first", "last", "current", "new", "now", "today", "name",
                                            "until", "valid", "s", "much", "long", "ago", "recent", "latest", "most", "kind", "need", "needs", "total", "per"]

    /// Whether two values say the same thing: the same date in any spelling, or the same letters and digits.
    static func sameAnswer(_ a: KnowledgeValue?, _ b: KnowledgeValue?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        if let x = a.text.flatMap(KnowledgeText.date), let y = b.text.flatMap(KnowledgeText.date) { return x == y }
        guard let x = a.comparable, let y = b.comparable else { return false }
        return KnowledgeText.compact(x) == KnowledgeText.compact(y)
    }

    /// Whether a topic is about every specific word of the question. Seen in testing with half: "blood type" was
    /// answered with the blood pressure, "primary care doctor" with the insurance card's primary care copay,
    /// "emergency contact" with its emergency room copay. With all but one: "Emma's green card" with yours.
    static func covers(_ topic: KnowledgeTopic, _ question: KnowledgeQuestion) -> Bool {
        // "My father's name", "my mother's maiden name": only a detail about that relative answers it, and only
        // one about the thing asked (not the father's phone).
        for relation in question.missingRelatives {
            guard topic.relative == relation else { return false }
            let parts = topic.id.components(separatedBy: "|")
            let asked = Set(question.words).subtracting(KnowledgeTerms.relationWords(relation))
            let label = Set(KnowledgeText.words(parts[4]) + KnowledgeText.words(topic.name.lowercased()))
            if !asked.isEmpty, asked.isDisjoint(with: label), !asked.contains(where: { KnowledgeTerms.related($0).contains { label.contains($0) } }) { return false }
        }
        if KnowledgeSearch.hint(question, topic, isDate: false) == 0.5 || claims(of: topic, question).isEmpty { return false }
        // "Which documents expired in 2024" isn't about a document's number.
        if question.words.contains("documents") { return false }
        // The "most recent date of entry" on an I-94 isn't your first entry.
        if wantsFirst(topic, question), topic.behavior != .event, KnowledgeText.words(topic.name).contains(where: ["last", "latest", "recent"].contains) { return false }
        // Your immigration status isn't the answer to "green card number", nor a date to "birth certificate number".
        let numbers: Set = ["number", "numbers", "no", "num"]
        if !numbers.isDisjoint(with: question.words), topic.current?.value.isSensitive != true,
           numbers.union(["id"]).union(KnowledgeTerms.related("phone")).isDisjoint(with: topic.terms) { return false }
        return fits(question.words, topic, question)
    }

    /// Whether a topic is about these words of a question. A generic one fits every topic.
    static func fits(_ words: some Sequence<String>, _ topic: KnowledgeTopic, _ question: KnowledgeQuestion) -> Bool {
        // Without its person: the question's words have no names in them any more, so "Danielle" isn't Daniel.
        let terms = Set(topic.terms).subtracting(KnowledgeText.words(topic.person))
        let own = Set(KnowledgeText.words(([topic.name, topic.current?.value.text ?? ""] + topic.claims.map(\.source.title)).joined(separator: " ")))
        return words.allSatisfy { word in
            if genericWords.contains(word) || word.allSatisfy(\.isNumber) || terms.contains(word) { return true }
            // These words find a topic, but don't say the same: another card isn't the green card, nor an exam the doctor.
            if !KnowledgeTerms.related(word).subtracting(["number", "card", "id", "work", "exam", "medical", "who"]).isDisjoint(with: own) { return true }
            // "Erik's" isn't Eriksson.
            if question.possessives.contains(word) { return terms.contains(word + "'s") }
            return word.count >= 4 && terms.contains { $0.count >= 4 && ($0.hasPrefix(word) || word.hasPrefix($0)) }
        }
    }

    /// A topic's claims that a question can be about: all of them, or the ones of the country and the year it names, the
    /// best one first.
    static func claims(of topic: KnowledgeTopic, _ question: KnowledgeQuestion) -> [KnowledgeClaim] {
        let claims = question.isUS ? topic.claims.filter(\.source.isUS) : topic.claims
        guard let year = question.year, topic.behavior != .identity else { return claims }
        // A dose has its own date, whatever record it's on.
        if topic.behavior == .event { return claims.filter { $0.date?.year == year } }
        let ranked = claims.enumerated().map { (claim: $0.element, fit: fit($0.element, year, today: question.today), order: -$0.offset) }
        let fits = ranked.filter { $0.fit > 0 }.sorted { ($0.fit, $0.order) > ($1.fit, $1.order) }.map(\.claim)
        // "Is my passport valid in 2031" is about the one you have. "My 2031 passport" isn't.
        let asksEnd = fits.isEmpty && year >= question.today.year && !question.isYearNamed && endKeys.contains(topic.current?.field ?? "")
            && !KnowledgeTerms.related("expires").isDisjoint(with: question.words)
        return asksEnd ? claims : fits
    }

    /// How well a claim fits a year: best when its document is known by it, else by the days it held. 0 when it says
    /// nothing about that year.
    private static func fit(_ claim: KnowledgeClaim, _ year: Int, today: SimpleDate) -> Int {
        // You live in one home at a time, whatever its lease is called.
        let isHome = claim.source.kind == .lease || claim.source.kind == .addedByYou
        if !isHome, claim.source.year == year { return 1000 }
        // A home and a status hold until now when they have no end. You can move while a card with your address is valid.
        let holds = isHome || claim.field == "status" || claim.validUntil != nil && claim.field != FactKey.address.rawValue
        return holds ? daysIn(year, claim, today: today) : 0
    }

    /// Whether the earliest one is asked for. "First month's rent" can be a fact's own name.
    static func wantsFirst(_ topic: KnowledgeTopic, _ question: KnowledgeQuestion) -> Bool {
        question.wantsFirst && !KnowledgeText.words(topic.name).contains("first")
    }

    /// The claim that answers: from the document the question names, else today's. For an "old" one, the one before
    /// today's, or nothing. For the "first" one, the earliest on file.
    static func picked(from topic: KnowledgeTopic, _ question: KnowledgeQuestion) -> KnowledgeClaim? {
        if wantsFirst(topic, question) { return first(in: topic, question) }
        let claims = claims(of: topic, question)
        // The year says which one already.
        guard question.wantsPast, question.year == nil, topic.behavior != .identity else { return named(in: claims, question) ?? claims.first }
        let old = claims.dropFirst().filter { claim in
            // Someone with two passports in use has no old one.
            let isInUse = topic.behavior == .credential && claim.validUntil != nil && !claim.isEnded
            return !isInUse && !sameAnswer(claim.value, claims[0].value)
        }
        return named(in: old, question) ?? old.first
    }

    /// The earliest claim. Nil when one has no date, or when it says itself that it isn't the first: "dose 2".
    private static func first(in topic: KnowledgeTopic, _ question: KnowledgeQuestion) -> KnowledgeClaim? {
        // There is one nationality, not a first and a last one.
        guard topic.behavior != .identity else { return nil }
        let isEvent = topic.behavior == .event, claims = isEvent ? counted(in: topic, question) : claims(of: topic, question)
        // A trip has its own day. The record it's on starts on another one.
        func date(_ claim: KnowledgeClaim) -> SimpleDate? { isEvent ? claim.date : claim.validFrom ?? claim.date }
        guard claims.allSatisfy({ date($0) != nil }), let first = claims.min(by: { date($0)! < date($1)! }) else { return nil }
        if isEvent { return question.words.contains("booster") || first.label?.contains(#/dose [2-9]|booster/#.ignoresCase()) != true ? first : nil }
        // Your employer isn't the answer to "when was my first day at work".
        return question.asksWhen && first.value.text.flatMap(KnowledgeText.date) == nil ? nil : first
    }

    /// The events that "how many" is about: every dose, or only the ones of the brand or the number asked for.
    static func counted(in topic: KnowledgeTopic, _ question: KnowledgeQuestion) -> [KnowledgeClaim] {
        let claims = claims(of: topic, question)
        // Some records have the brand after the date.
        let names = KnowledgeVaccines.synonyms(topic.id.components(separatedBy: "|").last ?? "")
        func words(_ claim: KnowledgeClaim) -> [String] { KnowledgeText.words(claim.label ?? "") + KnowledgeText.words(claim.value.text ?? "").filter(names.contains) }
        let specific = question.words.filter { word in claims.contains { words($0).contains(word) } }
        guard !specific.isEmpty else { return claims }
        return claims.filter { claim in specific.contains { words(claim).contains($0) } }
    }

    /// The value from the document the question names, when it names one other than today's ("rent at Pine Ave").
    static func named(in claims: [KnowledgeClaim], _ question: KnowledgeQuestion) -> KnowledgeClaim? {
        guard let best = claims.max(by: { overlap($0, question) < overlap($1, question) }) else { return nil }
        return overlap(best, question) > overlap(claims[0], question) ? best : nil
    }

    /// How many words of the question name a claim's document.
    static func overlap(_ claim: KnowledgeClaim, _ question: KnowledgeQuestion) -> Int {
        let words = [claim.source.title, claim.label, claim.source.country].flatMap { KnowledgeText.words($0 ?? "") }
        return Set(question.words.filter { $0.count > 2 && !genericWords.contains($0) }).intersection(words).count
    }

    /// "Where did we live in 2024?": the home on file for that year, from leases and your own edits.
    static func addressInYear(_ question: KnowledgeQuestion, _ knowledge: Knowledge) -> KnowledgeAnswer? {
        let words = Set(question.words), asking: Set = ["live", "lived", "living", "address", "home", "reside", "resided", "stay", "stayed"]
        guard let year = question.year, !words.isDisjoint(with: asking) else { return nil }
        let people = question.isEveryone ? [knowledge.owner].compactMap { $0 } + question.people : question.people
        for person in people {
            guard let topic = knowledge.topics.first(where: { $0.person == person && $0.id.hasSuffix("|state|address") }) else { continue }
            let homes = topic.claims.filter { claim in
                guard let from = claim.validFrom ?? claim.date else { return false }
                let to = claim.validUntil ?? knowledge.today
                return from.year <= year && year <= to.year && (claim.source.kind == .lease || claim.source.kind == .addedByYou)
            }
            // The home that covers most of the year.
            guard let home = homes.max(by: { daysIn(year, $0, today: knowledge.today) < daysIn(year, $1, today: knowledge.today) }),
                  // Not where Emma lived, nor the address of your employer.
                  fits(words.subtracting(asking).subtracting(KnowledgeText.words(home.value.spoken)), topic, question) else { continue }
            let lived = question.isEveryone ? "you lived" : person == knowledge.owner ? "you lived" : "\(person) lived"
            return make("In \(year) \(lived) at \(home.value.spoken).", topic, [home])
        }
        return nil
    }

    private static func daysIn(_ year: Int, _ claim: KnowledgeClaim, today: SimpleDate) -> Int {
        guard let from = claim.validFrom ?? claim.date, let first = SimpleDate(year: year, month: 1, day: 1), let last = SimpleDate(year: year, month: 12, day: 31) else { return 0 }
        let start = max(from, first), end = min(claim.validUntil ?? today, last)
        return end < start ? 0 : (end.year - start.year) * 366 + (end.month - start.month) * 31 + end.day - start.day
    }

    /// "When did we move out of Pine Ave?": the end (or start) of the lease for the place named.
    static func moveDate(_ question: KnowledgeQuestion, _ knowledge: Knowledge) -> KnowledgeAnswer? {
        let text = question.text.lowercased()
        let out = ["move out", "moved out", "leave", "left"].contains { text.contains($0) }
        let into = ["move in", "moved in", "move to", "moved to", "move into", "moved into"].contains { text.contains($0) }
        guard out || into else { return nil }
        let field = out ? FactKey.leaseEndDate.rawValue : FactKey.leaseStartDate.rawValue
        let people = question.isEveryone ? [knowledge.owner].compactMap { $0 } + question.people + [KnowledgeBuilder.household] : question.people + [KnowledgeBuilder.household]
        let moving: Set = ["move", "moved", "out", "into", "leave", "left"]
        let asked = Set(question.words.filter { $0.count > 2 && !genericWords.contains($0) && !moving.contains($0) })
        var best: (KnowledgeTopic, KnowledgeClaim, Int)?
        for topic in knowledge.topics where people.contains(topic.person) && topic.id.hasSuffix("|\(field)") {
            for claim in topic.claims where claim.field == field {
                let words = Set(KnowledgeText.words(claim.source.title) + KnowledgeText.words(claim.label ?? ""))
                let score = words.intersection(asked).count
                if score > (best?.2 ?? 0), fits(Set(question.words).subtracting(moving).subtracting(words), topic, question) { best = (topic, claim, score) }
            }
        }
        guard let best else { return nil }
        let (topic, claim) = (best.0, best.1)
        // The lease's own date, shortened by an addendum or the next lease when one ended it early.
        guard let date = (out ? claim.validUntil : claim.validFrom) ?? claim.value.text.flatMap(KnowledgeText.date),
              question.year == nil || question.year == date.year else { return nil }
        let subject = question.isEveryone ? "you" : KnowledgeSpeech.subject(topic.person, knowledge: knowledge)
        let move = date < knowledge.today ? "moved" : subject == "you" ? "move" : "moves"
        let verb = "\(move) \(out ? "out" : "in")"
        return make("\(subject.capitalizedFirst) \(verb) on \(date.spoken), from \(claim.source.title).", topic, [claim])
    }

    static func make(_ text: String, _ topic: KnowledgeTopic, _ claims: [KnowledgeClaim]) -> KnowledgeAnswer {
        KnowledgeAnswer(
            text: text, method: .rules, topicIDs: [topic.id], sources: Array(Set(claims.map(\.origin))).sorted { $0.title < $1.title },
            hiddenFactID: claims.first { $0.value.isSensitive }?.value.factID, found: true
        )
    }

    /// Whether a question asks for whatever ends next: "what expires next", and not "does my passport expire before…".
    static func asksWhatEnds(_ question: KnowledgeQuestion) -> Bool {
        let ending: Set = ["expire", "expires", "expiring", "expiry", "expiration", "ends", "ending", "renew", "renewal"]
        let filler: Set = ["next", "soon", "first", "end", "before", "need", "document", "documents", "card", "cards", "anything", "something", "what", "when",
                           "everyone", "family"]
        let words = question.words.filter { !$0.allSatisfy(\.isNumber) }
        return words.contains(where: ending.contains) && words.allSatisfy { ending.contains($0) || filler.contains($0) }
    }

    private static let endKeys: Set<String> = Set([FactKey.expiryDate, .validUntil, .leaseEndDate, .admitUntil].map(\.rawValue))

    /// The documents in use that end, the next one first: in the year the question names, when it names one. Everybody's,
    /// unless it says whose.
    static func upcoming(_ question: KnowledgeQuestion, _ knowledge: Knowledge) -> [(topic: KnowledgeTopic, claim: KnowledgeClaim, date: SimpleDate)] {
        let people = question.named.isEmpty && (question.isEveryone || !question.isMine) ? knowledge.people.map(\.name) : question.people
        // A card that says both "expires" and "valid until" ends once.
        var seen = Set<String>()
        return knowledge.topics
            .filter { $0.behavior == .credential && people.contains($0.person) }
            .flatMap { topic in topic.claims.map { (topic: topic, claim: $0) } }
            .compactMap { topic, claim -> (topic: KnowledgeTopic, claim: KnowledgeClaim, date: SimpleDate)? in
                guard endKeys.contains(claim.field), !claim.isEnded, !question.isUS || claim.source.isUS,
                      let date = claim.value.text.flatMap(KnowledgeText.date), date >= knowledge.today else { return nil }
                if let year = question.year, question.isBeforeYear ? date.year >= year : question.isUntilYear ? date.year > year : date.year != year { return nil }
                return (topic, claim, date)
            }
            .sorted { $0.date < $1.date }
            .filter { seen.insert("\($0.claim.source.documentID)|\($0.date.iso)").inserted }
    }

    static func expiries(_ question: KnowledgeQuestion, _ knowledge: Knowledge) -> KnowledgeAnswer? {
        let upcoming = upcoming(question, knowledge)
        guard !upcoming.isEmpty else {
            // It only looks ahead: something may have ended in 2024.
            if let year = question.year, year < knowledge.today.year { return nil }
            let limit = question.isBeforeYear ? "before" : question.isUntilYear || question.year == knowledge.today.year ? "by the end of" : "in"
            return KnowledgeAnswer(text: "Nothing on file expires \(question.year.map { "\(limit) \($0)" } ?? "soon").", method: .rules, topicIDs: [], sources: [], found: true)
        }
        let shown = question.words.contains("next") || question.wantsFirst ? Array(upcoming.prefix(1)) : upcoming
        let list = shown.map { topic, _, date in
            "\(KnowledgeSpeech.subject(topic.person, knowledge: knowledge).possessive) \(topic.name.components(separatedBy: " · ").first!.lowercased()) on \(date.spoken)"
        }
        return KnowledgeAnswer(
            text: "Coming up: \(KnowledgeSpeech.list(list)).", method: .rules, topicIDs: shown.map(\.topic.id), sources: shown.map(\.claim.source), found: true
        )
    }

    /// What a question about trips abroad counts, for one person.
    struct TripCount: Equatable {
        enum Counted: Equatable {
            case days(Int, trips: Int, year: Int)
            /// "since 2020", "in 2024", or nothing.
            case trips(Int, period: String)
        }

        var person: String
        var counted: Counted
    }

    private static let tripWords: Set<String> = [
        "trips", "trip", "days", "day", "outside", "abroad", "away", "overseas", "travel", "traveled", "travelled", "country",
        "take", "took", "taken", "make", "made", "go", "went", "gone", "leave", "left", "spend", "spent", "stay", "stayed", "since", "total",
    ]

    /// Trips are counted for each person asked about, the owner first: yours are never added to Mei's.
    static func tripCounts(_ question: KnowledgeQuestion, _ knowledge: Knowledge) -> [TripCount] {
        let words = Set(question.words)
        // Another word asks for something else: the trips of someone who isn't here, or the ones to Japan.
        guard words.allSatisfy({ tripWords.contains($0) || $0.allSatisfy(\.isNumber) }) else { return [] }
        let travellers = question.people
            .sorted { ($0 == knowledge.owner ? 0 : 1, $0) < ($1 == knowledge.owner ? 0 : 1, $1) }
            .map { person in (person: person, trips: knowledge.trips.filter { $0.person == person }) }
            .filter { !$0.trips.isEmpty }
        if question.wantsDays, let year = question.year, words.contains("outside") || words.contains("abroad") || words.contains("away") {
            return travellers.map { person, trips in
                let days = trips.map { $0.daysAbroad(in: year, today: knowledge.today) }
                return TripCount(person: person, counted: .days(days.reduce(0, +), trips: days.count { $0 > 0 }, year: year))
            }
        }
        guard question.wantsCount, words.contains("trips") || words.contains("trip") else { return [] }
        return travellers.map { person, trips in
            let count = trips.count { trip in question.sinceYear.map { trip.departure.year >= $0 } ?? question.year.map { trip.departure.year == $0 } ?? true }
            return TripCount(person: person, counted: .trips(count, period: question.sinceYear.map { " since \($0)" } ?? question.year.map { " in \($0)" } ?? ""))
        }
    }

    static func travel(_ question: KnowledgeQuestion, _ knowledge: Knowledge) -> KnowledgeAnswer? {
        let sentences = tripCounts(question, knowledge).map { count in
            let subject = KnowledgeSpeech.subject(count.person, knowledge: knowledge)
            switch count.counted {
            case .days(let days, let trips, let year):
                return "In \(year) \(subject) spent \(days) day\(days == 1 ? "" : "s") outside the US, over \(trips) trip\(trips == 1 ? "" : "s")."
            case .trips(let trips, let period):
                return "\(subject == "you" ? "You’ve" : "\(subject) has") taken \(trips) trip\(trips == 1 ? "" : "s") abroad\(period)."
            }
        }
        guard !sentences.isEmpty else { return nil }
        return KnowledgeAnswer(text: sentences.joined(separator: " "), method: .rules, topicIDs: [], sources: [], found: true)
    }
}

// MARK: Speech

nonisolated enum KnowledgeSpeech {
    /// "you" for the owner, otherwise their name.
    static func subject(_ person: String, knowledge: Knowledge) -> String {
        person == knowledge.owner || person == KnowledgeBuilder.household ? "you" : person
    }

    /// "Vaccinations · Tetanus (Td, Tdap, DTaP)" → "tetanus (td, tdap, dtap) dose": one of an event's many.
    static func topicName(_ topic: KnowledgeTopic) -> String {
        let parts = topic.name.components(separatedBy: " · ")
        guard topic.behavior == .event else { return parts.map { $0.lowercased() }.joined(separator: " ") }
        if topic.id.hasSuffix("|travel|arrival") { return "entry to the US" }
        return topic.id.hasSuffix("|travel|trips") ? "trip abroad" : parts.last!.lowercased() + " dose"
    }

    /// A topic's value as a sentence without its full stop: "Your blood type is O Rh positive", "Mei’s passport
    /// expires 14 March 2029".
    static func sentence(_ topic: KnowledgeTopic, _ claim: KnowledgeClaim, knowledge: Knowledge, question: KnowledgeQuestion? = nil) -> String {
        let subject = subject(topic.person, knowledge: knowledge)
        let isFirst = question.map { RuleAnswerer.wantsFirst(topic, $0) && $0.year == nil } ?? false
        var name = topicName(topic)
        if topic.behavior == .event, let date = claim.date {
            // Records don't always go back to the first one.
            let which = isFirst && date == topic.claims.last?.date ? "first \(name) on file" : date == topic.current?.date ? "last \(name)" : name
            return "\(subject.possessive.capitalizedFirst) \(which) was on \(date.spoken)" + (claim.label.map { " (\($0))" } ?? "")
        }
        if let date = dateSentence(topic, claim, subject: subject, today: knowledge.today) { return date }
        // Its document may not say that it's an earlier one.
        let isEarlier = topic.behavior != .identity && claim.id != topic.current?.id
        if isFirst { name = "first \(name) on file" } else if isEarlier, let year = question?.year { name += " in \(year)" }
        let isPast = topic.behavior != .identity && claim.isEnded || isEarlier && question.map { $0.wantsFirst || $0.wantsPast || $0.year != nil } == true
        return "\(subject.possessive.capitalizedFirst) \(name) \(isPast ? "was" : "is") \(value(claim.value))"
    }

    /// "Your passport expires 14 March 2029", "Your lease ended 30 June 2026": dates read naturally.
    static func dateSentence(_ topic: KnowledgeTopic, _ claim: KnowledgeClaim, subject: String, today: SimpleDate) -> String? {
        guard let key = FactKey(rawValue: claim.field), key.isDate, let date = claim.value.text.flatMap(KnowledgeText.date) else { return nil }
        let thing = topic.name.components(separatedBy: " · ").first!.lowercased()
        let past = date < today
        let owner = subject.possessive.capitalizedFirst
        switch key {
        case .expiryDate, .validUntil, .admitUntil: return "\(owner) \(thing) \(past ? "expired" : "expires") \(date.spoken)"
        case .leaseEndDate: return "\(owner) \(thing) \(past ? "ended" : "ends") \(date.spoken)"
        case .leaseStartDate, .validFrom: return "\(owner) \(thing) \(past ? "started" : "starts") \(date.spoken)"
        case .issueDate: return "\(owner) \(thing) was issued \(date.spoken)"
        case .noticeDate: return "\(owner) \(thing) is dated \(date.spoken)"
        case .residentSince: return "\(subject == "you" ? "You've" : "\(subject) has") been a permanent resident since \(date.spoken)"
        case .dateOfBirth: return "\(subject == "you" ? "You were" : "\(subject) was") born on \(date.spoken)"
        default: return nil
        }
    }

    /// ISO dates read as "14 March 2029"; sensitive values as "a number ending in 4821".
    static func value(_ value: KnowledgeValue) -> String {
        guard let text = value.text else { return value.spoken }
        guard let regex = try? Regex(#"\b\d{4}-\d{2}-\d{2}\b"#) else { return text }
        var out = ""
        var rest = text.startIndex
        for match in text.matches(of: regex) {
            out += text[rest..<match.range.lowerBound]
            let found = String(text[match.range])
            out += SimpleDate(iso: found)?.spoken ?? found
            rest = match.range.upperBound
        }
        out += text[rest...]
        return out
    }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }
}

extension String {
    nonisolated var possessive: String {
        switch self.lowercased() {
        case "you": return "your"
        default: return hasSuffix("s") ? self + "’" : self + "’s"
        }
    }

    nonisolated var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: Model

@Generable(description: "An answer to a question about the person's own documents")
nonisolated struct KnowledgeModelReply {
    @Guide(description: "One or two short sentences to be spoken aloud, addressed to the person asking (you, your). Use only the facts given. Dates in words, like 14 March 2029. For a hidden number, say only that it ends in its last four characters. If the facts don't answer the question, say you couldn't find it in their documents.")
    var answer: String

    @Guide(description: "The ids of the facts the answer uses, such as F3, most important first. Empty if not found.")
    var factIDs: [String]

    @Guide(description: "answered when the facts answer the question; notFound otherwise.", .anyOf(["answered", "notFound"]))
    var outcome: String
}

/// Answers with a language model given the relevant facts as text. On this iPhone the model sees the topics
/// the search found; with Private Cloud Compute it sees every topic, so it can also answer questions the search
/// can't match. Sensitive numbers are never in the prompt: only their last four characters.
nonisolated struct ModelAnswerer {
    enum Engine: Sendable { case onDevice, privateCloud }

    static let instructions = """
        You answer questions about a person's own documents: passports, immigration papers, licences, leases, \
        medical and vaccination records, tax forms. You are given facts that were read from those documents, \
        already checked and reconciled: when documents disagree, the first value of a fact is the one to use \
        and its note says why. Answer from these facts only. Never guess or use outside knowledge. Keep the \
        answer short enough to be spoken. Say "you" for the person asking and use family members' names.
        """

    var engine: Engine

    func answer(_ question: KnowledgeQuestion, in knowledge: Knowledge) async throws -> KnowledgeAnswer {
        let topics: [KnowledgeTopic]
        switch engine {
        case .onDevice:
            topics = KnowledgeSearch.search(question, in: knowledge, limit: 10).map(\.topic)
        case .privateCloud:
            let relevant = question.isEveryone ? knowledge.topics : knowledge.topics.filter { question.people.contains($0.person) || question.maybeOwner.contains($0.person) }
            let found = KnowledgeSearch.search(question, in: knowledge, limit: 10).map(\.topic)
            topics = found + relevant.filter { topic in !found.contains { $0.id == topic.id } }
        }
        let context = KnowledgeContext.render(topics, knowledge: knowledge, question: question)
        let session = engine == .privateCloud
            ? LanguageModelSession(model: PrivateCloudComputeLanguageModel(), instructions: Self.instructions)
            : LanguageModelSession(model: SystemLanguageModel.default, instructions: Self.instructions)
        let prompt = "\(context.text)\n\nQuestion from \(knowledge.owner ?? "the owner"): \(question.text)"
        let reply = try await session.respond(to: prompt, generating: KnowledgeModelReply.self, options: GenerationOptions(samplingMode: .greedy)).content
        var cited = reply.factIDs.filter { context.ids[$0] != nil }
        // The on-device model sometimes cites the wrong line: "done by Dr. Priya Raman" citing the exam date
        // beside the name. Then the facts the answer does rest on are cited instead, if they're few.
        let checked = { (ids: [String]) in Self.isGrounded(reply.answer, in: context.header + ids.compactMap { context.lines[$0] } + [question.text]) }
        if reply.outcome == "answered", !cited.isEmpty, !checked(cited) {
            let given = context.lines.keys.sorted { $0.count == $1.count ? $0 < $1 : $0.count < $1.count }
            let resting = given.filter { checked(cited + [$0]) }
            if !resting.isEmpty, resting.count <= 2 { cited = resting + cited }
        }
        let used = cited.compactMap { context.ids[$0] }
        let claims = used.compactMap { knowledge.topic($0) }.flatMap(\.claims)
        // An answer must rest on the facts it cites. Seen in testing: with the right fact missing, the on-device
        // model made up a rent, a parking space, lab results and an employer's figures. It may repeat the
        // question's own words ("Your Immigration Medical Exam was with…").
        let isGrounded = checked(cited)
        let fitsRelation = Self.fitsRelation(used.compactMap { knowledge.topic($0) }, question)
        guard reply.outcome == "answered", !cited.isEmpty, isGrounded, fitsRelation else {
            let given = topics.map(\.id).joined(separator: ", ")
            let note = "outcome \(reply.outcome); cited \(reply.factIDs.joined(separator: " ")); grounded \(isGrounded); "
                + "relation \(fitsRelation); reply \"\(reply.answer)\"; given \(given)"
            return KnowledgeAnswer(text: KnowledgeAnswer.notFound, method: engine == .privateCloud ? .privateCloud : .onDevice,
                                   topicIDs: [], sources: [], found: false, note: note)
        }
        return KnowledgeAnswer(
            text: reply.answer, method: engine == .privateCloud ? .privateCloud : .onDevice, topicIDs: used,
            sources: Array(Set(used.compactMap { knowledge.topic($0)?.current?.origin })),
            hiddenFactID: used.first.flatMap { knowledge.topic($0)?.current }.flatMap { $0.value.isSensitive ? $0.value.factID : nil }
                ?? claims.first { $0.value.isSensitive }?.value.factID,
            found: reply.outcome == "answered"
        )
    }
}

nonisolated extension ModelAnswerer {
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// Whether every number and month the answer says is in the facts it rests on. Single digits are let
    /// through: they're counts the answer works out ("4 doses") and days of the month.
    static func isGrounded(_ answer: String, in lines: [String]) -> Bool {
        let facts = lines.joined(separator: "\n").lowercased()
        let known = Set(numbers(in: facts))
        for number in numbers(in: answer) where number.count > 1 && !known.contains(number) { return false }
        let words = Set(KnowledgeText.words(answer))
        for month in months where words.contains(month) && !facts.contains(month) { return false }
        // Names too: the on-device model answered "my mother's maiden name" with a made-up "Linda Chen, born Wu".
        // "Emma's" is checked as "Emma".
        let names = answer.replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && $0 != "'" }
            .map { word in word.hasSuffix("'s") ? String(word.dropLast(2)) : String(word) }
            .filter { $0.count >= 3 && $0.first!.isUppercase && !commonWords.contains($0.lowercased()) && !months.contains($0.lowercased()) }
        for name in names where !facts.contains(name.lowercased()) { return false }
        return true
    }

    /// Whether the cited facts are about the relative the question asks after, and that relative belongs to the
    /// person asked about. Seen in testing: "What's my father's name?" answered with the spouse's name, and
    /// "my mother's maiden name" with the spouse's mother's. A name that nobody here has isn't yours either:
    /// "Emma's green card". One of them has to say something about the year it asks for, too.
    static func fitsRelation(_ topics: [KnowledgeTopic], _ question: KnowledgeQuestion) -> Bool {
        !question.isAboutSomeoneElse
            && question.missingRelatives.allSatisfy { relation in topics.contains { $0.relative == relation && question.people.contains($0.person) } }
            && question.relatives.allSatisfy { relation in topics.contains { $0.relative == relation || question.named.contains($0.person) } }
            && question.possessives.allSatisfy { word in topics.contains { RuleAnswerer.fits([word], $0, question) } }
            && (topics.isEmpty || topics.contains { !RuleAnswerer.claims(of: $0, question).isEmpty })
    }

    static let commonWords: Set<String> = ["you", "your", "you're", "you've", "the", "yes", "its", "this", "that", "there", "from", "for", "and",
                                           "but", "since", "before", "after", "today", "united", "states", "has", "have", "had", "was", "were",
                                           "not", "none", "nothing", "couldn't", "monday", "tuesday", "wednesday", "thursday", "friday",
                                           "saturday", "sunday", "according", "based", "per", "with", "who", "which", "what", "when", "where",
                                           "she", "her", "his", "him", "they", "their", "our", "it's", "she's", "he's", "they're",
                                           "it", "ends", "ending", "number", "certificate", "dr", "mr", "mrs", "ms", "md"]

    /// Numbers as written, without thousands separators or a zero fraction: "$2,480.00" → "2480".
    static func numbers(in text: String) -> [String] {
        guard let regex = try? Regex(#"\d+(?:[.,]\d+)*"#) else { return [] }
        return text.matches(of: regex).flatMap { match -> [String] in
            var token = String(text[match.range])
            // "2,480" is one number; "1990-08-12" style runs are split by the regex already.
            if let dot = token.lastIndex(of: "."), token[token.index(after: dot)...].allSatisfy({ $0 == "0" }) { token = String(token[..<dot]) }
            let groups: [Substring] = token.split(separator: "," as Character)
            if groups.count > 1, groups.dropFirst().allSatisfy({ $0.count == 3 }) { return [groups.joined()] }
            return groups.map(String.init)
        }
    }
}

/// The facts as the model reads them: one line per topic, with short ids.
nonisolated enum KnowledgeContext {
    struct Rendered {
        var text: String
        /// "F3" → topic id.
        var ids: [String: String]
        /// The lines before the facts (today, people, travel), and each fact's line by id, to check answers against.
        var header: [String] = []
        var lines: [String: String] = [:]
    }

    static func render(_ topics: [KnowledgeTopic], knowledge: Knowledge, question: KnowledgeQuestion) -> Rendered {
        var lines = ["Today is \(knowledge.today.spoken)."]
        let family = knowledge.people.map { person in
            person.isOwner ? "\(person.name) (the person asking)" : "\(person.name) (\(person.relation?.label.lowercased() ?? "family"))"
        }
        lines.append("People: \(family.joined(separator: ", ")).")
        for person in question.people.sorted() {
            let trips = knowledge.trips.filter { $0.person == person }
            guard !trips.isEmpty else { continue }
            let years = Set(trips.flatMap { [$0.departure.year, ($0.arrival ?? knowledge.today).year] }).sorted()
            var days: [String] = []
            for year in years {
                var total = 0
                for trip in trips { total += trip.daysAbroad(in: year, today: knowledge.today) }
                days.append("\(year): \(total) days")
            }
            lines.append("\(person)’s days outside the US by year (travel days count as in the US): \(days.joined(separator: ", ")).")
            lines.append("\(person)’s trips abroad: " + trips.map { "left \($0.departure.spoken), back \($0.arrival?.spoken ?? "not yet")" }.joined(separator: "; ") + ".")
        }
        let header = lines
        lines.append("Facts:")
        var ids: [String: String] = [:]
        var factLines: [String: String] = [:]
        for (index, topic) in topics.enumerated() {
            let id = "F\(index + 1)"
            ids[id] = topic.id
            var line = "\(id) · \(topic.person) · \(topic.name): "
            if let current = topic.current { line += describe(current, behavior: topic.behavior) } else { line += "unknown" }
            let earlier = topic.others.prefix(6).map { describe($0, behavior: topic.behavior) }
            if !earlier.isEmpty { line += topic.behavior == .event ? " · earlier: " : " · other documents: " ; line += earlier.joined(separator: "; ") }
            if let note = topic.note { line += " · note: \(note)" }
            lines.append(line)
            factLines[id] = line
        }
        return Rendered(text: lines.joined(separator: "\n"), ids: ids, header: header, lines: factLines)
    }

    static func describe(_ claim: KnowledgeClaim, behavior: KnowledgeTopic.Behavior) -> String {
        // Dates are written out ("1 March 2031") so the model repeats them instead of re-reading 2031-03-01.
        let value = claim.value.text != nil ? KnowledgeSpeech.value(claim.value) : claim.value.hint.map { "[hidden number ending \($0)]" } ?? "[hidden number]"
        var parts = [value]
        if let label = claim.label, behavior == .event, !value.contains(label) { parts.append(label) }
        var source = claim.origin.title
        if let from = claim.validFrom, let to = claim.validUntil { source += ", \(from.spoken) to \(to.spoken)" }
        else if let date = claim.date, behavior != .event { source += ", \(date.spoken)" }
        parts.append("(\(source))")
        return parts.joined(separator: " ")
    }
}
