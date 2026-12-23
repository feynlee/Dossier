import Foundation
import Testing
@testable import Dossier

/// What the matcher makes of fields as real web forms label them. The one-tap fill writes values without a
/// review first, so a field that isn't surely yours must stay empty.
struct FormMatcherTests {
    static let slots: Set<String> = [
        "you.familyName", "you.givenName", "you.givenNames", "you.middleName", "you.fullName", "you.dateOfBirth", "you.placeOfBirth", "you.cityOfBirth",
        "you.countryOfBirth", "you.sex", "you.nationality", "you.alienNumber", "you.detail.email", "you.detail.phone", "you.detail.marital-status", "you.detail.height",
        "you.detail.eye-color", "you.detail.employer", "you.detail.occupation", "you.detail.social-security-number", "passport.number", "passport.issueDate",
        "passport.expiryDate", "passport.issuingCountry", "licence.number", "licence.expiryDate", "i94.number", "usArrival.date", "trip.departure", "trip.return",
        "address.full", "address.street", "address.unit", "address.city", "address.state", "address.postalCode", "address.country", "address.from",
        "previousAddress.full", "previousAddress.street", "previousAddress.unit", "previousAddress.city", "previousAddress.state", "previousAddress.postalCode",
        "previousAddress.from", "previousAddress.to", "family.father.fullName", "family.father.familyName", "family.father.givenName", "family.father.dateOfBirth",
        "family.mother.fullName", "family.mother.familyName", "family.mother.givenName", "family.spouse.fullName", "family.spouse.familyName", "family.spouse.givenName",
        "family.spouse.detail.social-security-number",
    ]
    static let yesNo = ["", "Yes", "No"]

    func field(_ label: String, in section: String = "", name: String = "", type: String = "text", options: [String] = [], hint: String? = nil, max: Int? = nil, auto: String? = nil, id: String? = nil) -> FieldDescriptor {
        FieldDescriptor(id: id ?? label + name, memoryKey: label, label: label, context: section, name: name, autocomplete: auto, inputType: options.isEmpty ? type : "select", options: options, placeholder: hint, maxLength: max)
    }

    func slot(_ field: FieldDescriptor) -> String? { FormMatcher.match(field, slots: Self.slots)?.slot }

    func expect(_ cases: [(FieldDescriptor, String?)], sourceLocation: SourceLocation = #_sourceLocation) {
        for (field, wanted) in cases {
            let found = slot(field)
            #expect(found == wanted, "\(field.label) [\(field.context)] \(field.name): \(found ?? "nothing"), not \(wanted ?? "nothing")", sourceLocation: sourceLocation)
        }
    }

    /// What you chose for a field is kept by its name. One that the site makes up on each visit can be another field's
    /// next time.
    @Test func remembersFieldsByANameThatStays() {
        func key(name: String = "", id: String = "", label: String = "Email", section: String = "") -> String? {
            FieldDescriptor(webField: ["token": "d1", "name": name, "idAttr": id, "label": label, "section": section])?.memoryKey
        }
        #expect(key(name: "email", id: "x") == "name:email")
        #expect(key(name: "ctl00$Main$tbxEMAIL") == "name:ctl00$Main$tbxEMAIL")
        #expect(key(id: "job_application_email") == "id:job_application_email")
        #expect(key(id: "input_1_3") == "id:input_1_3")
        #expect(key(name: "form1:email") == "name:form1:email")
        #expect(key(section: "Spouse — Visa application") == "label:email|spouse")
        #expect(key() == "label:email")
        for id in [":r5:", ":r1h:-form-item", "«r2»", "_r_a_", "mui-12", "mat-input-0", "react-select-3-input", "input-42", "ember301", "3f2b8c1a-9d4e-4f6a-8b7c-1d2e3f4a5b6c"] {
            #expect(key(id: id) == "label:email", "\(id)")
        }
    }

    @Test func readsNamesTheWayFormsAskForThem() {
        expect([
            (field("First Name *"), "you.givenName"), (field("Given name(s)"), "you.givenNames"), (field("First and middle names"), "you.givenNames"), (field("Forename"), "you.givenName"),
            (field("Last name (family name)"), "you.familyName"), (field("Surname"), "you.familyName"), (field("M.I."), "you.middleName"), (field("MI"), "you.middleName"), (field("Middle Initial"), "you.middleName"),
            (field("Name"), "you.fullName"), (field("Your name", hint: "Jane Doe"), "you.fullName"), (field("Full legal name"), "you.fullName"), (field("First and last name"), "you.fullName"),
            (field("Name (as shown on passport)"), "you.fullName"), (field("Name", hint: "First name"), "you.givenName"), (field("", name: "fname"), "you.givenName"), (field("", name: "lastName"), "you.familyName"),
            (field("First / middle name"), "you.givenNames"), (field("(a) First name and middle initial"), "you.givenNames"), (field("Patient name"), "you.fullName"), (field("Guest 1 name"), "you.fullName"),
            // Two fields under one label, or the last name first: yours to do.
            (field("First Name Last Name"), nil), (field("Name (Last, First, Middle)"), nil), (field("Full name", hint: "Last, First, Middle"), nil), (field("Full name", hint: "Last name, first name"), nil),
            (field("Full legal name (surname, given names)"), nil), (field("Name (last name first)"), nil), (field("Name of applicant (last, first, middle initial)"), nil), (field("Father's full name (last, first)"), nil),
            (field("Full name (Last, First)", auto: "name"), nil), (field("First and last name", hint: "First and last name"), "you.fullName"), (field("Surname (as given in your passport)"), "you.familyName"),
        ])
    }

    @Test func leavesNamesThatArentYours() {
        for label in [
            "Landlord Name", "Name of the employee who referred you", "Pet Name", "Bank Name", "Name on card", "Company name", "Organization Name", "Employer name and address", "Preferred First Name", "Nickname",
            "Maiden name", "Other Given Names Used", "Full Name in Native Alphabet", "Last name at birth", "User name", "Building name", "School name", "Name of your doctor", "Cardholder name", "Emergency contact name", "Parent 1 family name",
        ] {
            #expect(slot(field(label)) != "you.fullName" && slot(field(label)) != "you.familyName" && slot(field(label)) != "you.givenName", "\(label) got \(slot(field(label)) ?? "")")
        }
        expect([
            (field("Surnames", in: "U.S. Point of Contact Information"), nil), (field("Phone", in: "Emergency Contact"), nil), (field("Name", in: "Emergency Contact"), nil), (field("Address", in: "References"), nil),
            (field("City", in: "Employment"), nil), (field("Phone", in: "Employment history"), nil), (field("State", in: "Vehicles and Pets"), nil), (field("Email", in: "Preparer's contact information"), nil),
            (field("First name", in: "Passenger 2"), nil), (field("First name", in: "Second applicant"), nil), (field("First name", in: "Co-applicant"), nil), (field("Email", in: "Subscribe to our newsletter"), nil),
            (field("Gender", in: "Voluntary Self-Identification", options: ["", "Male", "Female"]), nil), (field("Search by name", name: "q"), nil), (field("Street address", in: "Property details"), "address.street"),
        ].filter { $0.0.context != "Property details" })
        // But these are you.
        expect([
            (field("First name", in: "Passenger 1"), "you.givenName"), (field("First name", in: "Employment application"), "you.givenName"), (field("Phone", in: "Contact information"), "you.detail.phone"),
            (field("Phone", in: "Springfield Clinic: new patient form"), "you.detail.phone"), (field("First Name", in: "Apply for this job"), "you.givenName"),
        ])
    }

    /// Your number and your details go only into fields about you. What you have about someone else, such as your
    /// emergency contact, goes where the field names them, and your employer where it's your own work.
    @Test func leavesDetailsThatArentYours() {
        for title in ["Co-applicant", "Beneficiary", "Guarantor", "Emergency contact", "Household member 1", "Dependent 2", "Applicant 2", "Alternate contact", "Employment — Co-applicant", "Employment — Spouse"] {
            for label in ["Social Security number", "Occupation", "Employer", "Current company", "Marital status", "Height"] { #expect(slot(field(label, in: title)) == nil, "\(label) [\(title)]") }
        }
        expect([
            (field("Dependent’s Social Security number"), nil), (field("Social Security number of the deceased"), nil), (field("Social Security number", in: "Insurance information"), nil),
            (field("Provider phone"), nil), (field("PCP phone"), nil), (field("Vet phone"), nil), (field("Coach email"), nil), (field("Phone", in: "Secondary contact"), nil), (field("Name", in: "Alternate contact"), nil),
            (field("Name", in: "Primary care provider"), nil), (field("City", in: "Preferred pharmacy"), nil),
            // A form as a PDF has its titles in the fields' own words.
            (field("Part 4. Information About Beneficiary. 3. Enter U. S. Social Security Number (if any)."), nil),
            (field("Part 2. Information About You (Petitioner). 3. Enter U. S. Social Security Number (if any)."), "you.detail.social-security-number"),
            // But these are yours.
            (field("Employer", in: "Employment — Your details"), "you.detail.employer"), (field("Current company", in: "Employment"), "you.detail.employer"), (field("Occupation", in: "Employment"), "you.detail.occupation"),
        ])
        let more: Set<String> = ["you.detail.employer-address", "you.detail.emergency-contact", "you.detail.emergency-contact-phone", "you.detail.insurance-member-id"]
        for (field, wanted) in [
            (field("Employer address", in: "Employment"), "you.detail.employer-address"), (field("Emergency contact name"), "you.detail.emergency-contact"), (field("Emergency contact phone"), "you.detail.emergency-contact-phone"),
            (field("Emergency contact relationship"), nil), (field("Emergency contact’s occupation"), nil), (field("Insurance member ID", in: "Insurance information"), "you.detail.insurance-member-id"),
        ] {
            let found = FormMatcher.match(field, slots: Self.slots.union(more))?.slot
            #expect(found == wanted, "\(field.label): \(found ?? "nothing"), not \(wanted ?? "nothing")")
        }
    }

    @Test func knowsParentsFromOthers() {
        expect([
            (field("Surnames", in: "Mother's Full Name and Date of Birth", name: "tbxMOTHER_SURNAME"), "family.mother.familyName"), (field("Given Names", in: "Mother's Full Name", name: "tbxMOTHER_GIVEN_NAME"), "family.mother.givenName"),
            (field("Date of birth", in: "Father's Full Name and Date of Birth"), "family.father.dateOfBirth"), (field("Mother's name"), "family.mother.fullName"),
            (field("Name", in: "Parents: father — Family information: relatives"), "family.father.fullName"), (field("Family name", in: "Information about your parents"), nil),
            (field("Spouse's SSN"), "family.spouse.detail.social-security-number"), (field("Spouse's name", in: "Emergency contact"), "family.spouse.fullName"),
        ])
    }

    /// "Name — Spouse information — Visa application": the nearest title that says whose details these are counts.
    @Test func readsTheTitlesNearestFirst() {
        expect([
            (field("First name", in: "Name — Spouse information — Visa application"), "family.spouse.givenName"), (field("Phone", in: "Contact — Emergency contact — Your details"), nil),
            (field("Phone", in: "Your details — Employment"), "you.detail.phone"), (field("City", in: "Current address — Address history"), "address.city"), (field("City", in: "Address 2 — Previous addresses — Your details"), "previousAddress.city"),
            // Two boxes for one name, as form builders make them.
            (field("First", in: "Name"), "you.givenName"), (field("Last *", in: "Full Name *"), "you.familyName"), (field("", in: "Name", hint: "Middle"), "you.middleName"), (field("First", in: "Name — Emergency contact"), nil), (field("First", in: "Flights"), nil),
            // What a form is for isn't whose details it asks.
            (field("Name", in: "Pet adoption application"), "you.fullName"), (field("First name", in: "Spouse visa application"), "you.givenName"), (field("First name", in: "Child enrollment form"), nil),
            (field("Phone", in: "Springfield Clinic"), "you.detail.phone"), (field("City", in: "High school"), nil), (field("Phone", in: "Insurance information"), nil),
            (field("Last name", in: "Other names used"), nil), (field("Address", in: "Inviting person"), nil), (field("City", in: "New address"), nil), (field("ZIP code", in: "Moving from"), nil), (field("City", in: "Ship to a different address?"), nil),
            (field("Your email", in: "Refer a friend"), "you.detail.email"), (field("Friend's email", in: "Refer a friend"), nil), (field("Email", in: "Refer a friend"), nil), (field("Recipient email"), nil),
        ])
    }

    @Test func readsAddresses() {
        expect([
            (field("Street Address (Line 1)"), "address.street"), (field("Street Address (Line 2) *Optional"), "address.unit"), (field("Street Number and Name"), "address.street"), (field("Apt/Suite"), "address.unit"), (field("Unit #"), "address.unit"),
            (field("Apartment", name: "street_address_2"), "address.unit"), (field("City/Town"), "address.city"), (field("State", name: "address_state_id"), "address.state"), (field("ZIP Code"), "address.postalCode"), (field("Postal Zone/ZIP Code"), "address.postalCode"),
            (field("Country/Region", name: "countryCode"), "address.country"), (field("Address, City, State, ZIP"), "address.full"),
            // Not a place you live, or not a place.
            (field("City, State, ZIP"), "address.full"), (field("Phone number in the United States"), "you.detail.phone"), (field("State ID"), nil), (field("Please state your reason"), nil), (field("Country code", options: ["+1", "+46"]), nil),
            (field("Country", options: ["Sweden (+46)", "United States (+1)"]), nil), (field("Countries visited"), nil), (field("Country of origin"), nil), (field("Arrival city"), nil), (field("Number of units"), nil),
            (field("Is your mailing address the same as your home address?", options: Self.yesNo), nil), (field("Reason for leaving this address", type: "textarea"), nil), (field("Email address"), "you.detail.email"),
        ])
    }

    @Test func readsAPassportsSection() {
        let passport = "Passport/Travel Document Information", issued = "Where was the Passport/Travel Document Issued?"
        expect([
            (field("Passport No."), "passport.number"), (field("Passport #"), "passport.number"), (field("Number", in: passport), "passport.number"), (field("Document number", in: passport), "passport.number"), (field("Passport Book Number"), nil),
            (field("Issuance Date", in: issued, max: 4), "passport.issueDate"), (field("Expiration Date", in: issued, max: 4), "passport.expiryDate"), (field("Date of issue", in: passport), "passport.issueDate"), (field("Day", in: "When does your passport expire?"), "passport.expiryDate"),
            (field("City", in: issued), nil), (field("State/Province", in: issued), nil), (field("Country", in: issued), "passport.issuingCountry"), (field("Country/Authority that Issued Passport"), "passport.issuingCountry"),
            (field("Phone number", in: passport), "you.detail.phone"), (field("Visa expiration date", in: "Passport and visa"), nil), (field("Tax ID number", in: passport), nil),
            (field("If you do not have a passport, say why"), nil), (field("Surname", in: "Passport details"), "you.familyName"),
        ])
    }

    @Test func readsOtherNumbers() {
        expect([
            (field("Social Security #"), "you.detail.social-security-number"), (field("SSN"), "you.detail.social-security-number"), (field("Name as shown on your Social Security card"), nil),
            (field("Driver's License #"), "licence.number"), (field("Number", in: "Driver's license"), "licence.number"), (field("Expiration date", in: "Driver's license"), "licence.expiryDate"), (field("License plate"), nil), (field("Driver's license state"), nil),
            (field("A-Number (if any)"), "you.alienNumber"), (field("Alien Registration Number"), "you.alienNumber"), (field("Enter a number between 1 and 10"), nil), (field("USCIS Online Account Number"), nil),
            (field("I-94 number"), "i94.number"), (field("I94 Record Number"), "i94.number"), (field("I-94 expiration date"), nil), (field("Expiration date", in: "I-94 record"), nil),
        ])
    }

    @Test func readsBirthNationalityAndArrival() {
        let birth = "Date and Place of Birth"
        expect([
            (field("City", in: birth, name: "tbxAPP_POB_CITY"), "you.cityOfBirth"), (field("State/Province", in: birth), nil), (field("Country/Region", in: birth), "you.countryOfBirth"), (field("Date", in: birth, name: "ddlDOBDay", max: 2), "you.dateOfBirth"),
            (field("Day", in: "What is your date of birth?"), "you.dateOfBirth"), (field("City, State and Country of birth"), "you.placeOfBirth"), (field("Nationality at birth, if different"), nil), (field("Country of citizenship"), "you.nationality"), (field("Citizenship status", options: ["", "Citizen", "Resident"]), nil),
            (field("Date of last arrival in the U.S."), "usArrival.date"), (field("Arrival date", in: "Hotel booking"), nil), (field("Intended date of arrival"), nil), (field("Date of arrival", in: "I-94 information"), "usArrival.date"),
        ])
    }

    @Test func readsContactAndDetails() {
        expect([
            (field("Cell Phone *", type: "tel"), "you.detail.phone"), (field("Work Phone Number"), nil), (field("Secondary Phone Number"), nil), (field("Phone type", options: ["", "Home", "Mobile"]), nil), (field("Confirm email", type: "email"), "you.detail.email"), (field("Work email"), nil),
            (field("Work email", type: "email"), nil), (field("Phone extension"), nil), (field("Pharmacy phone"), nil), (field("Contact number"), "you.detail.phone"), (field("Current company"), "you.detail.employer"),
            (field("", type: "email", hint: "you@example.com"), "you.detail.email"), (field("Current Employer"), "you.detail.employer"), (field("Employer", in: "Employment"), "you.detail.employer"), (field("Employer Address", in: "Employment"), nil), (field("Supervisor Phone"), nil),
            (field("What is your occupation?"), "you.detail.occupation"), (field("Colour of eyes"), "you.detail.eye-color"), (field("Height (feet)", options: ["", "5", "6"]), nil), (field("Marital Status", options: ["", "MARRIED", "SINGLE"]), "you.detail.marital-status"),
        ])
    }

    @Test func readsStays() {
        expect([
            (field("From", in: "Previous Residence"), "previousAddress.from"), (field("To", in: "Previous Residence"), "previousAddress.to"), (field("Move-in Date", in: "Current Residence"), "address.from"), (field("Lived here since", in: "Home address"), "address.from"),
            (field("Desired Move-in Date", in: "Current Residence"), nil), (field("Member since"), nil), (field("From", in: "Flights"), nil), (field("From", in: "Employment history"), nil), (field("City", in: "Prior addresses"), "previousAddress.city"),
        ])
    }

    @Test func trustsTheSitesHintsOnlyForYou() {
        expect([
            (field("x", auto: "shipping given-name"), "you.givenName"), (field("x", auto: "username webauthn"), nil), (field("Name on card", auto: "cc-name"), nil), (field("Expiration date", auto: "cc-exp"), nil), (field("Phone", auto: "tel-country-code"), nil), (field("Phone", auto: "work tel"), nil),
            (field("First name", in: "Emergency contact", auto: "given-name"), nil), (field("Spouse's first name", auto: "given-name"), "family.spouse.givenName"), (field("Street", in: "Previous address", auto: "street-address"), "previousAddress.street"),
            (field("Location (City)", auto: "off"), "address.city"),
        ])
    }

    @Test func readsTheSitesOwnNames() {
        #expect(FormFieldMatcher.words("Pt2Line1a_FamilyName") == "pt2 line1a family name")
        #expect(FormFieldMatcher.words("ctl00$ddlDOBYear") == "ctl00 ddl dob year")
        #expect(FormFieldMatcher.words("ZIPCode") == "zip code" && FormFieldMatcher.words("Other IDs") == "other ids")
        expect([
            (field("", name: "customer.birthDate"), "you.dateOfBirth"), (field("", name: "zipcode"), "address.postalCode"), (field("", name: "address1"), "address.street"), (field("", name: "addressLine2"), "address.unit"), (field("", name: "address2City"), "address.city"),
            (field("", name: "ddlDOBYear"), "you.dateOfBirth"), (field("", name: "landlord_phone"), nil), (field("", name: "emailAddress"), "you.detail.email"), (field("", name: "MOTHER_SURNAME"), "family.mother.familyName"),
        ].map { pair in
            // A field without a label is described by its name.
            var (field, slot) = pair
            field.label = FormFieldMatcher.words(field.name)
            return (field, slot)
        })
    }

    // MARK: Fields together

    func matches(_ fields: [FieldDescriptor]) -> [FieldMatch?] {
        let matches = FormMatcher.matches(fields, slots: Self.slots)
        return fields.map { matches[$0.id] }
    }

    @Test func splitsAPhoneNumberAndASocialSecurityNumberInThree() {
        let phone = matches([field("Phone", name: "phone1", max: 3), field("", name: "phone2", max: 3), field("", name: "phone3", max: 4)])
        #expect(phone.map { $0?.part } == [.first, .middle, .last])
        let labelled = matches([field("Area code", in: "Phone", name: "phone_area", max: 3), field("Prefix", in: "Phone", name: "phone_prefix", max: 3), field("Line number", in: "Phone", name: "phone_line", max: 4)])
        #expect(labelled.map { $0?.part } == [.first, .middle, .last])
        let ssn = matches([field("Social Security Number", name: "ssn1", max: 3), field("Social Security Number", name: "ssn2", max: 2), field("Social Security Number", name: "ssn3", max: 4)])
        #expect(ssn.map { $0?.part } == [.first, .middle, .last])

        func write(_ value: String, _ part: ValuePart) -> [String] { FormMatcher.candidates(for: value, kind: .text, part: part, field: field("x")) }
        #expect(write("(503) 555-0134", .first) == ["503"] && write("+1 503 555 0134", .middle) == ["555"] && write("(503) 555-0134", .last) == ["0134"])
        #expect(write("000-12-3456", .first) == ["000"] && write("000-12-3456", .middle) == ["12"] && write("000-12-3456", .last) == ["3456"])
        #expect(write("+46 8 123 456 78", .first) == [], "A number that isn't written in these groups is left for you")
    }

    @Test func splitsADateInThreeBoxes() {
        let us = matches([field("Date of birth", name: "a", max: 2), field("Date of birth", name: "b", max: 2), field("Date of birth", name: "c", max: 4)])
        #expect(us.map { $0?.part } == [.month, .day, .year])
        let uk = matches([field("Date of birth (dd/mm/yyyy)", name: "a", max: 2), field("Date of birth", name: "b", max: 2), field("Date of birth", name: "c", max: 4)])
        #expect(uk.map { $0?.part } == [.day, .month, .year])
        let example = matches([field("Date of birth", name: "a", hint: "31", max: 2), field("Date of birth", name: "b", hint: "12", max: 2), field("Date of birth", name: "c", hint: "1990", max: 4)])
        #expect(example.map { $0?.part } == [.day, .month, .year])
        for label in ["Date of birth", "Date of birth (YYYY MM DD)"] {
            let yearFirst = matches([field(label, name: "a", max: 4), field(label, name: "b", max: 2), field(label, name: "c", max: 2)])
            #expect(yearFirst.map { $0?.part } == [.year, .month, .day])
        }
    }

    @Test func putsTheApartmentWhereTheFormHasRoomForIt() {
        let street = field("Street address"), city = field("City"), unit = field("Apt")
        #expect(matches([street, unit, city])[0] == FieldMatch(slot: "address.street", part: nil, source: .rule))
        #expect(matches([street, city])[0] == FieldMatch(slot: "address.full", part: .streetLine, source: .rule))
        // "Address" is the street when the city has a field of its own, else all of it.
        #expect(matches([field("Address"), unit, city])[0]?.slot == "address.street")
        #expect(matches([field("Address")])[0] == FieldMatch(slot: "address.full", part: nil, source: .rule))
        #expect(matches([field("Address", in: "Previous Residence"), field("Unit", in: "Previous Residence"), field("City", in: "Previous Residence")])[0]?.slot == "previousAddress.street")
        // A house number of its own, and the four digits after a ZIP code.
        #expect(matches([field("House number"), field("Street name"), city]).prefix(2).allSatisfy { $0 == nil })
        #expect(matches([field("ZIP", name: "zip1", max: 5), field("ZIP", name: "zip2", max: 4)])[1] == nil)

        func write(_ value: String, _ part: ValuePart?, _ field: FieldDescriptor) -> [String] { FormMatcher.candidates(for: value, kind: .text, part: part, field: field) }
        #expect(write("88 Pine Ave, Apt 12, Portland, OR 97205", .streetLine, street) == ["88 Pine Ave Apt 12"])
        #expect(write("412 Alder St, Seattle, WA 98101", .streetLine, street) == ["412 Alder St"])
        #expect(write("12", nil, field("Street Address (Line 2)")) == ["Apt 12"] && write("12", nil, field("Unit #")) == ["12"] && write("12", nil, field("", hint: "Apartment, suite, etc. (optional)")) == ["Apt 12"])
    }

    /// "City, state, ZIP" is the second line of an address, and "Address" beside it the first.
    @Test func writesAnAddressInTwoLines() {
        let street = field("Address"), rest = field("City or town, state, and ZIP code")
        #expect(matches([street, rest]) == [FieldMatch(slot: "address.full", part: .streetLine, source: .rule), FieldMatch(slot: "address.full", part: .cityLine, source: .rule)])
        func write(_ value: String) -> [String] { FormMatcher.candidates(for: value, kind: .text, part: .cityLine, field: rest) }
        #expect(write("88 Pine Ave, Apt 12, Portland, OR 97205") == ["Portland, OR 97205"] && write("412 Alder St, Seattle, WA 98101") == ["Seattle, WA 98101"] && write("88 Pine Ave").isEmpty)
    }

    /// A date or a country after a document's number is that document's.
    @Test func readsADocumentsFieldsInARow() {
        func slots(_ labels: [String], in section: String = "Travel") -> [String?] { matches(labels.map { field($0, in: section) }).map { $0?.slot } }
        #expect(slots(["Passport number", "Issue date", "Expiry date", "Issuing authority"]) == ["passport.number", "passport.issueDate", "passport.expiryDate", "passport.issuingCountry"])
        #expect(slots(["Driver's license number", "Expiration date", "Visa number", "Expires", "Card number", "Valid until"]) == ["licence.number", "licence.expiryDate", nil, nil, nil, nil])
        // A travel document is your passport, unless the form asks for that too.
        #expect(slots(["Number of travel document", "Date of issue", "Valid until", "Issued by"], in: "Travel document") == ["passport.number", "passport.issueDate", "passport.expiryDate", "passport.issuingCountry"])
        #expect(slots(["Passport number", "Country of issue", "Travel document number"], in: "Travel documents") == ["passport.number", "passport.issuingCountry", nil])
        #expect(slots(["Passport number", "Number", "Date"], in: "") == ["passport.number", nil, nil])
    }

    /// The site's name is above every field, so it says nothing about one of them.
    @Test func leavesOutThePagesOwnTitles() {
        let page = "Happy Pet Insurance"
        #expect(matches([field("First name", in: "About you — \(page)"), field("Phone", in: "Contact — \(page)"), field("Sex", in: "More — \(page)")]).map { $0?.slot } == ["you.givenName", "you.detail.phone", "you.sex"])
        #expect(matches([field("First name", in: "Details — Spouse"), field("Phone", in: "Contact — Spouse")]).map { $0?.slot } == ["family.spouse.givenName", nil], "Unless it says whose details they are")
    }

    @Test func readsAPassportsCountryOnlyWithoutAnAddress() {
        let passport = "Passport details"
        #expect(matches([field("Country", in: passport), field("Number", in: passport)]).map { $0?.slot } == ["passport.issuingCountry", "passport.number"])
        let renewal = matches([field("Street", in: "Passport renewal"), field("City", in: "Passport renewal"), field("Country", in: "Passport renewal")])
        #expect(renewal[1]?.slot == "address.city" && renewal[2]?.slot == "address.country")
    }

    @Test func fillsYourNameOnceAndAgainOnlyWhereItsYours() {
        let again = matches([
            field("First name", in: "Traveler details", id: "1"), field("Email", in: "Traveler details", id: "2"), field("Confirm email", in: "Traveler details", id: "3"),
            field("First name", in: "Who else is coming?", id: "4"), field("First name", in: "Billing address", id: "5"), field("First name", in: "Traveler details", id: "6"),
        ])
        #expect(again.map { $0 != nil } == [true, true, true, false, true, false])
    }

    @Test func remembersWhatYouChose() {
        let field = field("Code word")
        #expect(FormMatcher.matches([field], slots: Self.slots, memory: ["Code word": "you.familyName"])[field.id]?.source == .memory)
        let name = self.field("First name")
        #expect(FormMatcher.matches([name], slots: Self.slots, memory: ["First name": ""]).isEmpty)
        let address = self.field("Address")
        #expect(FormMatcher.matches([address], slots: Self.slots, memory: ["Address": ""]).isEmpty)
    }

    // MARK: Writing values

    @Test func writesDatesTheWayTheSiteAsks() {
        func date(_ label: String, hint: String? = nil, type: String = "text", max: Int? = nil) -> String? {
            FormMatcher.candidates(for: "1990-08-12", kind: .date, part: nil, field: field(label, type: type, hint: hint, max: max)).first
        }
        #expect(date("Date of birth") == "08/12/1990")
        #expect(date("Date of birth", hint: "DD-MM-YYYY") == "12-08-1990")
        #expect(date("Date of birth (Day/Month/Year)") == "12/08/1990")
        #expect(date("Date of birth (dd.mm.yyyy)") == "12.08.1990")
        #expect(date("Date (Format: DD-MMM-YYYY)") == "12-AUG-1990")
        #expect(date("Date of birth", hint: "yyyy-mm-dd") == "1990-08-12")
        #expect(date("Date of birth", hint: "D/M/YY") == "12/8/90")
        #expect(date("Moved in (MM/YYYY)") == "08/1990")
        #expect(date("Moved in", type: "month") == "1990-08")
        #expect(date("Date of birth", type: "date") == "1990-08-12")
        #expect(date("Date of birth", hint: "MMDDYYYY") == "08121990")
        #expect(date("Date of birth", max: 8) == "08121990")
        #expect(date("Doctor, M.D.") == "08/12/1990")
        // From an example. One that can be read both ways says nothing.
        #expect(date("Date of birth", hint: "31/12/1990") == "12/08/1990")
        #expect(date("Date of birth", hint: "e.g. 12/31/90") == "08/12/90")
        #expect(date("Date of birth", hint: "2000-01-01") == "1990-08-12")
        #expect(date("Date of birth (for example 1.2.1990)") == "12.08.1990")
        #expect(date("Date of birth", hint: "01/02/1990") == "08/12/1990")
        #expect(date("Date of birth, before 12/31/2008 (DD/MM/YYYY)") == "12/08/1990")
        #expect(date("1.2.3 Date of birth") == "08/12/1990")
        #expect(date("Date of birth", hint: "٣١/١٢/١٩٩٠") == "08/12/1990")
        #expect(FormMatcher.datePart(field("Date of birth (day, month, year)")) == nil)
        #expect(FormMatcher.datePart(field("Date of birth", name: "dob_day")) == .day)
    }

    @Test func findsAValueInTheSitesList() {
        func choose(_ value: String, _ options: [String], kind: FormValueKind = .text) -> String? {
            let field = field("x", options: options)
            return FormMatcher.shown(FormMatcher.candidates(for: value, kind: kind, part: nil, field: field), in: field)
        }
        #expect(choose("OR", ["", "Alabama", "Oregon"]) == "Oregon")
        #expect(choose("OR", ["", "AL - Alabama", "OR - Oregon"]) == "OR - Oregon")
        #expect(choose("VA", ["", "WV - West Virginia", "VA - Virginia"]) == "VA - Virginia")
        #expect(choose("Washington", ["", "WA", "WI"]) == "WA")
        #expect(choose("United States", ["", "United States Minor Outlying Islands", "United States of America"], kind: .country) == "United States of America")
        #expect(choose("CHN", ["", "Hong Kong SAR China", "China"], kind: .country) == "China")
        #expect(choose("CHINESE", ["", "Macao SAR China", "China, People's Republic of"], kind: .country) == "China, People's Republic of")
        #expect(choose("SWE", ["", "SWITZERLAND", "SWEDEN"], kind: .country) == "SWEDEN")
        #expect(choose("Austria", ["", "AUS", "AUT"], kind: .country) == "AUT")
        #expect(choose("South Korea", ["", "Korea, Democratic People's Republic of", "Korea, Republic of"], kind: .country) == "Korea, Republic of")
        #expect(choose("Türkiye", ["", "Turkey"], kind: .country) == "Turkey")
        #expect(choose("F", ["", "Male", "Female"], kind: .sex) == "Female")
        #expect(choose("Married", ["", "MARRIED", "COMMON LAW MARRIAGE"]) == "MARRIED")
        #expect(choose("12", ["", "Unit 12", "12 (rear)"]) == "12 (rear)")
    }

    /// Choices that differ in a sign or a small word say the opposite.
    @Test func neverPicksTheOppositeChoice() {
        func choose(_ value: String, _ options: [String]) -> String? { FormMatcher.shown([value], in: field("x", options: [""] + options)) }
        let types = ["A+", "A-", "B+", "B-", "AB+", "AB-", "O+", "O-"], named = ["A Positive", "A Negative", "B Positive", "B Negative", "AB Positive", "AB Negative", "O Positive", "O Negative"]
        for (type, name) in zip(types, named) { #expect(choose(type, types) == type && choose(type, named) == name && choose(name, types) == type) }
        #expect(choose("O Rh-", ["O Rh+", "O Rh-"]) == "O Rh-" && choose("O-", ["O+ve", "O-ve"]) == "O-ve" && choose("B −", ["B +", "B −"]) == "B −")
        #expect(choose("Married", ["Never married", "Currently married"]) == "Currently married" && choose("Married", ["Never married", "Formerly married"]) == "Married")
        #expect(choose("Hispanic or Latino", ["Not Hispanic or Latino", "Yes, Hispanic or Latino"]) == "Yes, Hispanic or Latino")
        #expect(choose("Not Hispanic or Latino", ["Yes, Hispanic or Latino", "I am not Hispanic or Latino"]) == "I am not Hispanic or Latino")
    }

    @Test func fitsAValueToItsBox() {
        func write(_ value: String, kind: FormValueKind = .text, _ field: FieldDescriptor) -> String? { FormMatcher.candidates(for: value, kind: kind, part: nil, field: field).first }
        #expect(write("(503) 555-0134", field("Phone", max: 10)) == "5035550134")
        #expect(write("+1 (503) 555-0134", field("Phone", max: 10)) == "5035550134")
        #expect(write("(503) 555-0134", field("Phone", type: "number")) == "5035550134")
        #expect(write("(503) 555-0134", field("Phone")) == "(503) 555-0134")
        #expect(write("000-12-3456", field("SSN", max: 9)) == "000123456")
        #expect(write("ANNA MARIA", field("First name and middle initial")) == "ANNA M" && write("ANNA", field("First name and middle initial")) == "ANNA" && write("ANNA MARIA", field("First and middle names")) == "ANNA MARIA")
        #expect(write("MARIA", field("Middle initial")) == "M" && write("MARIA", field("M.I.", max: 1)) == "M" && write("MARIA", field("Middle name")) == "MARIA")
        #expect(write("Oregon", field("State", max: 2)) == "OR" && write("OR", field("State")) == "OR")
        #expect(write("CHN", kind: .country, field("Nationality")) == "China" && write("CHINESE", kind: .country, field("Nationality")) == "CHINESE")
        #expect(write("Sweden", kind: .country, field("Country", max: 3)) == "SWE" && write("Sweden", kind: .country, field("Country", max: 2)) == "SE")
    }

    /// Each country's codes and names lead back to it, and no two share one.
    @Test func namesEveryCountryOnce() {
        for (value, name) in [("USA", "United States"), ("U.S.A.", "United States"), ("AMERICAN", "United States"), ("gb", "United Kingdom"), ("BRITISH CITIZEN", "United Kingdom"), ("Cote d'Ivoire", "Côte d'Ivoire"), ("VIETNAMESE", "Vietnam")] {
            #expect(Countries.names(for: value)?.first == name)
        }
        #expect(Countries.names(for: "UTOPIA") == nil)
        #expect(FormMatcher.candidates(for: "UTOPIA", kind: .country, part: nil, field: field("Country")) == ["UTOPIA", "Utopia"])
    }

    // MARK: Rows

    /// Rows are counted whichever of an address's fields the page has.
    @Test func countsTheRowsLeftOver() {
        let entries = (0..<3).flatMap { row in ["street", "unit", "city", "full"].map { FormEntry(slot: "previousAddress.\($0)", row: row, label: $0, group: "", kind: .text, isSensitive: false, sealed: Data()) } }
        let fields = [field("Address", in: "Previous addresses", id: "1"), field("City", in: "Previous addresses", id: "2")]
        let catalog = FormCatalog(entries: entries)
        let assignment = FormMatcher.assign(fields, matches: FormMatcher.matches(fields, slots: Set(entries.map(\.slot))), catalog: catalog)
        #expect(assignment.entries == ["1": "previousAddress.full#0", "2": "previousAddress.city#0"])
        #expect(assignment.remaining == ["Previous addresses": 2])
    }
}
