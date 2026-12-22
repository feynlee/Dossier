import Foundation
import LocalAuthentication

// MARK: Building

extension FormCatalog {
    /// Builds your catalog from the vault. Values are sealed again as they're copied, so the catalog can be
    /// kept (for AutoFill) without anything in the clear. For a family member, see `build(for:documents:overrides:)`.
    @MainActor
    static func build(documents: [SourceDocument], overrides: [ProfileOverride]) -> FormCatalog {
        let ready = documents.filter { !$0.isGone && $0.isReady }
        let timeline = TimelineLoader.timeline(from: ready)
        let profile = Profile.build(documents: ready, overrides: overrides, timeline: timeline)
        var home = timeline.currentHome
        let address = profile.value(.currentAddress, context: nil) ?? home?.address
        // An address that you typed and that no document shows: since when is for you to say, and the home on record
        // is one you lived in before.
        if let address, let known = home, !LifeTimeline.sameHome(address, known.address) { home = nil }
        return FormCatalog(entries: entries(of: Holder(
            // Yours, and never a family member's.
            group: "You", documents: ready.owners, profile: profile, details: ProfileDetails.build(documents: ready), timeline: timeline,
            address: address, addressSince: home?.start,
            previousHomes: timeline.homes.filter { $0.id != home?.id && $0.start <= timeline.today }
        )))
    }

    /// The person a catalog is for, with what their documents say. Every value in the catalog comes from here.
    struct Holder {
        /// Where the values show in lists: "You", or a family member's name.
        var group: String
        var documents: [SourceDocument]
        var profile: Profile
        var details: ProfileDetails
        var timeline: LifeTimeline
        /// Where they live now, since when, and where they lived before.
        var address: String?
        var addressSince: SimpleDate?
        var previousHomes: [LifeTimeline.Home]
    }

    /// The entries for one person, named as in every form: "you" is the person the form is for.
    @MainActor
    static func entries(of holder: Holder) -> [FormEntry] {
        let profile = holder.profile, you = holder.group
        var builder = Builder()

        // You.
        // A passport in two scripts: forms take the Latin letters.
        let latin = { (key: ProfileKey) in profile.value(key, context: nil).map(TwoScripts.latin) }
        let surname = latin(.surname)
        let givenNames = latin(.givenNames)
        let given = givenNames?.split(separator: " ").map(String.init) ?? []
        builder.add("you.familyName", "Family name", group: you, surname)
        builder.add("you.givenNames", "Given names", group: you, givenNames)
        builder.add("you.givenName", "First name", group: you, given.first)
        builder.add("you.middleName", "Middle name", group: you, given.count > 1 ? given.dropFirst().joined(separator: " ") : nil)
        builder.add("you.fullName", "Full name", group: you, [givenNames, surname].compactMap { $0 }.joined(separator: " ").nilIfEmpty)
        builder.add("you.dateOfBirth", "Date of birth", group: you, profile.value(.dateOfBirth, context: nil), kind: .date)
        let birthplace = latin(.placeOfBirth)
        builder.add("you.placeOfBirth", "Place of birth", group: you, birthplace)
        builder.add("you.cityOfBirth", "City of birth", group: you, birthplace.map(Self.city))
        builder.add("you.countryOfBirth", "Country of birth", group: you, birthplace.flatMap(Self.country), kind: .country)
        builder.add("you.sex", "Sex", group: you, latin(.sex), kind: .sex)
        builder.add("you.nationality", "Nationality", group: you, latin(.nationality), kind: .country)
        builder.addSensitive("you.alienNumber", "A-Number", group: you, profile: profile, key: .alienNumber)
        for detail in holder.details.you {
            builder.addDetail("you.detail.\(Self.slugify(detail.label))", detail.label, group: you, detail: detail)
        }

        // Documents.
        builder.addSensitive("passport.number", "Passport number", group: "Passport", profile: profile, key: .passportNumber)
        if let passport = profile.entry(.passportNumber)?.fact?.document {
            builder.add("passport.issueDate", "Passport issue date", group: "Passport", passport.fact(.issueDate).flatMap { VaultReader.value(of: $0) }, kind: .date)
            builder.add("passport.expiryDate", "Passport expiry date", group: "Passport", passport.fact(.expiryDate).flatMap { VaultReader.value(of: $0) }, kind: .date)
            builder.add("passport.issuingCountry", "Passport issuing country", group: "Passport", passport.fact(.issuingAuthority).flatMap { VaultReader.value(of: $0) }, kind: .country)
        }
        builder.addSensitive("licence.number", "Driver’s licence number", group: "Driver’s licence", profile: profile, key: .licenceNumber)
        if let licence = profile.entry(.licenceNumber)?.fact?.document {
            builder.add("licence.expiryDate", "Driver’s licence expiry date", group: "Driver’s licence", licence.fact(.expiryDate).flatMap { VaultReader.value(of: $0) }, kind: .date)
        }
        // Each entry to the US gets a new number, and a travel history doesn't print one: it's the number on the
        // last record you added that has one.
        let records = holder.documents.filter { $0.kind == .i94 }.sorted { $0.ingestedAt > $1.ingestedAt }
        if let fact = records.lazy.compactMap({ $0.fact(.i94Number) }).first {
            builder.addSealed("i94.number", "I-94 number", group: "I-94", fact: fact)
        }

        // Where you live, then where you lived.
        if let address = holder.address {
            builder.addAddress(prefix: "address", label: "", group: "Current address", address: address, row: nil)
            builder.add("address.from", "Lived at the current address since", group: "Current address", holder.addressSince?.iso, kind: .date)
        }
        for (row, home) in holder.previousHomes.sorted(by: { $0.start > $1.start }).enumerated() {
            let group = "Previous address \(row + 1)"
            builder.addAddress(prefix: "previousAddress", label: "Previous address", group: group, address: home.address, row: row)
            builder.add("previousAddress.from", "Previous address · from", group: group, home.start.iso, kind: .date, row: row)
            builder.add("previousAddress.to", "Previous address · to", group: group, home.end?.iso, kind: .date, row: row)
        }

        // Trips outside the US (from I-94 records), newest first, and arrivals into the US.
        let timeline = holder.timeline
        let trips = timeline.trips.sorted { $0.departure > $1.departure }
        for (row, trip) in trips.enumerated() {
            let group = "Trip \(row + 1)"
            builder.add("trip.departure", "Trip · date left the US", group: group, trip.departure.iso, kind: .date, row: row)
            builder.add("trip.return", "Trip · date returned to the US", group: group, trip.arrival?.iso, kind: .date, row: row)
            builder.add("trip.days", "Trip · days outside the US", group: group, trip.arrival == nil ? nil : String(trip.days(today: timeline.today)), kind: .number, row: row)
            builder.add("trip.destination", "Trip · destination", group: group, trip.destination, kind: .country, row: row)
        }
        let arrivals = trips.compactMap { trip in trip.arrival.map { ($0, trip.arrivalPort) } }
        for (row, arrival) in arrivals.enumerated() {
            builder.add("usArrival.date", "Arrival in the US · date", group: "Arrival \(row + 1)", arrival.0.iso, kind: .date, row: row)
            builder.add("usArrival.port", "Arrival in the US · port", group: "Arrival \(row + 1)", arrival.1, row: row)
        }

        // Family. Children and siblings repeat; the others are one person each.
        var counts: [Relation: Int] = [:]
        for person in holder.details.family {
            let row: Int?
            if person.relation == .child || person.relation == .sibling {
                row = counts[person.relation, default: 0]
                counts[person.relation] = (row ?? 0) + 1
            } else {
                // One father, one mother, one spouse: the first found.
                guard counts[person.relation] == nil else { continue }
                counts[person.relation] = 1
                row = nil
            }
            let prefix = "family.\(person.relation.rawValue)"
            let who = person.relation.label
            let group = person.title
            let name = person.details.first { $0.label.lowercased() == "name" }?.value ?? person.name
            let parts = name?.split(separator: " ").map(String.init) ?? []
            builder.add("\(prefix).fullName", "\(who)’s full name", group: group, name, row: row)
            builder.add("\(prefix).familyName", "\(who)’s family name", group: group, parts.count > 1 ? parts.last : nil, row: row)
            builder.add("\(prefix).givenName", "\(who)’s given names", group: group, parts.count > 1 ? parts.dropLast().joined(separator: " ") : nil, row: row)
            for detail in person.details where detail.label.lowercased() != "name" {
                let slug = Self.slugify(detail.label)
                let kind: FormValueKind = detail.value.flatMap(SimpleDate.init(iso:)) != nil ? .date : (slug == "nationality" ? .country : .text)
                builder.addDetail("\(prefix).\(Self.knownSlug(slug))", "\(who)’s \(detail.label.lowercased())", group: group, detail: detail, kind: kind, row: row)
            }
        }
        return builder.entries
    }

    /// "STOCKHOLM, SWEDEN" → "STOCKHOLM".
    static func city(_ place: String) -> String {
        place.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? place
    }

    /// "STOCKHOLM, SWEDEN" → "SWEDEN"; nil without a comma.
    static func country(_ place: String) -> String? {
        let parts = place.split(separator: ",")
        return parts.count > 1 ? parts.last?.trimmingCharacters(in: .whitespaces) : nil
    }

    /// "Eye colour" → "eye-color".
    static func slugify(_ label: String) -> String {
        label.lowercased()
            .replacingOccurrences(of: "colour", with: "color")
            .unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
    }

    /// Family details that forms ask for by name get the same slugs as yours.
    static func knownSlug(_ slug: String) -> String {
        switch slug {
        case "date-of-birth", "birth-date", "born": "dateOfBirth"
        case "place-of-birth", "birthplace", "city-of-birth": "placeOfBirth"
        case "nationality", "citizenship": "nationality"
        default: "detail.\(slug)"
        }
    }

    struct Builder {
        var entries: [FormEntry] = []

        mutating func add(_ slot: String, _ label: String, group: String, _ value: String?, kind: FormValueKind = .text, row: Int? = nil) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
                  let sealed = try? Sealer.shared.seal(value, sensitive: false) else { return }
            entries.append(FormEntry(slot: slot, row: row, label: label, group: group, kind: kind, isSensitive: false, sealed: sealed))
        }

        @MainActor
        mutating func addSensitive(_ slot: String, _ label: String, group: String, profile: Profile, key: ProfileKey) {
            guard let entry = profile.entry(key) else { return }
            let sealed = entry.override.flatMap { $0.isSensitive ? $0.sealedValue : nil } ?? entry.fact?.sealedValue
            guard let sealed else { return }
            entries.append(FormEntry(slot: slot, label: label, group: group, kind: .text, isSensitive: true, sealed: sealed, masked: profile.masked(key)))
        }

        @MainActor
        mutating func addSealed(_ slot: String, _ label: String, group: String, fact: Fact) {
            entries.append(FormEntry(slot: slot, label: label, group: group, kind: .text, isSensitive: fact.isSensitive, sealed: fact.sealedValue, masked: fact.isSensitive ? VaultReader.masked(fact) : nil))
        }

        @MainActor
        mutating func addDetail(_ slot: String, _ label: String, group: String, detail: ProfileDetails.Detail, kind: FormValueKind = .text, row: Int? = nil) {
            if detail.isSensitive {
                entries.append(FormEntry(slot: slot, row: row, label: label, group: group, kind: kind, isSensitive: true, sealed: detail.fact.sealedValue, masked: VaultReader.masked(detail.fact)))
            } else {
                add(slot, label, group: group, detail.value, kind: detail.value.flatMap(SimpleDate.init(iso:)) != nil ? .date : kind, row: row)
            }
        }

        mutating func addAddress(prefix: String, label: String, group: String, address: String, row: Int?) {
            let parts = AddressParts(address)
            let lead = label.isEmpty ? "" : "\(label) · "
            add("\(prefix).full", "\(lead)\(label.isEmpty ? "Address" : "full address")", group: group, address, row: row)
            add("\(prefix).street", "\(lead)\(label.isEmpty ? "Street" : "street")", group: group, parts.street, row: row)
            add("\(prefix).unit", "\(lead)\(label.isEmpty ? "Apt, suite or unit" : "apt, suite or unit")", group: group, parts.unit, row: row)
            add("\(prefix).city", "\(lead)\(label.isEmpty ? "City" : "city")", group: group, parts.city, row: row)
            add("\(prefix).state", "\(lead)\(label.isEmpty ? "State" : "state")", group: group, parts.state, row: row)
            add("\(prefix).postalCode", "\(lead)\(label.isEmpty ? "ZIP code" : "ZIP code")", group: group, parts.postalCode, row: row)
            add("\(prefix).country", "\(lead)\(label.isEmpty ? "Country" : "country")", group: group, parts.country, kind: .country, row: row)
        }
    }
}
