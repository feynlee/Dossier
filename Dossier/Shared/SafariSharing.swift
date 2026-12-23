import Foundation

/// What the Safari extension may fill, by kind of fact. You choose in Dossier › Settings › AutoFill › Safari.
/// Kept in the app group, so the extension reads the same choice, and the app reads what the extension last
/// said about itself. Holds no values.
nonisolated enum SafariSharing {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case names, address, numbers, travel, family, other

        var id: String { rawValue }

        var title: String {
            switch self {
            case .names: "Names and birth date"
            case .address: "Contact and address"
            case .numbers: "Passport and ID numbers"
            case .travel: "Trips and arrivals"
            case .family: "Family members"
            case .other: "Other details"
            }
        }

        var subtitle: String {
            switch self {
            case .names: "Name, date and place of birth, sex, nationality"
            case .address: "Current and previous addresses, email, phone"
            case .numbers: "Passport, licence, I-94, A-Number"
            case .travel: "Dates you left and came back"
            case .family: "Parents, spouse, children, siblings"
            case .other: "Height, employer, health and other details"
            }
        }

        var symbol: String {
            switch self {
            case .names: "person.text.rectangle"
            case .address: "house"
            case .numbers: "number"
            case .travel: "airplane"
            case .family: "person.2"
            case .other: "list.bullet"
            }
        }

        var isOnByDefault: Bool { [.names, .address, .numbers].contains(self) }
    }

    /// Which kind a catalog slot belongs to: "you.givenName" → names, "passport.number" → numbers.
    static func kind(ofSlot slot: String) -> Kind {
        let parts = slot.split(separator: ".").map(String.init)
        switch parts.first {
        case "address", "previousAddress": return .address
        case "passport", "licence", "i94": return .numbers
        case "trip", "usArrival": return .travel
        case "family": return .family
        case "you":
            let rest = parts.dropFirst().joined(separator: ".")
            if rest == "alienNumber" { return .numbers }
            if rest.hasPrefix("detail.") {
                return isContact(rest.dropFirst("detail.".count)) ? .address : .other
            }
            return .names
        default:
            return .other
        }
    }

    /// "email", "home-phone", "mobile-number": how to reach you, whichever words the document used. Not
    /// "emergency-contact-phone", which is someone else's.
    private static func isContact(_ detail: Substring) -> Bool {
        let words = detail.split(separator: "-").map(String.init), means = ["email", "phone", "telephone", "mobile", "cell"]
        if let first = words.first, means.contains(first) { return true }
        return words.contains(where: means.contains) && words.allSatisfy { (means + ["number", "address", "home", "personal", "primary"]).contains($0) }
    }

    // MARK: Storage

    private static let kindsKey = "safari.sharedKinds"
    static let suggestionsKey = "safari.showSuggestions"
    static let fillButtonKey = "safari.showFillButton"
    static let lastSeenKey = "safari.lastSeen"
    static let allSitesKey = "safari.hasAllSites"

    static var defaults: UserDefaults { UserDefaults(suiteName: "group.liziyue.Dossier") ?? .standard }

    static var shared: Set<Kind> {
        get {
            guard let raw = defaults.array(forKey: kindsKey) as? [String] else { return Set(Kind.allCases.filter(\.isOnByDefault)) }
            return Set(raw.compactMap(Kind.init(rawValue:)))
        }
        set { defaults.set(newValue.map(\.rawValue).sorted(), forKey: kindsKey) }
    }

    /// Whether tapping a field on a web page shows Dossier's list under it. On by default.
    static var showsSuggestions: Bool {
        get { defaults.object(forKey: suggestionsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: suggestionsKey) }
    }

    /// Whether a page with a form shows the "Fill 12 fields" button at the bottom. On by default.
    static var showsFillButton: Bool {
        get { defaults.object(forKey: fillButtonKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: fillButtonKey) }
    }

    /// A number that needs Face ID counts as an ID number too, wherever it's kept: a Social Security number is among the
    /// other details, and a relative's passport number among the family.
    static func allows(_ entry: FormEntry, in kinds: Set<Kind> = shared) -> Bool {
        kinds.contains(kind(ofSlot: entry.slot)) && (!entry.isSensitive || kinds.contains(.numbers))
    }

    // MARK: Someone else

    /// Without a dot, because `@AppStorage` doesn't notice a change of a key with one.
    static let familyKey = "safariSharesFamily"

    /// Whether you can fill forms for the other people in your vault too, each with their own values. Off by default:
    /// the extension then has nothing of theirs. The kinds above count for them as well.
    static var sharesFamily: Bool {
        get { defaults.bool(forKey: familyKey) }
        set { defaults.set(newValue, forKey: familyKey) }
    }

    /// Whom you can choose in Safari: you first, then the others with something to fill. Empty when it's only you.
    static func people(in family: AutoFillStore.Family?, kinds: Set<Kind> = shared) -> [String] {
        let others = (family?.people ?? []).filter { person in person.entries.contains { allows($0, in: kinds) } }.map(\.name)
        guard let family, !others.isEmpty else { return [] }
        return [family.owner] + others
    }

    // MARK: What the extension says about itself

    /// When the extension last sent a message. Nil until it runs in Safari for the first time, so the setup
    /// guide knows that it's turned on. Up to a minute behind.
    static var lastSeen: Date? {
        get { defaults.object(forKey: lastSeenKey) as? Date }
        set { defaults.set(newValue, forKey: lastSeenKey) }
    }

    /// Whether Safari lets the extension work on every website, as of its last message. Nil until it has said so.
    static var hasAllSites: Bool? {
        get { defaults.object(forKey: allSitesKey) as? Bool }
        set { defaults.set(newValue, forKey: allSitesKey) }
    }

    /// Records a message from the extension. The date is written at most once a minute, because every form
    /// sends messages; a change of access is written at once.
    static func recordMessage(hasAllSites access: Bool?, at now: Date = .now) {
        if let access, access != hasAllSites { hasAllSites = access }
        if let lastSeen, abs(now.timeIntervalSince(lastSeen)) < 60 { return }
        lastSeen = now
    }
}
