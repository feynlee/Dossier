import Foundation

/// One field of a form, from a PDF or a web page, described the same way so one matcher serves both.
nonisolated struct FieldDescriptor: Identifiable, Hashable, Sendable {
    /// The PDF field name, or the token Dossier gave a web field.
    var id: String
    /// Stable across visits, for remembering matches per website: the field's name or id, else its label and title.
    var memoryKey: String
    var label: String
    /// The titles above the field, nearest first: "Name — Spouse information — Visa application".
    var context: String = ""
    var name: String = ""
    /// The site's own autofill hint, such as `family-name` or `bday-month`.
    var autocomplete: String?
    /// text, date, email, tel, number, select, radio or textarea.
    var inputType: String = "text"
    /// The choices of a dropdown or radio group.
    var options: [String] = []
    var placeholder: String?
    var maxLength: Int?
    /// The file types an upload field takes, such as "image/*,.pdf".
    var accept: String = ""
    /// What's in the field already.
    var currentValue: String = ""
}

extension FieldDescriptor {
    /// A field as the page scripts describe it (`WebFillScript.scan`), in the app and in Safari. Nil without
    /// a token to write to.
    nonisolated init?(webField item: [String: Any]) {
        guard let token = item["token"] as? String else { return nil }
        func text(_ key: String) -> String { item[key] as? String ?? "" }
        let name = text("name"), id = text("idAttr"), label = text("label")
        // Without a name that stays, it's the one with this label under this title.
        let title = text("section").components(separatedBy: " — ")[0]
        let known = Self.stays(name) ? "name:\(name)" : Self.stays(id) ? "id:\(id)" : "label:\(label.lowercased())" + (title.isEmpty ? "" : "|\(title.lowercased())")
        self.init(
            id: token,
            memoryKey: known,
            label: label.isEmpty ? FormFieldMatcher.words(name.isEmpty ? id : name) : label,
            context: text("section"),
            name: [name, id].filter { !$0.isEmpty }.joined(separator: " "),
            autocomplete: text("autocomplete").isEmpty ? nil : text("autocomplete"),
            inputType: item["type"] as? String ?? "text",
            options: item["options"] as? [String] ?? [],
            placeholder: text("placeholder").isEmpty ? nil : text("placeholder"),
            maxLength: (item["maxLength"] as? NSNumber).map(\.intValue).flatMap { $0 > 0 ? $0 : nil },
            accept: text("accept"),
            currentValue: text("value")
        )
    }

    /// Whether a field has this name on every visit. Sites built with React and the like make some up each time they
    /// draw the page (":r5:", "mui-12"), so another field can have it next time.
    private nonisolated static func stays(_ name: String) -> Bool {
        !name.isEmpty && name.range(of: #":r[0-9a-v]+:|«r[0-9a-v]+»|_r_[0-9a-v]+_|^(mui|mat-\w+|react-select|downshift|ember|input)-?\d+|[0-9a-f]{8}-[0-9a-f]{4}-"#, options: .regularExpression) == nil
    }
}

/// The piece of a value that a field takes, when one value is split over several fields.
nonisolated enum ValuePart: String, Codable, Sendable {
    /// Of a date.
    case day, month, year
    /// Of a number in three groups: 503-555-0134, 000-12-3456.
    case first, middle, last
    /// The two lines of a full address, for a form with no box of its own for the apartment ("88 Pine Ave Apt 12"),
    /// or one box for all the rest ("Portland, OR 97205").
    case streetLine, cityLine

    var isLine: Bool { self == .streetLine || self == .cityLine }
}

/// Which value a field wants, before choosing a row.
nonisolated struct FieldMatch: Hashable, Codable, Sendable {
    enum Source: String, Codable, Sendable { case memory, autocomplete, rule, model, you }

    var slot: String
    var part: ValuePart?
    var source: Source
}

/// What a page or PDF gets: each field's entry, and how many rows of repeated sections are left over.
nonisolated struct FormAssignment: Sendable {
    /// Field id → entry id.
    var entries: [String: String]
    var matches: [String: FieldMatch]
    /// "Previous addresses" → 2: rows the form has no room for yet ("Add another" on the site).
    var remaining: [String: Int]
}

nonisolated enum FormMatcher {
    // MARK: Matching

    /// What the fields of a page want, from what's known without the model. Looks at them together, so it
    /// sees a number split over three boxes, an address with no box for the apartment, and a second "First
    /// name" that is someone else's.
    static func matches(_ fields: [FieldDescriptor], slots: Set<String>, memory: [String: String] = [:]) -> [String: FieldMatch] {
        let fields = withDocuments(withoutPageTitles(fields))
        var matches: [String: FieldMatch] = [:]
        for field in fields where field.inputType != "file" {
            matches[field.id] = match(field, slots: slots, memory: memory)
        }
        joinAddresses(fields, slots: slots, memory: memory, matches: &matches)
        splitNumbers(fields, matches: &matches)
        dropRepeats(fields, matches: &matches)
        return matches
    }

    /// The value one field wants, from its own words and its section's.
    static func match(_ field: FieldDescriptor, slots: Set<String>, memory: [String: String] = [:]) -> FieldMatch? {
        func found(_ slot: String?, _ source: FieldMatch.Source) -> FieldMatch? {
            guard let slot, slots.contains(slot) else { return nil }
            return FieldMatch(slot: slot, part: part(of: field, for: slot), source: source)
        }
        if let remembered = memory[field.memoryKey] {
            // You said this field takes none of your values.
            if remembered.isEmpty { return nil }
            if let match = found(remembered, .memory) { return match }
        }
        let reading = Reading(field)
        guard !reading.isQuestion else { return nil }
        // The site's hint is about you. Sites also put it on fields about other people and earlier homes.
        if let hint = field.autocomplete, owner(of: reading) == .you, history(of: reading) == nil {
            switch autocompleteSlot(hint) {
            case .notYours: return nil
            case .slot(let slot):
                if let slot = known(slot, in: slots), fits(slot, field), let match = found(slot, .autocomplete) { return match }
            case .unknown: break
            }
        }
        guard let slot = ruleSlot(field, reading: reading, slots: slots), fits(slot, field) else { return nil }
        return found(slot, .rule)
    }

    enum Hint: Equatable { case slot(String), notYours, unknown }

    /// The site's autofill hint, such as `given-name` or `bday-month`.
    static func autocompleteSlot(_ hint: String) -> Hint {
        let tokens = hint.lowercased().split(separator: " ").map(String.init)
        guard let token = tokens.last(where: { !["on", "off", "shipping", "billing", "home", "mobile", "webauthn"].contains($0) && !$0.hasPrefix("section-") }) else { return .unknown }
        switch token {
        case "family-name": return .slot("you.familyName")
        case "given-name": return .slot("you.givenName")
        case "additional-name": return .slot("you.middleName")
        case "name": return .slot("you.fullName")
        case "bday", "bday-day", "bday-month", "bday-year": return .slot("you.dateOfBirth")
        case "sex", "gender": return .slot("you.sex")
        case "street-address", "address-line1": return .slot("address.street")
        case "address-line2": return .slot("address.unit")
        case "address-level2": return .slot("address.city")
        case "address-level1": return .slot("address.state")
        case "postal-code": return .slot("address.postalCode")
        case "country", "country-name": return .slot("address.country")
        case "email": return .slot("you.detail.email")
        case "tel", "tel-national", "tel-area-code", "tel-local-prefix", "tel-local-suffix":
            return tokens.contains { ["work", "fax", "pager"].contains($0) } ? .notYours : .slot("you.detail.phone")
        case "username", "new-password", "current-password", "one-time-code", "nickname", "honorific-prefix", "honorific-suffix",
             "address-line3", "address-level3", "address-level4", "tel-country-code", "tel-local", "tel-extension", "language", "url", "photo", "impp":
            return .notYours
        default:
            // A payment card's name and dates are the card's.
            return token.hasPrefix("cc-") || token.hasPrefix("transaction-") ? .notYours : .unknown
        }
    }

    // MARK: Reading a field

    /// Words for the rules to look through: " street address line 1 ".
    struct Words {
        let text: String
        let list: [String]

        init(_ parts: String...) {
            var spaced = ""
            var previous: Character = " "
            for character in parts.map(FormFieldMatcher.words).joined(separator: " ") {
                // "address1" and "i94" are "address 1" and "i 94".
                if character.isNumber, previous.isLetter { spaced.append(" ") }
                spaced.append(character)
                previous = character
            }
            list = spaced.split(separator: " ").map(String.init)
            text = " " + list.joined(separator: " ") + " "
        }

        /// "zip" is the word or its plural; "date of birth" those words in a row; "expir*" a word that starts so.
        func has(_ phrase: String) -> Bool {
            if phrase.hasSuffix("*") { return list.contains { $0.hasPrefix(phrase.dropLast()) } }
            if phrase.contains(" ") { return text.contains(" \(phrase) ") || text.contains(" \(phrase)s ") }
            return list.contains { $0 == phrase || ($0.count == phrase.count + 1 && $0.last == "s" && $0.hasPrefix(phrase)) }
        }

        func hasAny(_ phrases: [String]) -> Bool { phrases.contains(where: has) }
        func isOnly(_ words: Set<String>) -> Bool { !list.isEmpty && list.allSatisfy(words.contains) }
    }

    /// A field's words: its label, with the hint in the box (`asked`), with the site's own name for it (`all`),
    /// and the titles above it, nearest first.
    struct Reading {
        let field: FieldDescriptor
        let label: Words
        let asked: Words
        let all: Words
        let titles: [Words]

        init(_ field: FieldDescriptor) {
            self.field = field
            let hint = field.placeholder ?? ""
            let text = field.label.replacingOccurrences(of: "#", with: " number ").replacingOccurrences(of: "colour", with: "color", options: .caseInsensitive)
            label = Words(text.isEmpty ? hint : text)
            asked = Words(text, hint)
            all = Words(field.name, text, hint)
            titles = Reading.titles(of: field).map { Words($0.replacingOccurrences(of: "travel document", with: "passport", options: .caseInsensitive)) }
        }

        static func titles(of field: FieldDescriptor) -> [String] { field.context.components(separatedBy: " — ").filter { !$0.isEmpty } }

        /// "Have you ever…" takes yes or no, even when it goes on about an address or a passport.
        var isQuestion: Bool {
            let yesNo: Set<String> = ["yes", "no", "y", "n", "true", "false", "n a", "not applicable", "unknown", "prefer not to say"]
            let choices = field.options.map { FormFieldMatcher.words($0) }.filter { !$0.isEmpty }
            if choices.contains("yes") || choices.contains("no"), choices.filter({ !yesNo.contains($0) }).count <= 1 { return true }
            guard let first = asked.list.first, asked.list.count > 3 else { return false }
            return ["have", "do", "did", "does", "are", "is", "was", "were", "will", "would", "can", "has", "had", "explain", "describe", "why", "how"].contains(first)
        }
    }

    // MARK: Whose value

    enum Owner: Equatable {
        case you, relative(Relation), someoneElse
        /// Your work, or a company or a place.
        case something
    }

    /// People with names, phones and addresses of their own. Fields about them never get yours.
    private static let others = [
        "emergency", "landlord", "landlady", "supervisor", "manager", "reference", "referee", "referred", "referral", "refer", "attorney", "lawyer",
        "preparer", "interpreter", "translator", "sponsor", "guarantor", "cosigner", "co signer", "co applicant", "coapplicant", "joint applicant",
        "co borrower", "roommate", "occupant", "physician", "point of contact", "poc", "contact person", "witness", "notary", "travel companion",
        "assisting you", "other person", "card holder", "cardholder", "account holder", "policy holder", "policyholder", "subscriber", "insured", "representative",
        "inviting", "inviter", "invited by", "next of kin", "caregiver", "recipient", "household member", "responsible party", "deceased", "decedent",
        "secondary contact", "alternate contact", "alternative contact",
        // Not the name you go by.
        "other name", "name used", "alias", "aliases", "also known as", "maiden name", "former name", "previous name",
        // Homes before and after a move. Which one Dossier knows depends on the day.
        "old address", "new address", "different address", "forwarding", "moving from", "moving to",
    ]
    /// Companies and things that have them too. As the title of a whole form they say what it's for: "Pet adoption application".
    private static let things = [
        "property", "employer", "company", "business", "organization", "organisation", "vehicle", "car", "pet", "bank", "newsletter", "subscribe",
        "search", "on card", "on the card",
    ]
    private static let past = ["employment", "work history", "work experience", "education"]
    /// Family without saying who. "Parents: father" does say.
    private static let kin = ["parent", "guardian", "friend", "relative", "family member", "dependent", "dependant", "beneficiary", "partner"]
    /// Also about someone else in a field's own words, but not in a heading, which can be the site's own name.
    private static let places = [
        "school", "university", "college", "hospital", "clinic", "doctor", "dentist", "pharmacy", "hotel", "agency", "agent", "insur*", "host", "airline", "accountant",
        "broker", "realtor", "provider", "pcp", "vet", "veterinarian", "coach",
    ]
    private static let placeWords = filler.union([
        "high", "middle", "elementary", "graduate", "undergraduate", "last", "current", "attended", "primary", "secondary", "care", "health", "healthcare", "medical", "name",
        "address", "information", "details", "contact", "preferred", "referring", "1", "2", "3",
    ])

    private static func owner(of reading: Reading) -> Owner {
        if let relation = relation(in: reading.all) { return .relative(relation) }
        if reading.all.hasAny(others + kin) || isAnother(reading.all) { return .someoneElse }
        var isSomething = reading.all.hasAny(things + places)
        // "Your email", also when it's under "Refer a friend".
        if !isSomething, Words(reading.field.label).hasAny(["your", "my"]) { return .you }
        // The nearest title that says so: "Name" under "Emergency contact".
        for title in reading.titles {
            if title.hasAny(others) || isAnother(title) { return .someoneElse }
            if isFormTitle(title) {
                // Above it is only the site's name. In "Spouse visa application" you're the spouse; in "Child
                // enrollment form", who knows.
                guard (relation(in: title) == nil && !title.hasAny(kin)) || title.has("visa") else { return .someoneElse }
                break
            }
            // The titles above it can still say whose: "Employment — Co-applicant".
            if title.hasAny(things + past) || isPlace(title) { isSomething = true; continue }
            if let relation = relation(in: title) { return isSomething ? .someoneElse : .relative(relation) }
            // Some forms ask how you see yourself. Those answers are yours to give.
            if title.hasAny(kin + ["voluntary", "self identification", "equal opportunity"]) { return .someoneElse }
            if title.hasAny(["you", "your", "yourself", "applicant", "personal", "my"]) { break }
        }
        return isSomething ? .something : .you
    }

    /// "Rental application", "Pet registration": what the form is for, and not whose details it asks.
    private static func isFormTitle(_ title: Words) -> Bool {
        title.hasAny(["application", "apply", "registration", "register", "form", "sign up", "create", "open", "join", "book", "booking", "checkout", "quote", "request",
                      "renewal", "renew", "petition", "questionnaire", "enrollment", "enrolment", "enroll"])
    }

    /// "High school", "Insurance information": a part of the form, and not the name of the site.
    private static func isPlace(_ title: Words) -> Bool {
        title.hasAny(places) && title.list.allSatisfy { placeWords.contains($0) || Words($0).hasAny(places) }
    }

    /// Leaves out titles that stand above every field of the page, such as the site's name, unless they say whose
    /// details it asks, or a field has no other.
    private static func withoutPageTitles(_ fields: [FieldDescriptor]) -> [FieldDescriptor] {
        let titles = fields.map(Reading.titles(of:))
        guard Set(titles).count > 1 else { return fields }
        let shared = titles.dropFirst().reduce(Set(titles[0])) { $0.intersection($1) }.filter { title in
            let words = Words(title)
            return !words.hasAny(others + kin) && !isAnother(words) && relation(in: words) == nil
        }
        return zip(fields, titles).map { field, titles in
            var field = field
            let own = titles.filter { !shared.contains($0) }
            if !own.isEmpty { field.context = own.joined(separator: " — ") }
            return field
        }
    }

    /// Says which document a field is about. A travel document is your passport, unless the page asks for that by name
    /// too. "Expiration date" after "Passport number" is the passport's: the number becomes its nearest title.
    private static func withDocuments(_ fields: [FieldDescriptor]) -> [FieldDescriptor] {
        let isPassportNamed = fields.contains { $0.label.localizedCaseInsensitiveContains("passport") }
        var number: FieldDescriptor?
        return fields.map { field in
            var field = field
            if !field.label.localizedCaseInsensitiveContains("passport") {
                field.label = field.label.replacingOccurrences(of: "travel document", with: isPassportNamed ? "other document" : "passport", options: .caseInsensitive)
            }
            let label = Reading(field).label
            if label.isOnly(genericWords), label.hasAny(["expir*", "valid", "until", "issu*", "authority"]) {
                if let number, number.context == field.context { field.context = number.label + " — " + field.context }
            } else if label.hasAny(["number", "no"]) {
                number = field
            }
            return field
        }
    }

    /// "Passenger 2", "Second applicant": the first one is you.
    private static func isAnother(_ words: Words) -> Bool {
        let people = ["passenger", "traveler", "traveller", "guest", "adult", "person", "applicant", "tenant", "member", "attendee", "participant", "driver", "buyer", "owner"]
        for (index, word) in words.list.enumerated() where people.contains(word) {
            if index + 1 < words.list.count, let number = Int(words.list[index + 1]), number > 1 { return true }
            if index > 0, ["second", "third", "other", "additional", "another"].contains(words.list[index - 1]) { return true }
        }
        return false
    }

    private static func relation(in words: Words) -> Relation? {
        let table: [(Relation, [String])] = [
            (.father, ["father"]), (.mother, ["mother"]), (.spouse, ["spouse", "husband", "wife"]),
            (.child, ["child", "son", "daughter", "children"]), (.sibling, ["sibling", "brother", "sister"]),
        ]
        return table.first { words.hasAny($0.1) }?.0
    }

    /// Which history list a field belongs to, if any.
    private enum History: String { case previousAddress, trip, usArrival }

    /// From the field's own words, else from the nearest title that says so.
    private static func history(of reading: Reading) -> History? {
        for words in [reading.all] + reading.titles {
            let isHome = words.hasAny(["address*", "residen*", "home", "housing"])
            // "Current address" in "Address history".
            if isHome, words.hasAny(["current", "present", "mailing"]) { return nil }
            if isHome, words.hasAny(["previous", "prior", "former", "past", "prev", "history"]) { return .previousAddress }
            if words.hasAny(["where you have lived", "rental history"]) { return .previousAddress }
            if words.hasAny(["trips outside", "travel outside", "time outside", "absence", "trips abroad", "trips taken"]) { return .trip }
            if words.hasAny(["previous visit", "previous u s", "prior visit", "last five visits", "u s visit"]) { return .usArrival }
        }
        return nil
    }

    // MARK: Which value

    /// One reading of a field's words: any of `any`, all of `all`, none of `none`. A word in `none` counts
    /// wherever it stands, also in the site's own name for the field; one in `unseen` only where you see it.
    private struct Rule {
        var kind: String, any: [String], all: [String], none: [String], unseen: [String]

        init(_ kind: String, _ any: [String], all: [String] = [], none: [String] = [], unseen: [String] = []) {
            (self.kind, self.any, self.all, self.none, self.unseen) = (kind, any, all, none, unseen)
        }
    }

    private static let otherNames = ["other", "maiden", "former", "previous", "at birth", "alias", "native", "nick*", "preferred", "phonetic", "user name", "alphabet"]
    private static let otherWays = ["other", "work", "business", "office", "secondary", "second", "alternate", "alternative", "additional", "fax", "extension", "ext", "type", "carrier"]
    private static let futureDates = ["intended", "planned", "expected", "estimated", "anticipated", "desired", "requested", "preferred", "proposed"]

    /// Specific before general. The kinds with no slot of their own are here to keep their fields empty.
    private static let rules: [Rule] = [
        Rule("wholeAddress", ["state", "zip"], all: ["address", "city"], none: ["birth"]),
        Rule("cityStateZip", ["zip", "zip code", "postal code"], all: ["city", "state"]),
        Rule("alienNumber", ["alien number", "alien registration", "uscis number"], none: ["online", "expir*"]),
        Rule("passportIssuingCountry", ["country", "authority", "issued by"], all: ["passport", "issu*"]), Rule("passportIssuingCountry", ["authority"], all: ["passport"]),
        Rule("passportIssue", ["date"], all: ["passport", "issu*"]),
        Rule("passportExpiry", ["expir*", "valid until", "valid through"], all: ["passport"]),
        Rule("passportNumber", ["number", "no"], all: ["passport"], none: ["country", "book", "card", "previous", "other", "old", "lost", "stolen", "phone"]),
        Rule("i94Number", ["i 94", "arrival departure record"], none: ["date", "expir*", "status", "place", "port", "class", "city", "until"]),
        Rule("licenceExpiry", ["expir*", "valid until"], all: ["driv*", "licen*"]),
        Rule("licenceNumber", ["driver", "driving"], all: ["licen*"], none: ["state", "date", "issu*", "class", "country", "plate", "type"]),
        Rule("ssn", ["ssn", "social security number", "social security no", "social security"], none: ["name", "benefit", "status", "statement"]),
        Rule("countryOfBirth", ["country of birth", "birth country", "countryofbirth"], none: ["city"]), Rule("countryOfBirth", ["country"], all: ["birth"], none: ["city", "date"]),
        Rule("stateOfBirth", ["state", "province"], all: ["birth"], none: ["city"]),
        Rule("cityOfBirth", ["city of birth", "town of birth", "birth city", "cityofbirth"]),
        Rule("placeOfBirth", ["place of birth", "birth place", "birthplace", "city"], all: ["birth*"]),
        Rule("dateOfBirth", ["date of birth", "dob", "birth date", "birthdate", "birthday", "dateofbirth", "bday"]),
        Rule("nationality", ["citizenship", "nationality"], none: ["status", "certificate", "date", "how", "other", "second", "previous", "former", "additional", "birth"]),
        Rule("departure", ["left"], all: ["date"]), Rule("departure", ["departure date", "date of departure"]),
        Rule("return", ["return*"], all: ["date"]),
        Rule("arrival", ["last arrival", "date arrived", "arrival date", "date of arrival"], none: ["place", "status", "number"] + futureDates),
        Rule("days", ["days", "length of stay"], none: ["date"]),
        Rule("destination", ["destination"]), Rule("destination", ["countries"], all: ["travel*"]),
        Rule("fullName", ["full name", "full legal name", "complete name", "fullname", "first and last name", "first name and last name", "first last name", "name first last", "name first middle last"], none: otherNames),
        Rule("bothNames", ["name last first", "first name"], all: ["last"], none: ["given"]),
        Rule("givenNames", ["given names", "given name s", "first names", "first name s", "forenames", "first and middle name", "given and middle name", "first middle name",
                            "first name and middle", "first name middle", "first name and initial", "first middle initial"], none: otherNames + ["last name"]),
        Rule("familyName", ["family name", "last name", "surname", "lastname", "familyname", "lname", "l name"], none: otherNames),
        Rule("givenName", ["given name", "first name", "forename", "firstname", "givenname", "fname", "f name"], none: otherNames),
        Rule("middleName", ["middle name", "middle initial", "middlename", "m i", "mname"], none: ["other"]),
        Rule("houseNumber", ["street number", "house number", "building number", "house no", "street no"], none: ["name"]),
        Rule("unit", ["address line 2", "address 2", "street 2", "street line 2", "addr line 2", "addr ln 2", "addr 2"], none: ["previous", "prior", "city", "state", "zip", "postal", "country"]),
        Rule("street", ["street", "address line 1", "address 1", "addr line 1", "addr ln 1", "addr 1", "streetaddress"], none: ["cross"]),
        Rule("unit", ["apt", "apartment", "unit", "ste", "suite", "flat"], none: ["complex", "price", "type", "building name", "community", "number of"]),
        Rule("postalCode", ["zip", "zip code", "postal code", "postcode", "post code", "postal zone", "zipcode", "postalcode"]),
        Rule("city", ["city", "town", "municipality", "locality"], none: ["arrival", "departure", "destination", "landmark"]),
        Rule("state", ["state", "province"], none: ["united states", "please state", "state your", "state the", "state why", "issu*", "licen*", "plate"], unseen: ["id", "identification", "number"]),
        Rule("country", ["country"], none: ["citizen*", "issu*", "visit*", "travel*", "origin", "tax"], unseen: ["country code", "calling code", "dialing code"]),
        Rule("sex", ["sex", "gender"], none: ["identity"]),
        Rule("email", ["email", "e mail", "emailaddress"], none: otherWays + ["updates"]),
        Rule("phone", ["phone", "telephone", "mobile", "cell", "cellphone", "tel", "phonenumber", "area code", "contact number"], none: otherWays + ["country code"]),
    ]

    /// The kind of value a field asks for: by what you see first, then by the site's own name for the field.
    private static func kind(label: Words, asked: Words, all: Words, among kinds: [String]? = nil) -> String? {
        if label.list == ["mi"] { return "middleName" }
        for words in [asked, all] {
            for rule in rules where kinds?.contains(rule.kind) != false && words.hasAny(rule.any) && rule.all.allSatisfy(words.has) {
                if !all.hasAny(rule.none), !asked.hasAny(rule.unseen) { return rule.kind }
            }
        }
        guard kinds == nil else { return nil }
        // "Name" is yours only when it says nothing more: not "Name of the building".
        if label.has("name"), label.isOnly(nameWords.union(roles)), !all.hasAny(otherNames) { return "fullName" }
        // Also "Address", which can be the street or all of it.
        if label.has("address"), label.isOnly(addressWords) { return "address" }
        return nil
    }

    private static let filler: Set<String> = [
        "a", "an", "and", "applicant", "applicants", "as", "e", "enter", "exactly", "format", "g", "in", "is", "it", "of", "on", "optional", "or", "please",
        "print", "required", "s", "the", "type", "what", "you", "your",
    ]
    private static let nameWords = filler.union([
        "name", "names", "full", "legal", "complete", "first", "middle", "last", "given", "family", "surname", "initial", "appears", "shown", "passport", "id",
        "father", "fathers", "mother", "mothers", "spouse", "spouses", "husband", "wife", "child", "childs", "son", "daughter", "brother", "sister", "sibling", "1",
    ])
    /// What a form calls you: "Patient name".
    private static let roles: Set<String> = [
        "patient", "customer", "client", "employee", "candidate", "tenant", "renter", "resident", "passenger", "traveler", "traveller", "student", "participant",
        "guest", "attendee", "member", "driver", "borrower", "buyer",
    ]
    private static let addressWords = filler.union([
        "address", "current", "present", "home", "mailing", "postal", "residential", "residence", "physical", "permanent", "full", "complete", "shipping", "billing",
        "delivery", "house", "previous", "prior", "former", "past", "line", "1", "u", "us", "where", "live", "to", "deliver",
    ])
    /// Words that ask for a value without saying which: "Day", "Number", "Date of issue". The section says it.
    private static let genericWords = filler.union([
        "number", "no", "document", "travel", "date", "issue", "issued", "issuance", "issuing", "expiry", "expiration", "expires", "expire", "valid", "until", "through",
        "authority", "country", "by", "day", "month", "year", "dd", "mm", "mmm", "yyyy", "yy", "arrival", "departure",
    ])
    private static let dateKinds = ["passportIssue", "passportExpiry", "licenceExpiry", "dateOfBirth", "departure", "return", "arrival"]
    private static let numberKinds = ["alienNumber", "passportNumber", "i94Number", "licenceNumber", "ssn"]

    /// The kind of value a field asks for, with the titles above it: "Day" under "Date of birth", "Number" under
    /// "Passport", "City" under "Place of birth", "First" under "Name".
    private static func kind(of reading: Reading) -> String? {
        // The real thing, not "Enter a number".
        if reading.field.label.range(of: #"\bA[- ]?(Number|No\b|#)"#, options: .regularExpression) != nil { return "alienNumber" }
        if let piece = pieceOfName(reading) { return piece }
        let titles = reading.titles.filter { !isFormTitle($0) }
        guard let own = kind(label: reading.label, asked: reading.asked, all: reading.all) else {
            if reading.field.inputType == "email" { return reading.all.hasAny(otherWays) ? nil : "email" }
            guard reading.label.isOnly(genericWords) else { return nil }
            let label = reading.label
            let kinds = label.hasAny(["number", "no"]) ? numberKinds : label.hasAny(["authority", "country", "issued by"]) ? ["passportIssuingCountry"]
                : label.hasAny(["expir*", "valid", "until"]) ? ["passportExpiry", "licenceExpiry"] : label.has("issu*") ? ["passportIssue"] : dateKinds
            for title in titles {
                if title.hasAny(["visa", "permit", "certificate"]) { return nil }
                let both = Words(label.text, title.text)
                if let kind = kind(label: both, asked: both, all: both, among: kinds) { return kind }
            }
            return nil
        }
        guard ["city", "state", "country"].contains(own) else { return own }
        for title in titles {
            if title.hasAny(["address*", "residen*"]) { break }
            if title.hasAny(["place of birth", "birth place", "birthplace", "born"]) { return ["city": "cityOfBirth", "country": "countryOfBirth", "state": "stateOfBirth"][own] }
            // Where a passport was issued isn't where you live.
            if isDocument(title), title.has("issu*") { return own == "country" && title.has("passport") ? "passportIssuingCountry" : nil }
        }
        return own
    }

    /// "First" and "Last" in two boxes under "Name", as many form builders ask for it.
    private static func pieceOfName(_ reading: Reading) -> String? {
        func isPiece(_ words: Words, _ piece: Set<String>) -> Bool { words.isOnly(filler.union(piece)) && words.hasAny(Array(piece)) }
        let hint = Words(reading.field.placeholder ?? ""), isName = reading.label.has("name") && reading.label.isOnly(nameWords)
        guard isName || reading.titles.first?.has("name") == true || Words(reading.field.name).has("name") else { return nil }
        for words in [reading.label, hint] where words.text != reading.label.text || !isName {
            if isPiece(words, ["first", "given"]) { return "givenName" }
            if isPiece(words, ["last", "family", "surname"]) { return "familyName" }
            if isPiece(words, ["middle", "m", "i", "mi", "initial"]) { return "middleName" }
        }
        return nil
    }

    private static func isDocument(_ section: Words) -> Bool {
        section.hasAny(["passport", "travel document"]) || (section.has("licen*") && section.has("driv*"))
    }

    /// The kind of value, by the field's words and its section's.
    static func kind(of field: FieldDescriptor) -> String? { kind(of: Reading(field)) }

    /// The slot for a kind of value, given whose and which list.
    private static func ruleSlot(_ field: FieldDescriptor, reading: Reading, slots: Set<String>) -> String? {
        let owner = owner(of: reading), kind = kind(of: reading)
        // Your employer or emergency contact may be among your details, named as the field names it.
        if owner == .something || owner == .someoneElse {
            let details = slots.filter { SafariSharing.kind(ofSlot: $0) != .address }
            if owner == .someoneElse { return detailSlot(reading.asked, prefix: "you.detail.", slots: details, isTheirs: true) }
            // Under "Insurance", the Social Security number can be the policy holder's.
            if kind == "ssn" { return nil }
            return reading.asked.has("current company") ? known("you.detail.employer", in: slots) : detailSlot(reading.asked, prefix: "you.detail.", slots: details)
        }
        let stay = kind == nil ? stay(reading.label) : nil
        if case .relative(let relation) = owner {
            let prefix = "family.\(relation.rawValue)"
            let personal = ["familyName": "familyName", "givenName": "givenName", "givenNames": "givenName", "fullName": "fullName",
                            "dateOfBirth": "dateOfBirth", "placeOfBirth": "placeOfBirth", "cityOfBirth": "placeOfBirth",
                            "countryOfBirth": "placeOfBirth", "nationality": "nationality"]
            if let kind, let name = personal[kind] { return "\(prefix).\(name)" }
            return known("\(prefix).detail.\(kind ?? "")", in: slots) ?? detailSlot(reading.all, prefix: "\(prefix).detail.", slots: slots)
        }
        switch history(of: reading) {
        case .previousAddress:
            if let kind, ["street", "unit", "city", "state", "postalCode", "country"].contains(kind) { return "previousAddress.\(kind)" }
            if let kind, ["address", "wholeAddress", "cityStateZip"].contains(kind) { return "previousAddress.full" }
            return stay.map { "previousAddress.\($0)" }
        case .trip:
            switch kind {
            case "departure": return "trip.departure"
            case "return", "arrival": return "trip.return"
            case "days": return "trip.days"
            case "destination", "country": return "trip.destination"
            default: return nil
            }
        case .usArrival:
            return kind == "arrival" || stay == "from" ? "usArrival.date" : nil
        case nil: break
        }
        // The date you moved in, when it's about a home, and not one you'd like.
        let home = ["address", "residence", "resided", "live", "lived", "living", "home", "housing", "move*"]
        if stay == "from", ([reading.all] + reading.titles).contains(where: { $0.hasAny(home) }) { return "address.from" }
        guard let kind else { return detailSlot(reading.asked, prefix: "you.detail.", slots: slots) ?? detailSlot(reading.all, prefix: "you.detail.", slots: slots) }
        switch kind {
        case "alienNumber": return "you.alienNumber"
        case "passportNumber": return "passport.number"
        case "passportExpiry": return "passport.expiryDate"
        case "passportIssue": return "passport.issueDate"
        case "passportIssuingCountry": return "passport.issuingCountry"
        case "i94Number": return "i94.number"
        case "licenceNumber": return "licence.number"
        case "licenceExpiry": return "licence.expiryDate"
        case "arrival":
            // Your last entry into the US, not the day you check in to a hotel.
            let entry = Words(field.context, field.name, field.label)
            return entry.hasAny(["last arrival", "u s", "united states", "i 94", "entry", "admi*"]) ? "usArrival.date" : nil
        case "departure", "return", "days", "destination": return nil
        case "street", "unit", "city", "state", "postalCode", "country": return "address.\(kind)"
        case "wholeAddress", "cityStateZip": return "address.full"
        case "email", "phone": return detailSlot(reading.label, prefix: "you.detail.", slots: slots.filter { SafariSharing.kind(ofSlot: $0) == .address }) ?? known("you.detail.\(kind)", in: slots)
        case "ssn": return known("you.detail.ssn", in: slots)
        default: return "you.\(kind)"
        }
    }

    /// "From" and "To" of a stay somewhere, and "Move-in date". Not "Desired move-in date".
    private static func stay(_ label: Words) -> String? {
        guard label.isOnly(stayWords) else { return nil }
        if label.hasAny(["from", "start", "moved in", "move in", "since", "beginning"]) { return "from" }
        return label.hasAny(["to", "end", "ended", "moved out", "move out", "until"]) ? "to" : nil
    }
    private static let stayWords = genericWords.union([
        "from", "to", "start", "end", "ended", "since", "beginning", "move", "moved", "out", "lived", "living", "resided", "residence", "address", "here", "at", "this", "dates", "current",
    ])

    /// The same detail by the name your documents gave it: "Phone", "Mobile phone" and "Phone number" are one.
    private static func known(_ slot: String, in slots: Set<String>) -> String? {
        if slots.contains(slot) { return slot }
        guard let dot = slot.range(of: ".detail.") else { return nil }
        let names: [String]
        switch slot[dot.upperBound...] {
        case "email": names = ["email-address", "e-mail", "e-mail-address", "personal-email", "primary-email"]
        case "phone": names = ["phone-number", "mobile-phone", "mobile-number", "mobile", "cell-phone", "cell-phone-number", "mobile-phone-number", "cell", "telephone",
                               "telephone-number", "primary-phone", "home-phone", "home-phone-number"]
        case "ssn": names = ["social-security-number", "social-security-no", "social-security"]
        case "employer": names = ["current-employer", "employer-name", "name-of-employer"]
        default: return nil
        }
        return names.map { slot[..<dot.upperBound] + $0 }.first(where: slots.contains)
    }

    /// A detail you or a relative has, such as "Height" or "Occupation", named by the field. In a field about someone
    /// else (`isTheirs`) only one about them, such as "Emergency contact".
    private static func detailSlot(_ words: Words, prefix: String, slots: Set<String>, isTheirs: Bool = false) -> String? {
        // "Employer address" isn't your employer, and "Work phone" isn't your phone.
        let more: Set<String> = [
            "address", "street", "city", "state", "zip", "postal", "country", "phone", "telephone", "mobile", "fax", "email", "date", "from", "to", "start", "end", "since",
            "number", "id", "code", "type", "reason", "explain", "work", "business", "secondary", "alternate", "other", "second", "additional", "previous", "former",
            "feet", "inches", "ft", "cm", "supervisor", "emergency", "school",
        ]
        return slots
            .filter { $0.hasPrefix(prefix) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
            .first { slot in
                let named = slot.dropFirst(prefix.count).split(separator: "-").map(String.init)
                guard !named.isEmpty, named.allSatisfy({ words.has($0 + "*") }), !isTheirs || Words(named.joined(separator: " ")).hasAny(others + kin) else { return false }
                let rest = words.list.filter { word in !named.contains { word.hasPrefix($0) } }
                // "Emergency contact’s occupation" isn't your emergency contact.
                if isTheirs { return rest.allSatisfy(filler.union(["name", "full", "person"]).contains) }
                // A phone or email is yours only when the field says nothing more.
                return SafariSharing.kind(ofSlot: slot) == .address ? rest.allSatisfy(filler.union(["number", "no", "address"]).contains) : !rest.contains(where: more.contains)
            }
    }

    /// Whether a field can hold a value at all: a date box takes only dates, and a list never your name.
    private static func fits(_ slot: String, _ field: FieldDescriptor) -> Bool {
        let last = slot.split(separator: ".").last.map(String.init) ?? slot
        let isDate = ["dateOfBirth", "issueDate", "expiryDate", "from", "to", "departure", "return", "date"].contains(last) || last.contains("date")
        let isName = last.lowercased().hasSuffix("name") || last == "givenNames"
        let isDetail = slot.contains(".detail.") && SafariSharing.kind(ofSlot: slot) != .address && !last.hasPrefix("social-security")
        // "Last, First, Middle": your names are only here the other way round.
        if isName, [field.label, field.placeholder ?? ""].contains(where: isLastNameFirst) { return false }
        switch field.inputType {
        case "date", "month": return isDate
        case "radio": return last == "sex" || isDetail
        case "number": return isDate ? datePart(field) != nil : !isName && !["street", "city", "state", "country", "nationality"].contains(last)
        case "email": return last.contains("mail")
        case "textarea": return ["full", "street"].contains(last) || isDetail
        default: break
        }
        guard !field.options.isEmpty else { return true }
        if isDate { return datePart(field) != nil }
        // "+46 Sweden": the code before a phone number.
        if ["country", "nationality"].contains(last), field.options.filter({ $0.contains("+") }).count * 2 > field.options.count { return false }
        return ["sex", "state", "country", "nationality", "countryOfBirth", "issuingCountry", "city", "cityOfBirth", "placeOfBirth", "destination"].contains(last) || isDetail
    }

    /// "Last, First", "Surname, given names", "Family name first".
    private static func isLastNameFirst(_ text: String) -> Bool {
        Words(text).text.range(of: " (last|sur|family) ?(names?)?( and)? (first|given|fore)", options: .regularExpression) != nil
    }

    // MARK: Parts of a value

    private static func part(of field: FieldDescriptor, for slot: String) -> ValuePart? {
        if slot.hasSuffix("ddress.full") { return kind(of: field) == "cityStateZip" ? .cityLine : nil }
        let isPhone = SafariSharing.kind(ofSlot: slot) == .address && slot.contains(".detail.") && !slot.contains("mail")
        guard isPhone || slot.contains(".detail.social-security") || slot.hasSuffix(".detail.ssn") else { return datePart(field) }
        let words = Reading(field).all, hint = field.autocomplete?.lowercased() ?? ""
        if words.hasAny(["last 4", "last four", "line number", "suffix"]) || hint.hasSuffix("tel-local-suffix") { return .last }
        if words.has("area") || hint.hasSuffix("tel-area-code") { return .first }
        if words.hasAny(["prefix", "exchange"]) || hint.hasSuffix("tel-local-prefix") { return .middle }
        return nil
    }

    /// Whether the field takes only the day, month or year of a date.
    static func datePart(_ field: FieldDescriptor) -> ValuePart? {
        if let hint = field.autocomplete?.lowercased() {
            if hint.hasSuffix("bday-day") { return .day }
            if hint.hasSuffix("bday-month") { return .month }
            if hint.hasSuffix("bday-year") { return .year }
        }
        guard field.inputType != "date", field.inputType != "month" else { return nil }
        let options = field.options.map { $0.lowercased() }
        if !options.isEmpty {
            let numbers = options.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if options.contains(where: { $0.contains("jan") }) && options.contains(where: { $0.contains("dec") }) { return .month }
            if numbers.count >= 28, numbers.allSatisfy({ (1...31).contains($0) }) { return .day }
            if numbers.count >= 12, numbers.count <= 13, numbers.allSatisfy({ (1...12).contains($0) }) { return .month }
            if numbers.contains(where: { $0 > 1900 }) { return .year }
        }
        // A whole date says all its parts: "mm/dd/yyyy", "day, month, year", "MM/YYYY". Beside a box for two or four
        // characters, it's the format of the boxes together.
        var field = field
        if let length = field.maxLength, length < 5, DateFormat(text: field.placeholder ?? "") != nil { field.placeholder = nil }
        let words = Reading(field).all
        let day = words.hasAny(["day", "dd"]), month = words.hasAny(["month", "mm", "mmm"]), year = words.hasAny(["year", "yyyy", "yy"])
        if (day ? 1 : 0) + (month ? 1 : 0) + (year ? 1 : 0) > 1 { return nil }
        if day { return .day }
        if month { return .month }
        if year || field.maxLength == 4 { return .year }
        return nil
    }

    // MARK: Fields that belong together

    /// "Address" is the street when the city has a field of its own, else all of it. A form with no field for
    /// the apartment gets it after the street, as you'd write it.
    private static func joinAddresses(_ fields: [FieldDescriptor], slots: Set<String>, memory: [String: String], matches: inout [String: FieldMatch]) {
        for group in Dictionary(grouping: fields.filter { $0.inputType != "file" }, by: \.context).values {
            let found = Set(group.compactMap { matches[$0.id]?.slot }), kinds = group.map(kind(of:))
            // "Country", "City" and "State" with no street among a passport's details say where it was issued.
            let title = Reading(group[0]).titles.first { !isFormTitle($0) }
            let isDocumentOnly = title.map(isDocument) == true && !found.contains("address.street") && !found.contains("address.postalCode")
            for (field, kind) in zip(group, kinds) {
                var match = matches[field.id]
                if match == nil, kind == "address", memory[field.memoryKey] == nil, fits("address.full", field), owner(of: Reading(field)) == .you, slots.contains("address.full") {
                    match = FieldMatch(slot: "address.full", part: nil, source: .rule)
                }
                guard var match, [.rule, .autocomplete].contains(match.source) else { continue }
                let place = String(match.slot.prefix { $0 != "." })
                guard ["address", "previousAddress"].contains(place) else { continue }
                if isDocumentOnly, ["address.city", "address.state", "address.country"].contains(match.slot) {
                    let isIssuer = match.slot == "address.country" && slots.contains("passport.issuingCountry") && title?.has("passport") == true
                    matches[field.id] = isIssuer ? FieldMatch(slot: "passport.issuingCountry", part: nil, source: .rule) : nil
                    continue
                }
                if match.part == .cityLine { continue }
                let hasCity = found.contains("\(place).city") || found.contains("\(place).postalCode") || group.contains { matches[$0.id]?.part == .cityLine }
                if kind == "address", match.slot == "\(place).full", hasCity, slots.contains("\(place).street") { match.slot = "\(place).street" }
                if match.slot == "\(place).street" {
                    // A house number of its own: which part is the street is for you to say.
                    if kinds.contains("houseNumber") { matches[field.id] = nil; continue }
                    if !found.contains("\(place).unit"), slots.contains("\(place).unit"), slots.contains("\(place).full") {
                        (match.slot, match.part) = ("\(place).full", .streetLine)
                    }
                }
                // The four digits after a ZIP code, which most documents don't show.
                if match.slot == "\(place).postalCode", field.maxLength == 4 { matches[field.id] = nil; continue }
                matches[field.id] = match
            }
        }
    }

    /// Three boxes in a row for one number (503 555 0134, 000 12 3456) or one date, which only their lengths
    /// tell apart.
    private static func splitNumbers(_ fields: [FieldDescriptor], matches: inout [String: FieldMatch]) {
        guard fields.count > 2 else { return }
        for start in 0..<(fields.count - 2) {
            let boxes = Array(fields[start...(start + 2)])
            guard let first = matches[boxes[0].id], boxes.allSatisfy({ $0.options.isEmpty && (matches[$0.id] == nil || matches[$0.id]?.slot == first.slot) }) else { continue }
            let lengths = boxes.map { $0.maxLength ?? 0 }
            let parts: [ValuePart]
            if first.slot.contains(".detail."), lengths == [3, 3, 4] || lengths == [3, 2, 4] {
                parts = [.first, .middle, .last]
            } else if lengths == [2, 2, 4], first.part == nil, matches[boxes[1].id]?.part == nil {
                let hints = boxes.map { $0.placeholder ?? "" }.joined(separator: "/")
                let order = ([hints] + boxes.map(\.label) + [boxes[0].context]).lazy.compactMap { DateFormat(text: $0) }.first
                parts = order?.startsWithDay == true ? [.day, .month, .year] : [.month, .day, .year]
            } else if lengths == [4, 2, 2], boxes.allSatisfy({ matches[$0.id] != nil }), matches[boxes[1].id]?.part == nil, !first.slot.contains(".detail.") {
                parts = [.year, .month, .day]
            } else {
                continue
            }
            for (box, part) in zip(boxes, parts) { matches[box.id] = FieldMatch(slot: first.slot, part: part, source: first.source) }
        }
    }

    /// The same question again is someone else's, unless it's a second look at yours: "Confirm email", or
    /// your name again under "Billing" or "Signature".
    private static func dropRepeats(_ fields: [FieldDescriptor], matches: inout [String: FieldMatch]) {
        var seen: [String: FieldDescriptor] = [:]
        for field in fields {
            guard let match = matches[field.id], [.rule, .autocomplete].contains(match.source),
                  ["you", "passport", "licence", "i94"].contains(match.slot.prefix { $0 != "." }) else { continue }
            let key = "\(match.slot)|\(match.part?.rawValue ?? "")"
            guard let earlier = seen[key] else { seen[key] = field; continue }
            let reading = Reading(field)
            let isYours = reading.asked.hasAny(["confirm*", "re enter", "reenter", "retype", "repeat", "verify", "again", "print"]) || reading.titles.contains {
                $0.hasAny(["you", "your", "yourself", "applicant", "personal", "billing", "shipping", "delivery", "mailing", "signature", "declaration", "certification", "contact"])
            }
            if earlier.context == field.context ? earlier.label == field.label && !isYours : !isYours { matches[field.id] = nil }
        }
    }

    // MARK: Rows

    /// The sections that repeat, with the slot that counts their rows.
    static let repeatedSections: [(name: String, slot: String)] = [
        ("Previous addresses", "previousAddress.street"), ("Trips", "trip.departure"),
        ("Arrivals in the US", "usArrival.date"), ("Children", "family.child.fullName"), ("Siblings", "family.sibling.fullName"),
    ]

    /// Gives each matched field its entry. Repeated sections fill in page order: the first previous-address
    /// fields get the most recent previous address, the next set the one before, and so on. Rows the page
    /// has no room for are counted, so you can add another on the site and fill again.
    static func assign(_ fields: [FieldDescriptor], matches: [String: FieldMatch], catalog: FormCatalog) -> FormAssignment {
        var entries: [String: String] = [:]
        var seen: [String: Int] = [:]
        for field in fields {
            guard let match = matches[field.id] else { continue }
            let rows = catalog.entries(slot: match.slot)
            guard let first = rows.first else { continue }
            if first.row == nil {
                entries[field.id] = first.id
            } else {
                let key = "\(match.slot)|\(match.part?.rawValue ?? "")"
                let index = seen[key, default: 0]
                seen[key] = index + 1
                if index < rows.count { entries[field.id] = rows[index].id }
            }
        }
        var remaining: [String: Int] = [:]
        for section in repeatedSections {
            let available = catalog.entries(slot: section.slot).count
            let place = section.slot.prefix(upTo: section.slot.lastIndex(of: ".") ?? section.slot.endIndex) + "."
            let onPage = seen.filter { $0.key.hasPrefix(place) }.values.max() ?? 0
            if onPage > 0, available > onPage { remaining[section.name] = available - onPage }
        }
        return FormAssignment(entries: entries, matches: matches, remaining: remaining)
    }

    // MARK: Values

    /// "A-" → "A negative". "A+" and "A-" differ only in their sign.
    static func signed(_ text: String) -> String {
        [(#"\+"#, "positive"), ("[-−–]", "negative")].reduce(text.trimmingCharacters(in: .whitespaces)) { text, sign in
            text.replacingOccurrences(of: #"\b(ab|a|b|o|rh)\s?"# + sign.0 + "(ve)?$", with: "$1 " + sign.1, options: [.regularExpression, .caseInsensitive])
        }
    }

    /// What will actually be entered: for a dropdown or radio group, the choice that matches. The page script
    /// chooses the same way (`match` in `WebFillScript.fill`).
    static func shown(_ candidates: [String], in field: FieldDescriptor) -> String? {
        guard !field.options.isEmpty else { return candidates.first }
        func words(_ text: String) -> String {
            let plain = signed(text).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().filter { !"'’.".contains($0) }
            return " " + plain.map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") + " "
        }
        let options = field.options.map { ($0, words($0)) }, wanted = candidates.map(words).filter { $0 != "  " }
        for candidate in wanted {
            if let option = options.first(where: { $0.1.filter { $0 != " " } == candidate.filter { $0 != " " } }) { return option.0 }
        }
        let long = wanted.filter { $0.count > 5 || Int($0.trimmingCharacters(in: .whitespaces)) != nil }
        // "Never married" isn't "Married".
        func denies(_ words: String) -> Bool { words.range(of: " (never|not?|non|un|formerly|previously) ", options: .regularExpression) != nil }
        for test in [{ (option: String, value: String) in option.hasPrefix(value) }, { $0.contains($1) && (denies($1) || !denies($0)) }] {
            for candidate in long {
                if let option = options.filter({ test($0.1, candidate) }).min(by: { $0.1.count < $1.1.count }) { return option.0 }
            }
        }
        return candidates.first
    }

    /// The ways a value can be written into a field, best first: a dropdown takes whichever option matches.
    /// Empty when the field takes a part that the value doesn't have.
    static func candidates(for value: String, kind: FormValueKind, part: ValuePart?, field: FieldDescriptor) -> [String] {
        switch kind {
        case .date: return date(value, part: part, field: field)
        case .sex:
            switch TwoScripts.sex(value) {
            case "F": return ["F", "Female", "FEMALE", "Woman"]
            case "M": return ["M", "Male", "MALE", "Man"]
            default: return [value, "X", "Unspecified", "Another gender"]
            }
        case .country:
            let value = TwoScripts.latin(value)
            guard let names = Countries.names(for: value) else { return [value, value.capitalized] }
            if !field.options.isEmpty { return [value] + names.filter { $0 != value } }
            if let length = field.maxLength, length == 2 || length == 3 { return [names[names.count - (length == 2 ? 1 : 2)]] }
            // A box you write in: "China" for "CHN", else as your document says it.
            return [value.count <= 3 ? names[0] : value]
        case .text, .number: return text(value, part: part, field: field)
        }
    }

    private static func date(_ value: String, part: ValuePart?, field: FieldDescriptor) -> [String] {
        guard let date = SimpleDate(iso: value) else { return [value] }
        let month = DateFormat.months[date.month - 1]
        switch part {
        case .day: return [String(format: "%02d", date.day), String(date.day)]
        case .month: return [String(format: "%02d", date.month), String(date.month), String(month.prefix(3)).uppercased(), String(month.prefix(3)), month, month.uppercased(), "Sept"].filter { $0 != "Sept" || date.month == 9 }
        case .year: return [String(date.year)]
        default:
            if field.inputType == "date" { return [date.iso] }
            if field.inputType == "month" { return [String(date.iso.prefix(7))] }
            return [(DateFormat(field) ?? DateFormat.us).write(date)]
        }
    }

    private static func text(_ value: String, part: ValuePart?, field: FieldDescriptor) -> [String] {
        let digits = value.filter(\.isNumber)
        switch part {
        case .first, .middle, .last:
            // 503 555 0134, with or without the 1 for the US in front, or 000 12 3456.
            let number = digits.count == 11 && digits.first == "1" ? String(digits.dropFirst()) : digits
            guard number.count == 10 || number.count == 9 else { return [] }
            let middle = number.count == 10 ? 3 : 2
            switch part {
            case .first: return [String(number.prefix(3))]
            case .middle: return [String(number.dropFirst(3).prefix(middle))]
            default: return [String(number.suffix(4))]
            }
        case .streetLine: return [AddressParts.lines(value).street]
        case .cityLine: return [AddressParts.lines(value).city].filter { !$0.isEmpty }
        default: break
        }
        if let state = USStates.state(value) {
            if !field.options.isEmpty { return [value, state.name, state.code] }
            if field.maxLength == 2 { return [state.code] }
        }
        let reading = Reading(field)
        switch self.kind(of: reading) {
        case "middleName" where field.maxLength == 1 || reading.asked.hasAny(["initial", "m i", "mi"]): return [String(value.prefix(1))]
        case "givenNames" where reading.asked.has("initial"):
            // "First name and middle initial": "ANNA M".
            let names = value.split(separator: " ")
            return [([names.first.map(String.init)] + [names.dropFirst().first.map { String($0.prefix(1)) }]).compactMap { $0 }.joined(separator: " ")]
        case "unit" where value.count <= 6 && !reading.label.hasAny(["number", "no", "unit"]) && (reading.all.has("2") || reading.asked.has("etc")): return ["Apt \(value)"]
        default: break
        }
        // "(503) 555-0134" where only 5035550134 fits.
        if digits.count >= 7, !value.contains(where: \.isLetter), field.inputType == "number" || value.count > field.maxLength ?? .max {
            let short = digits.count == 11 && digits.first == "1" && field.maxLength == 10 ? String(digits.dropFirst()) : digits
            if short.count <= field.maxLength ?? .max { return [short] }
        }
        return [value]
    }
}

/// How a site wants a date written: "MM/DD/YYYY", "DD-MMM-YYYY", "MM/YYYY", "Day/Month/Year".
nonisolated struct DateFormat {
    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let us = DateFormat(pieces: ["mm", "dd", "yyyy"], separator: "/")

    private var pieces: [String]
    private var separator: String

    var startsWithDay: Bool { pieces.first?.first == "d" }

    private init(pieces: [String], separator: String) {
        self.pieces = pieces
        self.separator = separator
    }

    /// The format in the field's hint or label. Without one, a box for eight characters has no room for slashes.
    init?(_ field: FieldDescriptor) {
        if let format = DateFormat(text: field.placeholder ?? "") ?? DateFormat(text: field.label) {
            self = format
        } else if field.maxLength == 8 {
            self.init(pieces: ["mm", "dd", "yyyy"], separator: "")
        } else {
            return nil
        }
    }

    /// Letters say it best: in "Before 12/31/2008 (DD/MM/YYYY)" the number is only a limit.
    init?(text: String) {
        let text = text.lowercased()
        guard let format = DateFormat(letters: text) ?? Self.spelled(text).flatMap(DateFormat.init(letters:)) else { return nil }
        self = format
    }

    private init?(letters text: String) {
        if let range = text.range(of: #"\b(mmddyyyy|ddmmyyyy|yyyymmdd)\b"#, options: .regularExpression) {
            let run = text[range]
            self.init(pieces: run.hasPrefix("y") ? ["yyyy", "mm", "dd"] : [String(run.prefix(2)), String(run.dropFirst(2).prefix(2)), "yyyy"], separator: "")
            return
        }
        let piece = "(?:d{1,2}|m{1,4}|y{4}|yy?|day|month|year)", gap = #"\s?[/.,\-\s]\s?"#
        guard let range = text.range(of: #"\b"# + piece + gap + piece + "(?:" + gap + piece + #")?\b"#, options: .regularExpression) else { return nil }
        let found = text[range]
        let pieces = found.split { !$0.isLetter }.map { ["day": "dd", "month": "mm", "year": "yyyy", "y": "yyyy"][$0] ?? String($0) }
        // "M.D." is a doctor.
        guard Set(pieces.map(\.first)).count == pieces.count, pieces.contains(where: { $0.hasPrefix("y") }) else { return nil }
        let between = String(found.drop { $0.isLetter }.prefix { !$0.isLetter }).trimmingCharacters(in: .whitespaces)
        self.init(pieces: pieces, separator: between.isEmpty ? (pieces.contains("mmm") ? " " : "/") : between == "," ? "/" : between)
    }

    /// An example with its letters: "31/12/1990" says "dd/mm/yyyy". A number over 12 is the day, and a date with dots
    /// starts with it. "01/02/1990" can be both, so it says nothing. Nor does "1.2.3", which is the number of a question.
    private static func spelled(_ text: String) -> String? {
        guard let range = text.range(of: #"\b([0-9]{4}|[0-9]{1,2})\s?([/.\-\s])\s?[0-9]{1,2}\s?\2\s?([0-9]{4}|[0-9]{1,2})\b"#, options: .regularExpression) else { return nil }
        let example = text[range], numbers = example.split { !$0.isNumber }.compactMap { Int($0) }, year = numbers[2] > 99 ? "yyyy" : "yy"
        if year == "yy", !example.contains(where: { "/-".contains($0) }) { return nil }
        let letters: [String]
        switch (numbers[0], numbers[1]) {
        case (1000..., 1...12): letters = ["yyyy", "mm", "dd"]
        case (13...31, 1...12): letters = ["dd", "mm", year]
        case (1...12, 13...31): letters = ["mm", "dd", year]
        case (1...12, 1...12) where example.contains("."): letters = ["dd", "mm", year]
        default: return nil
        }
        return letters.joined(separator: String(example.drop { $0.isNumber }.prefix { !$0.isNumber }))
    }

    func write(_ date: SimpleDate) -> String {
        let month = Self.months[date.month - 1]
        return pieces.map { piece in
            switch piece {
            case "d": String(date.day)
            case "dd": String(format: "%02d", date.day)
            case "m": String(date.month)
            case "mm": String(format: "%02d", date.month)
            case "mmm": String(month.prefix(3)).uppercased()
            case "mmmm": month
            case "yy": String(format: "%02d", date.year % 100)
            default: String(format: "%04d", date.year)
            }
        }.joined(separator: separator)
    }
}

// MARK: Remembering per website

/// Matches you corrected, per website: "this field is my passport number". Only field names and slots are
/// kept, never values.
nonisolated enum FormMemory {
    private static let key = "formFieldMemory"

    static func matches(for site: String) -> [String: String] {
        (UserDefaults.standard.dictionary(forKey: key)?[site] as? [String: String]) ?? [:]
    }

    /// Remembers which slot a field takes on a site. Nil means "none of my values", so it's left alone.
    static func remember(_ slot: String?, for field: FieldDescriptor, on site: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        var matches = (all[site] as? [String: String]) ?? [:]
        matches[field.memoryKey] = slot ?? ""
        all[site] = matches
        UserDefaults.standard.set(all, forKey: key)
    }

    static func forget(site: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[site] = nil
        UserDefaults.standard.set(all, forKey: key)
    }

    static func forgetAll() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
