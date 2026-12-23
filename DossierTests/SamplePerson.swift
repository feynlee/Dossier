import Foundation
#if canImport(Dossier)
@testable import Dossier
#endif

/// A made-up person with everything forms ask for: the specimen passport's holder, with two earlier homes and a
/// family. WebFillTests and the tests of the Safari extension (Tools/safari) fill the same forms with it.
nonisolated enum SamplePerson {
    /// Numbers need Face ID, unless `isGated` is false.
    static func entries(isGated: Bool = true) throws -> [FormEntry] { try sealed(you + homes, isGated: isGated) }

    /// Jon, the spouse, for forms that you fill in for someone else. The two share only their address.
    static func spouse(isGated: Bool = true) throws -> [FormEntry] {
        try sealed(jon + you.filter { $0.slot.hasPrefix("address.") && $0.slot != "address.from" }, isGated: isGated)
    }

    private static func sealed(_ values: [Value], isGated: Bool) throws -> [FormEntry] {
        try values.map { value in
            let isSensitive = value.isNumber && isGated
            return FormEntry(slot: value.slot, row: value.row, label: value.label, group: value.group, kind: value.kind, isSensitive: isSensitive,
                             sealed: try Sealer.shared.seal(value.text, sensitive: isSensitive), masked: isSensitive ? "•••• " + value.text.suffix(4) : nil)
        }
    }

    private struct Value { var slot, label, text, group: String; var kind: FormValueKind; var isNumber: Bool; var row: Int? }

    private static func entry(_ slot: String, _ label: String, _ value: String, group: String = "You", kind: FormValueKind = .text, sensitive: Bool = false, row: Int? = nil) -> Value {
        Value(slot: slot, label: label, text: value, group: group, kind: kind, isNumber: sensitive, row: row)
    }

    private static let you: [Value] = [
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
    ]

    private static let jon: [Value] = [
        entry("you.familyName", "Family name", "LINDQVIST", group: "Jon"), entry("you.givenNames", "Given names", "JON OSKAR", group: "Jon"),
        entry("you.givenName", "First name", "JON", group: "Jon"), entry("you.middleName", "Middle name", "OSKAR", group: "Jon"),
        entry("you.fullName", "Full name", "JON OSKAR LINDQVIST", group: "Jon"), entry("you.dateOfBirth", "Date of birth", "1988-11-23", group: "Jon", kind: .date),
        entry("you.placeOfBirth", "Place of birth", "OSLO, NORWAY", group: "Jon"), entry("you.cityOfBirth", "City of birth", "OSLO", group: "Jon"),
        entry("you.countryOfBirth", "Country of birth", "NORWAY", group: "Jon", kind: .country), entry("you.sex", "Sex", "M", group: "Jon", kind: .sex),
        entry("you.nationality", "Nationality", "NORWAY", group: "Jon", kind: .country),
        entry("passport.number", "Passport number", "N7654321", group: "Passport", kind: .number, sensitive: true),
        entry("passport.expiryDate", "Passport expiry date", "2031-05-19", group: "Passport", kind: .date),
        entry("family.spouse.fullName", "Spouse’s full name", "ANNA MARIA ERIKSSON", group: "Spouse · ANNA MARIA ERIKSSON"),
        entry("family.spouse.familyName", "Spouse’s family name", "ERIKSSON", group: "Spouse · ANNA MARIA ERIKSSON"),
        entry("family.spouse.givenName", "Spouse’s given names", "ANNA MARIA", group: "Spouse · ANNA MARIA ERIKSSON"),
        entry("family.spouse.dateOfBirth", "Spouse’s date of birth", "1990-08-12", group: "Spouse · ANNA MARIA ERIKSSON", kind: .date),
    ]

    private static let homes: [Value] = [
        ("412 Alder St", "3B", "Seattle", "WA", "98101", "2020-08-01", "2022-07-31"), ("1 Main St", "", "Boston", "MA", "02108", "2018-09-01", "2020-07-31"),
    ].enumerated().flatMap { row, home in
        let group = "Previous address \(row + 1)"
        let parts = [("street", home.0), ("unit", home.1), ("city", home.2), ("state", home.3), ("postalCode", home.4), ("full", "\(home.0), \(home.2), \(home.3) \(home.4)")]
        return parts.filter { !$0.1.isEmpty }.map { entry("previousAddress.\($0.0)", "Previous address · \($0.0)", $0.1, group: group, row: row) }
            + [entry("previousAddress.from", "Previous address · from", home.5, group: group, kind: .date, row: row),
               entry("previousAddress.to", "Previous address · to", home.6, group: group, kind: .date, row: row)]
    }
}
