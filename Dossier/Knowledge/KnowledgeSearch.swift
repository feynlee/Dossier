import Foundation

/// Words that find a topic: its person, its document kind, its label and their everyday synonyms. A question
/// says "when was I born", "my birthday", "DOB"; the topic is "Date of birth".
nonisolated enum KnowledgeTerms {
    static let synonyms: [String: [String]] = [
        "expires": ["expire", "expiry", "expiration", "expiring", "valid", "until", "renew", "renewal", "good"],
        "issued": ["issue", "issuance", "got", "received", "since"],
        "number": ["no", "num", "#", "id", "numbers"],
        "a-number": ["a-number", "anumber", "alien", "uscis", "a#", "registration"],
        "birth": ["born", "birthday", "dob", "age", "old", "birth"],
        "place": ["where", "born", "birthplace", "city", "country"],
        "address": ["address", "live", "lived", "living", "home", "house", "reside", "residence", "moved", "move", "apartment", "where"],
        "lease": ["lease", "rent", "rental", "renting", "apartment", "tenancy", "flat"],
        "rent": ["rent", "pay", "monthly", "cost"],
        "doctor": ["doctor", "physician", "dr", "pcp", "provider", "md"],
        "allergy": ["allergy", "allergies", "allergic", "allergen", "allergens"],
        "allergic": ["allergy", "allergies", "allergic", "allergen", "allergens"],
        "physician": ["doctor", "physician", "dr", "pcp", "provider"],
        "start": ["start", "begin", "began", "moved", "move", "in"],
        "end": ["end", "ends", "ending", "over", "out", "expire", "expires"],
        "licence": ["license", "licence", "driver's", "drivers", "driver", "driving", "dl"],
        "passport": ["passport"],
        "green": ["green", "card", "permanent", "resident", "residency", "pr", "lpr"],
        "authorization": ["ead", "work", "permit", "employment", "authorization", "authorisation"],
        "i-94": ["i-94", "i94", "admission"],
        "notice": ["notice", "uscis", "i-797", "approval", "approved", "receipt", "case"],
        "category": ["category", "class", "type", "status", "visa"],
        "wages": ["earn", "earned", "earning", "earnings", "income", "salary", "pay", "paid", "make", "made", "wages", "compensation"],
        "withheld": ["withheld", "withholding", "tax", "taxes"],
        "employer": ["employer", "work", "job", "company", "employed", "boss"],
        "ein": ["ein", "employer", "identification", "tax"],
        "member": ["member", "id", "insurance", "policy", "subscriber"],
        "group": ["group", "insurance"],
        "insurer": ["insurance", "insurer", "health", "plan", "carrier"],
        "copay": ["copay", "co-pay", "cost", "pay"],
        "landlord": ["landlord", "owner", "property", "manager", "management"],
        "deposit": ["deposit", "security"],
        "parking": ["parking", "park", "garage", "space", "spot", "car"],
        "phone": ["phone", "telephone", "cell", "mobile", "number", "call"],
        "wi-fi": ["wi-fi", "wifi", "wireless", "internet"],
        "wifi": ["wi-fi", "wifi", "wireless", "internet"],
        "email": ["email", "e-mail", "mail"],
        "height": ["height", "tall"],
        "eye": ["eye", "eyes", "colour", "color"],
        "weight": ["weight", "weigh", "heavy"],
        "marriage": ["married", "marriage", "wedding", "anniversary", "spouse"],
        "social": ["ssn", "social", "security", "ss"],
        "result": ["result", "test", "level", "levels", "negative", "positive"],
        "cholesterol": ["cholesterol", "lipid", "lipids", "ldl", "hdl"],
        "a1c": ["a1c", "hba1c", "hemoglobin", "sugar", "diabetes", "glucose"],
        "vitamin": ["vitamin", "vit"],
        "tuberculosis": ["tb", "tuberculosis", "igra", "quantiferon", "ppd"],
        "surgeon": ["surgeon", "doctor", "physician", "dr", "exam", "medical", "who"],
        "provider": ["doctor", "physician", "dr", "provider"],
        "pediatrician": ["pediatrician", "paediatrician", "doctor", "dr", "kid's", "children's"],
        "facility": ["hospital", "facility", "where", "clinic"],
        "time": ["time", "hour", "o'clock", "when"],
        "certificate": ["certificate", "cert"],
        "name": ["name", "called"],
        "maiden": ["maiden", "born", "née", "nee"],
        "sex": ["sex", "gender"],
        "nationality": ["nationality", "citizenship", "citizen"],
        "priority": ["priority"],
        "received": ["received", "filed", "applied"],
        "date": ["when", "date", "day"],
    ]

    static func expand(_ words: [String]) -> [String] {
        var out = words
        for word in words {
            for (root, list) in synonyms where word == root || word.hasPrefix(root) && root.count >= 4 {
                out += list
            }
        }
        return out
    }

    /// The word, its synonyms, and every group it belongs to: "expire" → expires, expiry, expiration, …
    static func related(_ word: String) -> Set<String> {
        var out: Set<String> = [word]
        for (root, list) in synonyms where root == word || list.contains(word) || word.hasPrefix(root) && root.count >= 4 {
            out.insert(root)
            out.formUnion(list)
        }
        return out
    }

    static func terms(person: String, group: String, label: String, key: FactKey?, value: KnowledgeValue) -> [String] {
        var words = KnowledgeText.words(person) + KnowledgeText.words(group) + KnowledgeText.words(label)
        if let key { words += KnowledgeText.words(key.label) + KnowledgeText.words(key.rawValue) }
        if key?.isDate == true || label.lowercased().contains("date") { words.append("when") }
        // Values help too ("Lovejoy", "Moderna", "Raman"), except numbers people wouldn't say.
        if let text = value.text, !value.isSensitive { words += KnowledgeText.words(text).filter { $0.count > 2 && !$0.allSatisfy(\.isNumber) } }
        return Array(Set(expand(words)))
    }

    static func relationWords(_ relation: Relation) -> [String] {
        switch relation {
        case .mother: ["mother", "mom", "mum", "mama"]
        case .father: ["father", "dad", "papa"]
        case .spouse: ["spouse", "husband", "wife", "partner"]
        case .child: ["child", "children", "son", "daughter", "kid", "baby"]
        case .sibling: ["sibling", "brother", "sister"]
        case .other: ["family"]
        }
    }

    /// The relative a word is for: "wife", or "wifes" without its apostrophe.
    static func relation(_ word: String) -> Relation? {
        Relation.allCases.first { $0 != .other && relationWords($0).contains { word == $0 || word == $0 + "s" } }
    }
}

nonisolated extension KnowledgeTopic {
    /// The relative that a detail on someone's document is about: "Anna|detail|spouse|DAVID|phone".
    var relative: Relation? {
        let parts = id.components(separatedBy: "|")
        return parts.count >= 5 && parts[1] == "detail" ? Relation(rawValue: parts[2]) : nil
    }
}

/// What a question asks, as far as plain rules can tell.
nonisolated struct KnowledgeQuestion: Sendable {
    var text: String
    /// Whose information: one person, or everyone (for "our", "we", "whose").
    var people: [String]
    /// The people it names: "Mei's passport", "my wife's passport". Empty when it doesn't say whose.
    var named: [String] = []
    /// The relatives of yours among them: what your documents say about them can answer too.
    var relatives: [Relation] = []
    /// Relatives without documents of their own here: only what is said about them on another's can answer.
    var missingRelatives: [Relation] = []
    /// Words that say whose in another way: "employer's", or a name that nobody here has.
    var possessives: Set<String> = []
    /// Somebody the documents can't tell: "her passport", or "my son's" when your only child here is a girl.
    var isAboutSomeoneElse = false
    /// People who may be the owner under another name, for questions about "my" anything.
    var maybeOwner: [String]
    var isEveryone: Bool
    /// It says that it's about you: "my passport".
    var isMine: Bool
    /// It says that it's about the US: "my US visa".
    var isUS: Bool
    /// What it's about. Not its years, its people or its country, which say which one.
    var words: [String]
    var year: Int?
    /// It names another one too, "from 2020 to 2024": more than the rules can tell.
    var hasMoreYears = false
    /// "My 2019 passport", and not "valid in 2031".
    var isYearNamed = false
    /// "Before 2027" is until it starts, and "by 2027" until it ends.
    var isBeforeYear = false, isUntilYear = false
    var sinceYear: Int?
    /// The day it's asked.
    var today: SimpleDate
    var wantsCount: Bool
    var wantsDays: Bool
    var wantsPast: Bool
    var wantsFirst: Bool
    var wantsExpiries: Bool
    var asksYesNo: Bool
    var asksWhen: Bool
    var asksWhere: Bool
    /// "Covid shots in 2021": each of that year, and not only the last one.
    var wantsEach: Bool { year != nil && !wantsFirst && !words.contains("last") }

    static let stopWords: Set<String> = ["what", "what's", "whats", "is", "my", "me", "i", "the", "a", "an", "of", "for", "in", "on", "to", "do", "does", "did",
                                         "was", "were", "are", "am", "have", "has", "had", "and", "it", "its", "it's", "at", "be", "been", "from", "with",
                                         "tell", "please", "dossier", "our", "we", "us", "you", "your", "which", "that", "this", "by", "how", "much", "many",
                                         "still", "there", "any", "can", "could", "would", "will", "shall", "ever", "her", "his", "their", "they", "she", "he",
                                         "who's", "whose", "get", "got", "find", "look", "up", "search", "show", "know", "see", "check", "?",
                                         "i'm", "looking", "give", "say", "says", "want", "should", "must", "each", "every", "again", "already", "yet",
                                         "exactly", "currently", "about", "against", "if", "or"]

    private static let pastWords: Set<String> = ["old", "previous", "former", "earlier"]

    private static let beforeUs: Set<String> = ["tell", "give", "show", "get", "find", "let", "help", "remind", "for", "of", "to", "with"]

    /// Ways of saying the same thing that word matching can't see: "blood group" is the blood type.
    static let phrases: [(String, String)] = [("blood group", "blood type"), ("abo group", "blood type"), ("rh factor", "blood type"),
                                              ("first and last name", "full name"), ("first name", "given names"), ("last name", "surname")]

    init(_ text: String, knowledge: Knowledge) {
        self.text = text
        var lower = text.replacing(KnowledgeText.unitedStates, with: " ").lowercased().replacingOccurrences(of: "’", with: "'")
        for (phrase, meaning) in Self.phrases { lower = lower.replacingOccurrences(of: phrase, with: meaning) }
        today = knowledge.today
        lower = lower.replacing(#/\b(the )?(last|this|next) year(?:'s)?\b/#) { match in
            // "In the last year" isn't a calendar year.
            match.1 == nil ? "\(knowledge.today.year + (match.2 == "last" ? -1 : match.2 == "next" ? 1 : 0))" : String(match.0)
        }
        let raw = KnowledgeText.words(lower)
        let bare = raw.map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : $0 }
        var content: [String] = []
        var index = 0
        // After "David's", "mother" is his and not yours.
        var isTheirs = false
        while index < raw.count {
            let (people, count) = Self.names(from: index, in: raw, knowledge.people)
            let relation = count == 0 ? KnowledgeTerms.relation(bare[index]) : nil
            // Your former wife isn't your wife, and "my first child" can be any of them.
            if relation != nil, index > 0, Self.pastWords.contains(bare[index - 1]) || bare[index - 1] == "first" { isAboutSomeoneElse = true }
            if count > 0 {
                named += people
            } else if let relation {
                // In "my wife Mei", the name that comes next says who she is.
                let isNamed = Self.names(from: index + 1, in: raw, knowledge.people).count > 0
                let relatives = knowledge.people.filter { !isTheirs && $0.relation == relation }
                let known = relatives.filter { Self.canBe($0, bare[index], knowledge) }.map(\.name)
                if !isNamed, known.isEmpty {
                    missingRelatives.append(relation)
                    content.append(bare[index])
                    if !relatives.isEmpty { isAboutSomeoneElse = true }
                } else if !isNamed {
                    self.relatives.append(relation)
                    named += known
                }
            } else {
                content.append(bare[index])
                if raw[index] != bare[index], !["year", "month", "week"].contains(bare[index]) { possessives.insert(bare[index]) }
            }
            index += max(count, 1)
            isTheirs = (count > 0 || relation != nil) && raw[index - 1].hasSuffix("s")
        }
        let everyone = !Set(bare).isDisjoint(with: ["our", "we", "whose", "everyone", "family"])
        isMine = !Set(bare).isDisjoint(with: ["my", "i", "mine", "am", "i'm"])
        // People type "us visa" too. After "show", "us" is who asks.
        isUS = text.contains(KnowledgeText.unitedStates) || raw.indices.contains { raw[$0] == "us" && ($0 == 0 || !Self.beforeUs.contains(raw[$0 - 1])) }
        people = named.isEmpty ? [knowledge.owner].compactMap { $0 } : Array(Set(named))
        // Someone Dossier can't relate to you may be you under another name (a document filed under
        // "Ziyue" when the rest are under "Li"): searched too, after your own documents.
        maybeOwner = named.isEmpty ? knowledge.people.filter { !$0.isOwner && $0.relation == .other }.map(\.name) : []
        isEveryone = everyone && named.isEmpty && missingRelatives.isEmpty
        if named.isEmpty, !everyone, !isMine, !Set(bare).isDisjoint(with: ["her", "his", "their", "they", "she", "he"]) { isAboutSomeoneElse = true }
        let years = bare.indices.filter { (1900...2100).contains(Int(bare[$0]) ?? 0) && !Self.isAddress(raw[$0...].prefix(2), knowledge) }.map { bare[$0] }
        words = content.filter { !Self.stopWords.contains($0) && !years.contains($0) }
        possessives.formIntersection(words)
        hasMoreYears = Set(years).count > 1
        if let index = raw.firstIndex(of: "since"), index + 1 < raw.count, let year = Int(raw[index + 1]) {
            sinceYear = year
            self.year = nil
        } else {
            sinceYear = nil
            year = years.first.flatMap { Int($0) }
        }
        if let year = years.first, let index = bare.firstIndex(of: year) {
            isYearNamed = index + 1 < bare.count && !Self.stopWords.contains(bare[index + 1])
            isBeforeYear = index > 0 && bare[index - 1] == "before"
            isUntilYear = !Set(bare).isDisjoint(with: ["before", "by", "until"])
        }
        wantsCount = lower.contains("how many")
        wantsDays = raw.contains("days")
        let isOld = !lower.contains("how old") && !Set(bare).isDisjoint(with: Self.pastWords)
        // They say which one, not what.
        if isOld { words.removeAll(where: Self.pastWords.contains) }
        wantsPast = isOld
        wantsFirst = raw.contains("first")
        wantsExpiries = (raw.contains("expire") || raw.contains("expires") || raw.contains("expiring"))
            && (everyone || raw.contains("documents") || raw.contains("next") || raw.contains("before") || wantsFirst || year != nil)
        asksYesNo = ["is", "was", "has", "have", "did", "does", "do", "are"].contains(raw.first ?? "")
        asksWhen = raw.first == "when" || lower.contains("what date") || lower.contains("what day")
        asksWhere = raw.first == "where"
    }

    /// Whether a word for a relative can be for this one: your daughter isn't "my son".
    private static func canBe(_ person: KnowledgePerson, _ word: String, _ knowledge: Knowledge) -> Bool {
        let sexes = ["husband": "M", "son": "M", "brother": "M", "wife": "F", "daughter": "F", "sister": "F"]
        guard let sex = knowledge.topic("\(person.name)|identity|sex")?.current?.value.text.flatMap(TwoScripts.sex), ["M", "F"].contains(sex),
              let wanted = sexes[word] ?? sexes[String(word.dropLast())] else { return true }
        return sex == wanted
    }

    /// Whether a number and the word after it are from an address on file: "1950 Elm" isn't a year.
    private static func isAddress(_ words: ArraySlice<String>, _ knowledge: Knowledge) -> Bool {
        words.count == 2 && knowledge.topics.contains { topic in
            topic.name.lowercased().contains("address") && topic.claims.contains { Set(KnowledgeText.words($0.value.text ?? "")).isSuperset(of: words) }
        }
    }

    /// The people whose name is at `index`, and how many words it takes. The longest one counts: "Anna C's" isn't
    /// Anna E's, and "Anna" can be both.
    private static func names(from index: Int, in raw: [String], _ people: [KnowledgePerson]) -> (people: [String], count: Int) {
        let counts = people.map { person in
            let first = KnowledgeText.words(person.name).first
            // The family name can be before it or after it.
            let parts = Set(KnowledgeText.words(person.name) + KnowledgeText.words(person.fullName ?? ""))
            var count = 0, hasFirst = false
            for word in raw[index...] {
                guard let part = parts.contains(word) ? word : parts.first(where: { word == $0 + "'s" || word == $0 + "s" }) else { break }
                count += 1
                if part == first { hasFirst = true }
                if word != part { break }
            }
            // "When will" isn't about Will, but "Will's" and "Will Chen" are.
            return hasFirst && (count > 1 || !stopWords.contains(raw[index])) ? count : 0
        }
        let longest = counts.max() ?? 0
        return longest > 0 ? (zip(people, counts).filter { $0.1 == longest }.map(\.0.name), longest) : ([], 0)
    }
}

nonisolated struct KnowledgeMatch: Sendable {
    var topic: KnowledgeTopic
    var score: Double
}

/// Finds the topics a question is about. Plain word matching with synonyms: fast, predictable, and enough to
/// put the right topic in the top few for the model to choose from.
nonisolated enum KnowledgeSearch {
    /// Common questions whose words fit several topics equally: "when was Emma born" also matches her birth
    /// certificate's issue date, "when did I get married" every date on the marriage certificate.
    static func hint(_ question: KnowledgeQuestion, _ topic: KnowledgeTopic, isDate: Bool) -> Double {
        let words = Set(question.words)
        let name = topic.name.lowercased()
        // A family member's detail filed on your record ("Anna|detail|spouse|DAVID|…") answers questions about
        // them, not you: only when the question says spouse, husband, mother… or their name.
        let parts = topic.id.components(separatedBy: "|")
        if parts.count >= 5, parts[1] == "detail", let relation = Relation(rawValue: parts[2]) {
            let raw = Set(KnowledgeText.words(question.text.lowercased()).map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : $0 })
            let mentioned = !raw.isDisjoint(with: KnowledgeTerms.relationWords(relation)) || raw.contains(parts[3].lowercased())
                || KnowledgeText.words(parts[3]).contains { raw.contains($0) }
            if !mentioned { return 0.4 }
        }
        // "What time was Emma born", "which hospital": the time or the place, not the birth date.
        if words.contains("time") || words.contains("hour") {
            let value = topic.current?.value.text ?? ""
            return value.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil || name.contains("time") ? 1.8 : 0.5
        }
        if !words.isDisjoint(with: ["hospital", "facility", "clinic"]) {
            return ["hospital", "facility", "clinic", "place"].contains(where: name.contains) ? 1.8 : 0.5
        }
        if !words.isDisjoint(with: ["born", "birthday", "dob", "birth"]) {
            if question.asksWhere { return topic.id.hasSuffix("|placeOfBirth") ? 1.6 : 1 }
            if topic.id.hasSuffix("|dateOfBirth") { return 1.6 }
        }
        if !words.isDisjoint(with: ["married", "marriage", "wedding", "anniversary"]), question.asksWhen || words.contains("anniversary") {
            return isDate && (name.contains("marriage") || name.contains("married")) && !name.contains("issue") && !name.contains("filed") ? 1.6 : 1
        }
        if !words.isDisjoint(with: ["a-number", "anumber", "alien"]), topic.id.hasSuffix("|alienNumber") { return 1.6 }
        if words.contains("i-94") || words.contains("i94"), words.contains("number"), topic.id.hasSuffix("|i94Number") { return 1.6 }
        return 1
    }

    static func search(_ question: KnowledgeQuestion, in knowledge: Knowledge, limit: Int = 12) -> [KnowledgeMatch] {
        let words = KnowledgeTerms.expand(question.words)
        let asked = Set(question.words)
        // Household documents (leases, the marriage certificate) are everyone's.
        var pool = question.isEveryone ? knowledge.topics : knowledge.topics.filter {
            question.people.contains($0.person) || $0.person == KnowledgeBuilder.household || question.maybeOwner.contains($0.person)
                || $0.person == knowledge.owner && $0.relative.map(question.relatives.contains) == true
        }
        if !question.missingRelatives.isEmpty { pool = pool.filter { $0.relative.map(question.missingRelatives.contains) == true } }
        var matches: [KnowledgeMatch] = []
        for topic in pool {
            let terms = Set(topic.terms)
            let ownName = Set(KnowledgeText.words(topic.name))
            let nameWords = Set(KnowledgeTerms.expand(Array(ownName)))
            var score = 0.0
            for word in Set(words) {
                let direct = asked.contains(word)
                if terms.contains(word) {
                    score += direct ? 3 : 1
                    // The topic's own name counts most; a synonym of its name a little.
                    if ownName.contains(word) { score += direct ? 2 : 0.5 } else if nameWords.contains(word) { score += 0.5 }
                } else if word.count >= 4, terms.contains(where: { $0.count >= 4 && ($0.hasPrefix(word) || word.hasPrefix($0)) }) {
                    score += direct ? 1.5 : 0.5
                }
            }
            guard score > 0 else { continue }
            // Prefer topics with an answer, and specific topics over long generic ones.
            if topic.current == nil { score *= 0.5 }
            // Settled across documents beats one document's copy of the same thing.
            if topic.behavior == .state || topic.behavior == .identity { score *= 1.1 }
            // "When" wants a date and "where" a place: "when was I born" is the birth date, not the birthplace.
            let isDate = topic.current?.value.text.flatMap(KnowledgeText.date) != nil || topic.behavior == .event
            if question.asksWhen { score *= isDate ? 1.3 : 0.8 }
            if question.asksWhere, isDate { score *= 0.7 }
            score *= KnowledgeSearch.hint(question, topic, isDate: isDate)
            if question.maybeOwner.contains(topic.person) { score *= 0.6 }
            score /= (1 + Double(KnowledgeText.words(topic.name).count) * 0.05)
            matches.append(KnowledgeMatch(topic: topic, score: score))
        }
        return Array(matches.sorted { $0.score > $1.score }.prefix(limit))
    }
}
