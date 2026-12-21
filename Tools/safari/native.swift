import Foundation
import LocalAuthentication

// Runs the extension's real native code (SafariWebExtensionHandler and the form matcher) outside iOS, for
// check.mjs: one JSON message per line in, one JSON reply per line out. The vault, the Keychain and Face ID
// are stand-ins with made-up values; everything else is the code that ships.

/// "Sealed" values are the text with a mark in front, so a value that leaks without being opened shows it.
nonisolated struct Sealer: Sendable {
    static let shared = Sealer()
    struct Locked: Error {}
    func seal(_ value: String, sensitive: Bool) throws -> Data { Data(((sensitive ? "gated:" : "sealed:") + value).utf8) }
    func open(_ sealed: Data) throws -> String {
        let text = String(decoding: sealed, as: UTF8.self)
        guard text.hasPrefix("sealed:") else { throw Locked() }
        return String(text.dropFirst(7))
    }
    func openSensitive(_ sealed: Data, context: LAContext) throws -> String {
        let text = String(decoding: sealed, as: UTF8.self)
        guard text.hasPrefix("gated:"), context.hasPassed, !context.isInvalid else { throw Locked() }
        return String(text.dropFirst(6))
    }
}

enum Authenticator {
    static func authenticate(reason: String, fresh: Bool = false) async throws -> LAContext {
        let context = LAContext()
        try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        return context
    }
}

nonisolated enum AutoFillStore {
    struct Snapshot: Sendable { var entries: [FormEntry]; var updated: Date }
    nonisolated(unsafe) static var snapshot: Snapshot?
    static func load() -> Snapshot? { snapshot }
}

/// A made-up person: the specimen passport's holder, with two earlier homes and a family.
nonisolated enum Sample {
    static func entry(_ slot: String, _ label: String, _ value: String, group: String = "You", kind: FormValueKind = .text, sensitive: Bool = false, row: Int? = nil) -> FormEntry {
        FormEntry(slot: slot, row: row, label: label, group: group, kind: kind, isSensitive: sensitive,
                  sealed: try! Sealer.shared.seal(value, sensitive: sensitive), masked: sensitive ? "•••• " + value.suffix(4) : nil)
    }

    static let entries: [FormEntry] = [
        entry("you.familyName", "Family name", "ERIKSSON"), entry("you.givenNames", "Given names", "ANNA MARIA"),
        entry("you.givenName", "First name", "ANNA"), entry("you.middleName", "Middle name", "MARIA"),
        entry("you.fullName", "Full name", "ANNA MARIA ERIKSSON"), entry("you.dateOfBirth", "Date of birth", "1990-08-12", kind: .date),
        entry("you.placeOfBirth", "Place of birth", "STOCKHOLM, SWEDEN"), entry("you.cityOfBirth", "City of birth", "STOCKHOLM"),
        entry("you.countryOfBirth", "Country of birth", "SWEDEN", kind: .country), entry("you.sex", "Sex", "F", kind: .sex),
        entry("you.nationality", "Nationality", "SWEDEN", kind: .country),
        entry("you.alienNumber", "A-Number", "A000000000", kind: .number, sensitive: true),
        entry("you.detail.email", "Email", "anna@example.com"), entry("you.detail.phone", "Phone", "(503) 555-0134"),
        entry("you.detail.marital-status", "Marital status", "Married"), entry("you.detail.height", "Height", "5'7\""),
        entry("you.detail.employer", "Employer", "Northwind Traders"),
        entry("you.detail.social-security-number", "Social Security number", "000-12-3456", kind: .number, sensitive: true),
        entry("passport.number", "Passport number", "C01234567", group: "Passport", kind: .number, sensitive: true),
        entry("passport.issueDate", "Passport issue date", "2019-03-14", group: "Passport", kind: .date),
        entry("passport.expiryDate", "Passport expiry date", "2029-03-14", group: "Passport", kind: .date),
        entry("passport.issuingCountry", "Passport issuing country", "SWEDEN", group: "Passport", kind: .country),
        entry("licence.number", "Driver’s licence number", "ERIKSAM90812", group: "Driver’s licence", kind: .number, sensitive: true),
        entry("licence.expiryDate", "Driver’s licence expiry date", "2027-08-12", group: "Driver’s licence", kind: .date),
        entry("i94.number", "I-94 number", "00000000000", group: "I-94", kind: .number, sensitive: true),
        entry("address.street", "Street", "88 Pine Ave", group: "Current address"), entry("address.unit", "Apartment or unit", "12", group: "Current address"),
        entry("address.city", "City", "Portland", group: "Current address"), entry("address.state", "State", "OR", group: "Current address"),
        entry("address.postalCode", "ZIP code", "97205", group: "Current address"),
        entry("address.country", "Country", "United States", group: "Current address", kind: .country),
        entry("address.full", "Address", "88 Pine Ave, Apt 12, Portland, OR 97205", group: "Current address"),
        entry("address.from", "Lived at the current address since", "2023-06-01", group: "Current address", kind: .date),
        entry("trip.departure", "Trip · date left the US", "2023-07-01", group: "Trip 1", kind: .date, row: 0),
        entry("usArrival.date", "Arrival in the US · date", "2023-07-13", group: "Arrival 1", kind: .date, row: 0),
        entry("family.father.fullName", "Father’s full name", "ERIK ERIKSSON", group: "Father · ERIK ERIKSSON"),
        entry("family.father.familyName", "Father’s family name", "ERIKSSON", group: "Father · ERIK ERIKSSON"),
        entry("family.father.givenName", "Father’s given names", "ERIK", group: "Father · ERIK ERIKSSON"),
        entry("family.father.dateOfBirth", "Father’s date of birth", "1958-02-03", group: "Father · ERIK ERIKSSON", kind: .date),
        entry("family.mother.fullName", "Mother’s full name", "KARIN BERG", group: "Mother · KARIN BERG"),
        entry("family.mother.familyName", "Mother’s family name", "BERG", group: "Mother · KARIN BERG"),
        entry("family.mother.givenName", "Mother’s given names", "KARIN", group: "Mother · KARIN BERG"),
        entry("family.spouse.fullName", "Spouse’s full name", "JON LINDQVIST", group: "Spouse · JON LINDQVIST"),
        entry("family.spouse.familyName", "Spouse’s family name", "LINDQVIST", group: "Spouse · JON LINDQVIST"),
        entry("family.spouse.givenName", "Spouse’s given names", "JON", group: "Spouse · JON LINDQVIST"),
    ] + homes

    static let homes: [FormEntry] = [
        ("412 Alder St", "3B", "Seattle", "WA", "98101", "2020-08-01", "2022-07-31"), ("1 Main St", "", "Boston", "MA", "02108", "2018-09-01", "2020-07-31"),
    ].enumerated().flatMap { row, home in
        let group = "Previous address \(row + 1)"
        let parts = [("street", home.0), ("unit", home.1), ("city", home.2), ("state", home.3), ("postalCode", home.4), ("full", "\(home.0), \(home.2), \(home.3) \(home.4)")]
        return parts.filter { !$0.1.isEmpty }.map { entry("previousAddress.\($0.0)", "Previous address · \($0.0)", $0.1, group: group, row: row) }
            + [entry("previousAddress.from", "Previous address · from", home.5, group: group, kind: .date, row: row),
               entry("previousAddress.to", "Previous address · to", home.6, group: group, kind: .date, row: row)]
    }
}

@main
struct Native {
    static func main() async {
        AutoFillStore.snapshot = .init(entries: Sample.entries, updated: .now)
        SafariSharing.shared = Set(SafariSharing.Kind.allCases)
        while let line = readLine() {
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            let reply = message["test"] == nil ? await SafariWebExtensionHandler.handle(message) : test(message)
            let data = try! JSONSerialization.data(withJSONObject: reply)
            print(String(decoding: data, as: UTF8.self))
            fflush(nil)
        }
    }

    /// What the tests set and look at from outside: `{test: {...}}`.
    static func test(_ message: [String: Any]) -> [String: Any] {
        let set = message["test"] as? [String: Any] ?? [:]
        if let answer = set["faceID"] as? String { LAContext.answer = answer }
        if set["clearPrompts"] != nil { LAContext.prompts = [] }
        if let kinds = set["shared"] as? [String] { SafariSharing.shared = Set(kinds.compactMap(SafariSharing.Kind.init(rawValue:))) }
        return ["prompts": LAContext.prompts]
    }
}
