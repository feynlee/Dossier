import Foundation

/// What the Safari extension may fill, by kind of fact. You choose in Dossier › Settings › AutoFill › Safari.
/// Kept in the app group, so the extension reads the same choice. Holds no values.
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
                let detail = rest.dropFirst("detail.".count)
                if ["email", "phone", "telephone", "mobile", "email-address", "phone-number"].contains(where: { detail.hasPrefix($0) }) { return .address }
                return .other
            }
            return .names
        default:
            return .other
        }
    }

    // MARK: Storage

    private static let kindsKey = "safari.sharedKinds"
    static let suggestionsKey = "safari.showSuggestions"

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

    static func allows(_ entry: FormEntry, in kinds: Set<Kind> = shared) -> Bool {
        kinds.contains(kind(ofSlot: entry.slot))
    }
}
