#if DEBUG
import Foundation

/// The documents of `-SampleVaultLarge`: made up, in every category, for four people and their household. They have
/// about as many facts as real ones, so that a measured time says something about a full vault.
extension SampleVault {
    /// The same kind of document, once a year or so, for each of some people.
    private struct Series {
        var category: String
        var folder: String
        var title: String
        var kind = DocumentKind.other
        var people = [LibraryPlacement.household]
        var years: [Int]
        /// How many years one counts, for a kind that ends.
        var lasts: Int?
        /// What it records, for a kind without facts of its own.
        var sections: [(String, [String])] = []
    }

    private struct Person {
        var given: String
        var birth: String
        var place: String
        var sex: String
        /// Makes the made-up numbers of two people differ.
        var digit: Int
    }

    private static let family = [
        Person(given: "Li", birth: "1988-02-11", place: "STOCKHOLM, SWEDEN", sex: "M", digit: 1),
        Person(given: "Mei", birth: "1990-07-23", place: "UPPSALA, SWEDEN", sex: "F", digit: 2),
        Person(given: "Anna", birth: "2015-05-04", place: "SEATTLE, USA", sex: "F", digit: 3),
        Person(given: "Tom", birth: "2018-11-30", place: "SEATTLE, USA", sex: "M", digit: 4),
    ]

    private static let everyone = family.map(\.given)
    private static let adults = ["Li", "Mei"]

    private static let blood = ["Hemoglobin", "White cells", "Platelets", "Glucose", "Creatinine", "Sodium", "Potassium", "Cholesterol", "Triglycerides", "Vitamin D"]
    private static let doses = ["MMR · dose 1", "MMR · dose 2", "Tdap", "Polio · dose 1", "Polio · dose 2", "Polio · dose 3", "Hepatitis B · dose 1", "Hepatitis B · dose 2", "Varicella", "Influenza"]
    private static let boxes = ["Wages", "Federal tax withheld", "Social security wages", "Medicare wages", "State wages", "State tax"]

    private static let series = [
        Series(category: "Identity", folder: "Passports", title: "Passport", kind: .passport, people: everyone, years: [2014, 2024], lasts: 10),
        Series(category: "Identity", folder: "Driver’s licences", title: "Driver’s licence", kind: .driversLicense, people: adults, years: [2019, 2023], lasts: 6),
        Series(category: "Identity", folder: "State IDs", title: "State ID", kind: .stateID, people: ["Anna", "Tom"], years: [2024], lasts: 6),
        Series(category: "Identity", folder: "Birth certificates", title: "Birth certificate", people: everyone, years: [2020], sections: [("Certificate", ["Registrar", "Place", "Copy"])]),
        Series(category: "Immigration", folder: "EAD cards", title: "EAD card", kind: .employmentAuthorization, people: adults, years: [2020, 2022, 2024, 2026], lasts: 2),
        Series(category: "Immigration", folder: "Visas", title: "Visa", kind: .visa, people: everyone, years: [2019], lasts: 10),
        Series(category: "Immigration", folder: "USCIS notices", title: "USCIS notice", kind: .uscisNotice, people: adults, years: [2019, 2020, 2021, 2022, 2023, 2024]),
        Series(category: "Immigration", folder: "I-94 records", title: "I-94 record", kind: .i94, people: everyone, years: [2025]),
        Series(category: "Health", folder: "Lab results", title: "Lab results", people: everyone, years: [2022, 2023, 2024, 2025], sections: [("Blood", blood)]),
        Series(category: "Health", folder: "Vaccination records", title: "Vaccination record", people: everyone, years: [2024], sections: [("Vaccinations", doses)]),
        Series(category: "Health", folder: "Prescriptions", title: "Prescription", people: adults, years: [2024, 2025], sections: [("Medicine", ["Name", "Dose", "Refills"])]),
        Series(category: "Insurance", folder: "Health insurance", title: "Health insurance", years: Array(2019...2026), lasts: 1, sections: [("Cover", ["Plan", "Deductible", "Copay", "Phone"])]),
        Series(category: "Insurance", folder: "Auto insurance", title: "Auto insurance", years: Array(2020...2026), lasts: 1, sections: [("Cover", ["Vehicle", "Liability", "Collision"])]),
        Series(category: "Money", folder: "Bank statements", title: "Bank statement", people: adults, years: Array(2022...2026), sections: [("Balance", ["Opening", "Closing", "Interest"])]),
        Series(category: "Taxes", folder: "Tax returns", title: "Tax return", years: Array(2016...2025), sections: [("Form 1040", ["Total income", "Taxable income", "Refund"])]),
        Series(category: "Taxes", folder: "W-2s", title: "W-2", people: adults, years: Array(2020...2025), sections: [("Boxes", boxes)]),
        Series(category: "Home", folder: "Leases", title: "Lease", kind: .lease, years: [2016, 2018, 2020, 2022, 2024, 2026], lasts: 2),
        Series(category: "Home", folder: "Utility bills", title: "Utility bill", years: Array(2022...2026), sections: [("Bill", ["Amount", "Due"])]),
        Series(category: "Vehicles", folder: "Registrations", title: "Vehicle registration", years: Array(2022...2026), lasts: 1, sections: [("Vehicle", ["Model", "Colour"])]),
        Series(category: "Work", folder: "Contracts", title: "Offer letter", people: adults, years: [2019, 2023], sections: [("Offer", ["Role", "Start", "Salary"])]),
        Series(category: "Work", folder: "Pay stubs", title: "Pay stub", people: adults, years: [2025, 2026], sections: [("Pay", ["Gross", "Net", "Hours"])]),
        Series(category: "Education", folder: "Diplomas", title: "Diploma", people: adults, years: [2010, 2013], sections: [("Degree", ["Programme", "Honours"])]),
        Series(category: "Education", folder: "School reports", title: "School report", people: ["Anna", "Tom"], years: [2025, 2026], sections: [("Marks", ["Reading", "Maths", "Science"])]),
        Series(category: "Legal", folder: "Wills", title: "Will", people: adults, years: [2023], sections: [("Will", ["Executor", "Witness"])]),
        Series(category: "Purchases", folder: "Receipts", title: "Receipt", years: Array(2022...2026), sections: [("Receipt", ["Shop", "Total"])]),
        Series(category: "Travel", folder: "Bookings", title: "Flight booking", years: Array(2022...2026), sections: [("Flight", ["From", "To", "Seat"])]),
        Series(category: "Other", folder: "Memberships", title: "Library card", people: everyone, years: [2025], sections: [("Card", ["Branch"])]),
    ]

    static func large() -> [Sample] {
        series.flatMap { series in
            series.people.flatMap { name in
                series.years.map { year in sample(series, of: name, year: year) }
            }
        }
    }

    private static func sample(_ series: Series, of name: String, year: Int) -> Sample {
        let start = "\(year)-03-14", end = series.lasts.map { "\(year + $0)-03-13" }
        let person = family.first { $0.given == name }
        let place = LibraryPlacement(
            person: name, category: series.category, folder: series.folder,
            name: "\(name) · \(series.title) · \(start)" + (end.map { " to \($0)" } ?? "")
        )
        var contents = series.sections.flatMap { section, labels in
            labels.enumerated().map { (section, $1, "\(year % 100 + $0 * 7).\($0)") }
        }
        if series.kind == .other, let end { contents.append(("Dates", "Until", end)) }
        return Sample(
            file: "\(name) \(series.title) \(year).pdf", kind: series.kind, title: series.title, placement: place,
            facts: facts(series.kind, of: person, year: year, start: start, end: end), contents: contents,
            trips: series.kind == .i94 ? trips : []
        )
    }

    /// The facts that Dossier keeps from this kind of document. Every number is made up.
    private static func facts(_ kind: DocumentKind, of person: Person?, year: Int, start: String, end: String?) -> [(FactKey, String)] {
        let number = "\(person?.digit ?? 0)\(year)00\(person?.digit ?? 0)"
        var facts: [(FactKey, String)] = []
        if let person { facts += [(.givenNames, person.given.uppercased()), (.surname, "SAMPLE")] }
        if let person, kind != .other {
            facts += [(.dateOfBirth, person.birth), (.sex, person.sex), (.placeOfBirth, person.place), (.nationality, "SWE")]
        }
        switch kind {
        case .passport:
            facts += [(.documentNumber, "X\(number)"), (.issuingAuthority, "SAMPLE AUTHORITY")]
        case .driversLicense, .stateID:
            facts += [(.documentNumber, "SAMPLE\(number)"), (.address, address(in: year)), (.licenseClass, "C")]
        case .employmentAuthorization:
            facts += [(.alienNumber, "00000000\(person?.digit ?? 0)"), (.documentNumber, "ZZZ\(number)"), (.uscisCategory, "C09")]
        case .visa:
            facts += [(.documentNumber, "V\(number)"), (.uscisCategory, "B2")]
        case .uscisNotice:
            facts += [(.receiptNumber, "ZZZ\(number)"), (.formType, "I-765"), (.noticeDate, start)]
        case .i94:
            facts += [(.i94Number, "0000\(number)"), (.classOfAdmission, "B2"), (.admitUntil, "\(year + 1)-03-13")]
        case .lease:
            facts += [(.address, address(in: year)), (.leaseStartDate, start)] + (end.map { [(.leaseEndDate, $0)] } ?? [])
        default:
            break
        }
        switch kind {
        case .employmentAuthorization:
            facts += [(.validFrom, start)] + (end.map { [(.validUntil, $0)] } ?? [])
        case .lease, .uscisNotice, .i94:
            break
        default:
            facts += [(.issueDate, start)] + (kind == .other ? [] : end.map { [(.expiryDate, $0)] } ?? [])
        }
        return facts
    }

    /// A new home every two years.
    private static func address(in year: Int) -> String { "\((year - 2000) / 2 * 11) Pine Ave, Seattle, WA 98101" }

    /// Two weeks away, twice a year.
    private static let trips: [(date: String, isArrival: Bool, port: String)] = (2016...2025).flatMap { year in
        ["04", "10"].flatMap { month in
            [("\(year)-\(month)-02", false, "SEA"), ("\(year)-\(month)-16", true, "SEA")]
        }
    }
}
#endif
