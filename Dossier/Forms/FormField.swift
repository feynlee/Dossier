import Foundation

/// One fillable text field in a PDF form.
nonisolated struct FormFieldInfo: Identifiable, Hashable, Sendable {
    var id: String { name }
    /// The PDF field name, such as `form1[0].#subform[0].Pt2Line1a_FamilyName[0]`.
    var name: String
    /// The field's tooltip (`/TU`), which on USCIS forms is the printed question.
    var tooltip: String?
    var page: Int

    /// The field as the matcher sees it. The tooltip is the label when there is one.
    var descriptor: FieldDescriptor {
        let last = name.components(separatedBy: ".").last ?? name
        return FieldDescriptor(id: name, memoryKey: name, label: displayName, name: last.replacingOccurrences(of: "[0]", with: ""))
    }

    /// The field as readable words: "pt2 line1a family name" plus the tooltip.
    var searchText: String {
        FormFieldMatcher.words(name.components(separatedBy: ".").last ?? name) + " " + FormFieldMatcher.words(tooltip ?? "")
    }

    /// A short, human label for the mapping list.
    var displayName: String {
        if let tooltip, !tooltip.isEmpty { return tooltip }
        let last = name.components(separatedBy: ".").last ?? name
        return FormFieldMatcher.words(last.replacingOccurrences(of: "[0]", with: "")).capitalized
    }
}

/// Turns field names into words.
nonisolated enum FormFieldMatcher {
    /// "Pt2Line1a_FamilyName" → "pt2 line1a family name", "ddlDOBYear" → "ddl dob year".
    static func words(_ value: String) -> String {
        var result = ""
        var previous: Character?
        let characters = Array(value)
        for (index, character) in characters.enumerated() {
            if let previous, character.isUppercase {
                let startsWord = index + 2 < characters.count && characters[index + 1].isLowercase && characters[index + 2].isLowercase
                if previous.isLowercase || (startsWord && (previous.isUppercase || previous.isNumber)) { result.append(" ") }
            }
            if character == "-" { result.append(" "); previous = character; continue }
            result.append(character.isLetter || character.isNumber ? character : " ")
            previous = character
        }
        return result.lowercased().split(separator: " ").joined(separator: " ")
    }
}

/// Splits "412 Alder St, Apt 3B, Seattle, WA 98101" into the parts forms ask for.
nonisolated struct AddressParts: Equatable, Sendable {
    var street: String
    var unit: String?
    var city: String?
    var state: String?
    var postalCode: String?
    /// The country at the end of the address. The United States when there's only a ZIP code.
    var country: String?

    init(street: String, unit: String? = nil, city: String? = nil, state: String? = nil, postalCode: String? = nil, country: String? = nil) {
        self.street = street
        self.unit = unit
        self.city = city
        self.state = state
        self.postalCode = postalCode
        self.country = country ?? (postalCode == nil ? nil : "United States")
    }

    init(_ address: String) {
        var parts = address.split { $0 == "," || $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        street = parts.isEmpty ? address : parts.removeFirst()

        if let unitIndex = parts.firstIndex(where: { AddressParts.isUnit($0) }) {
            unit = AddressParts.unitNumber(parts.remove(at: unitIndex))
        } else if let range = street.range(of: #"\s(\#(Self.unitWord)|#)\.?\s*\S+$"#, options: [.regularExpression, .caseInsensitive]) {
            unit = AddressParts.unitNumber(String(street[range]).trimmingCharacters(in: .whitespaces))
            street = String(street[..<range.lowerBound])
        }
        // "GA" and "Georgia" at the end of an address are the state.
        if let last = parts.last, USStates.state(last) == nil, let names = Countries.names(for: last) {
            country = names[0]
            parts.removeLast()
        }
        var words = parts.popLast()?.split(separator: " ").map(String.init) ?? []
        if let zip = words.last, zip.count >= 5, zip.prefix(5).allSatisfy(\.isNumber) {
            postalCode = String(zip.prefix(5))
            if country == nil { country = "United States" }
            words.removeLast()
            // "Seattle, WA, 98101"
            if words.isEmpty { words = parts.popLast()?.split(separator: " ").map(String.init) ?? [] }
        }
        // "WA", "Seattle WA", "New York" or "District of Columbia". Without a ZIP code, "Washington" alone is the city.
        let count = [3, 2, 1].first { count in
            guard words.count >= count, let found = USStates.state(words.suffix(count).joined(separator: " ")) else { return false }
            return postalCode != nil || (words.count == count && !parts.isEmpty) || words.last == found.code
        }
        if let count {
            let printed = words.suffix(count).joined(separator: " ")
            state = printed.count == 2 ? printed : USStates.state(printed)?.code
            words.removeLast(count)
        } else if postalCode != nil, !parts.isEmpty, !words.isEmpty {
            // A state of another country.
            state = words.joined(separator: " ")
            words = []
        }
        city = words.isEmpty ? parts.last : words.joined(separator: " ")
    }

    /// "88 Pine Ave, Apt 12, Portland, OR 97205" as you'd write it in two lines: "88 Pine Ave Apt 12" and
    /// "Portland, OR 97205".
    static func lines(_ address: String) -> (street: String, city: String) {
        let parts = address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let count = parts.count > 1 && isUnit(parts[1]) ? 2 : 1
        return (parts.prefix(count).joined(separator: " "), parts.dropFirst(count).joined(separator: ", "))
    }

    /// "Apt 3B" and "Ste.200", but not the cities Aptos and Sterling.
    private static let unitWord = "(apartment|apt|unit|suite|ste)(?![a-z])"

    private static func isUnit(_ part: String) -> Bool {
        part.range(of: #"^(\#(unitWord)|#)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// "Apt 3B" → "3B": the form has its own Apt/Ste/Flr checkbox.
    private static func unitNumber(_ part: String) -> String {
        part.replacingOccurrences(of: #"^(\#(unitWord)|#)\.?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
    }
}

/// Values that a document prints in two scripts, such as "女/F", "中国/CHINESE" and "四川/SICHUAN" on a Chinese passport.
nonisolated enum TwoScripts {
    /// The part in Latin letters, which forms and other documents have. A value in one script stays as it is.
    static func latin(_ value: String) -> String {
        guard value.contains(where: isOther), value.contains(where: isLatin) else { return value }
        return value.split(whereSeparator: isOther)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/|,;·-–()（）[]").union(.whitespacesAndNewlines)) }
            .filter { $0.contains(where: isLatin) }
            .joined(separator: " ")
    }

    /// "F" for "F", "Female", "女/F" and "女", and "M" in the same way. Else its first letter, such as "X".
    static func sex(_ value: String) -> String? {
        latin(value).uppercased().first(where: \.isLetter).map { ["女": "F", "男": "M"][$0] ?? String($0) }
    }

    private static func isLatin(_ character: Character) -> Bool {
        guard character.isLetter, let code = character.unicodeScalars.first?.value else { return false }
        return code < 0x250 || (0x1E00..<0x1F00).contains(code)
    }

    private static func isOther(_ character: Character) -> Bool { character.isLetter && !isLatin(character) }
}

/// Countries as sites and documents write them: by name, by nationality, and by two- or three-letter code. A
/// passport says "CHN" or "CHINESE" where a form's list says "China".
nonisolated enum Countries {
    /// The country a value names, or nil: every way to write it, its usual name first and its codes last.
    static func names(for value: String) -> [String]? {
        (index[key(value)] ?? index[key(TwoScripts.latin(value))]).map { rows[$0] }
    }

    /// "United States", "UNITED STATES" and "united-states" are the same.
    private static func key(_ value: String) -> String {
        String(value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static let rows: [[String]] = table.split(whereSeparator: { $0 == "|" || $0 == "\n" }).map { row in
        let parts = row.split(separator: "/").map(String.init)
        return Array(parts.dropFirst(2)) + [parts[1], parts[0]]
    }

    private static let index: [String: Int] = {
        var index: [String: Int] = [:]
        for (row, names) in rows.enumerated() {
            for name in names where index[key(name)] == nil { index[key(name)] = row }
        }
        return index
    }()

    /// ISO 3166 codes, name, nationality, then other names.
    private static let table = """
        AF/AFG/Afghanistan/Afghan|AL/ALB/Albania/Albanian|DZ/DZA/Algeria/Algerian|AD/AND/Andorra/Andorran|AO/AGO/Angola/Angolan|
        AG/ATG/Antigua and Barbuda/Antiguan|AR/ARG/Argentina/Argentine/Argentinian|AM/ARM/Armenia/Armenian|AU/AUS/Australia/Australian|
        AT/AUT/Austria/Austrian|AZ/AZE/Azerbaijan/Azerbaijani|BS/BHS/Bahamas/Bahamian/The Bahamas/Bahamas, The|BH/BHR/Bahrain/Bahraini|
        BD/BGD/Bangladesh/Bangladeshi|BB/BRB/Barbados/Barbadian|BY/BLR/Belarus/Belarusian|BE/BEL/Belgium/Belgian|BZ/BLZ/Belize/Belizean|
        BJ/BEN/Benin/Beninese|BM/BMU/Bermuda/Bermudian|BT/BTN/Bhutan/Bhutanese|BO/BOL/Bolivia/Bolivian/Bolivia, Plurinational State of|
        BA/BIH/Bosnia and Herzegovina/Bosnian|BW/BWA/Botswana/Motswana|BR/BRA/Brazil/Brazilian|BN/BRN/Brunei/Bruneian/Brunei Darussalam|
        BG/BGR/Bulgaria/Bulgarian|BF/BFA/Burkina Faso/Burkinabe|BI/BDI/Burundi/Burundian|KH/KHM/Cambodia/Cambodian|CM/CMR/Cameroon/Cameroonian|
        CA/CAN/Canada/Canadian|CV/CPV/Cabo Verde/Cape Verdean/Cape Verde|CF/CAF/Central African Republic/Central African|TD/TCD/Chad/Chadian|
        CL/CHL/Chile/Chilean|CN/CHN/China/Chinese/People's Republic of China/China, People's Republic of/China mainland/Mainland China|
        CO/COL/Colombia/Colombian|KM/COM/Comoros/Comorian|CG/COG/Republic of the Congo/Congolese/Congo/Congo, Republic of the/Congo (Brazzaville)|
        CD/COD/Democratic Republic of the Congo/Congolese (DRC)/Congo, Democratic Republic of the/Congo, The Democratic Republic of the/Congo (Kinshasa)|
        CR/CRI/Costa Rica/Costa Rican|CI/CIV/Côte d'Ivoire/Ivorian/Ivory Coast/Cote d'Ivoire|HR/HRV/Croatia/Croatian|CU/CUB/Cuba/Cuban|
        CY/CYP/Cyprus/Cypriot|CZ/CZE/Czechia/Czech/Czech Republic|DK/DNK/Denmark/Danish|DJ/DJI/Djibouti/Djiboutian|DM/DMA/Dominica/Dominican (Dominica)|
        DO/DOM/Dominican Republic/Dominican|EC/ECU/Ecuador/Ecuadorian|EG/EGY/Egypt/Egyptian|SV/SLV/El Salvador/Salvadoran|
        GQ/GNQ/Equatorial Guinea/Equatorial Guinean|ER/ERI/Eritrea/Eritrean|EE/EST/Estonia/Estonian|SZ/SWZ/Eswatini/Swazi/Swaziland|
        ET/ETH/Ethiopia/Ethiopian|FJ/FJI/Fiji/Fijian|FI/FIN/Finland/Finnish|FR/FRA/France/French|GA/GAB/Gabon/Gabonese|
        GM/GMB/Gambia/Gambian/The Gambia/Gambia, The|GE/GEO/Georgia/Georgian|DE/DEU/Germany/German|GH/GHA/Ghana/Ghanaian|GR/GRC/Greece/Greek|
        GD/GRD/Grenada/Grenadian|GT/GTM/Guatemala/Guatemalan|GN/GIN/Guinea/Guinean|GW/GNB/Guinea-Bissau/Bissau-Guinean|GY/GUY/Guyana/Guyanese|
        HT/HTI/Haiti/Haitian|HN/HND/Honduras/Honduran|HK/HKG/Hong Kong/Hongkonger/Hong Kong SAR/Hong Kong SAR China|HU/HUN/Hungary/Hungarian|
        IS/ISL/Iceland/Icelandic|IN/IND/India/Indian|ID/IDN/Indonesia/Indonesian|IR/IRN/Iran/Iranian/Iran, Islamic Republic of|IQ/IRQ/Iraq/Iraqi|
        IE/IRL/Ireland/Irish|IL/ISR/Israel/Israeli|IT/ITA/Italy/Italian|JM/JAM/Jamaica/Jamaican|JP/JPN/Japan/Japanese|JO/JOR/Jordan/Jordanian|
        KZ/KAZ/Kazakhstan/Kazakhstani|KE/KEN/Kenya/Kenyan|KI/KIR/Kiribati/I-Kiribati|
        KP/PRK/North Korea/North Korean/Korea, North/Korea, Democratic People's Republic of|
        KR/KOR/South Korea/South Korean/Korea, South/Korea, Republic of/Republic of Korea/Korean|KW/KWT/Kuwait/Kuwaiti|KG/KGZ/Kyrgyzstan/Kyrgyz|
        LA/LAO/Laos/Laotian/Lao People's Democratic Republic|LV/LVA/Latvia/Latvian|LB/LBN/Lebanon/Lebanese|LS/LSO/Lesotho/Basotho|LR/LBR/Liberia/Liberian|
        LY/LBY/Libya/Libyan|LI/LIE/Liechtenstein/Liechtensteiner|LT/LTU/Lithuania/Lithuanian|LU/LUX/Luxembourg/Luxembourger|
        MO/MAC/Macao/Macanese/Macau/Macao SAR/Macao SAR China|MG/MDG/Madagascar/Malagasy|MW/MWI/Malawi/Malawian|MY/MYS/Malaysia/Malaysian|
        MV/MDV/Maldives/Maldivian|ML/MLI/Mali/Malian|MT/MLT/Malta/Maltese|MH/MHL/Marshall Islands/Marshallese|MR/MRT/Mauritania/Mauritanian|
        MU/MUS/Mauritius/Mauritian|MX/MEX/Mexico/Mexican|FM/FSM/Micronesia/Micronesian/Micronesia, Federated States of|
        MD/MDA/Moldova/Moldovan/Moldova, Republic of|MC/MCO/Monaco/Monacan|MN/MNG/Mongolia/Mongolian|ME/MNE/Montenegro/Montenegrin|
        MA/MAR/Morocco/Moroccan|MZ/MOZ/Mozambique/Mozambican|MM/MMR/Myanmar/Burmese/Burma/Myanmar (Burma)|NA/NAM/Namibia/Namibian|NR/NRU/Nauru/Nauruan|
        NP/NPL/Nepal/Nepali/Nepalese|NL/NLD/Netherlands/Dutch/The Netherlands/Holland|NZ/NZL/New Zealand/New Zealander|NI/NIC/Nicaragua/Nicaraguan|
        NE/NER/Niger/Nigerien|NG/NGA/Nigeria/Nigerian|MK/MKD/North Macedonia/Macedonian/Macedonia|NO/NOR/Norway/Norwegian|OM/OMN/Oman/Omani|
        PK/PAK/Pakistan/Pakistani|PW/PLW/Palau/Palauan|PS/PSE/Palestine/Palestinian/Palestinian Territories/Palestine, State of|PA/PAN/Panama/Panamanian|
        PG/PNG/Papua New Guinea/Papua New Guinean|PY/PRY/Paraguay/Paraguayan|PE/PER/Peru/Peruvian|PH/PHL/Philippines/Filipino/Filipina|
        PL/POL/Poland/Polish|PT/PRT/Portugal/Portuguese|PR/PRI/Puerto Rico/Puerto Rican|QA/QAT/Qatar/Qatari|RO/ROU/Romania/Romanian|
        RU/RUS/Russia/Russian/Russian Federation|RW/RWA/Rwanda/Rwandan|KN/KNA/Saint Kitts and Nevis/Kittitian/St. Kitts and Nevis|
        LC/LCA/Saint Lucia/Saint Lucian/St. Lucia|VC/VCT/Saint Vincent and the Grenadines/Vincentian/St. Vincent and the Grenadines|WS/WSM/Samoa/Samoan|
        SM/SMR/San Marino/Sammarinese|ST/STP/Sao Tome and Principe/Sao Tomean|SA/SAU/Saudi Arabia/Saudi/Saudi Arabian|SN/SEN/Senegal/Senegalese|
        RS/SRB/Serbia/Serbian|SC/SYC/Seychelles/Seychellois|SL/SLE/Sierra Leone/Sierra Leonean|SG/SGP/Singapore/Singaporean|
        SK/SVK/Slovakia/Slovak/Slovak Republic|SI/SVN/Slovenia/Slovenian|SB/SLB/Solomon Islands/Solomon Islander|SO/SOM/Somalia/Somali|
        ZA/ZAF/South Africa/South African|SS/SSD/South Sudan/South Sudanese|ES/ESP/Spain/Spanish|LK/LKA/Sri Lanka/Sri Lankan|SD/SDN/Sudan/Sudanese|
        SR/SUR/Suriname/Surinamese|SE/SWE/Sweden/Swedish|CH/CHE/Switzerland/Swiss|SY/SYR/Syria/Syrian/Syrian Arab Republic|
        TW/TWN/Taiwan/Taiwanese/Taiwan, Province of China|TJ/TJK/Tajikistan/Tajik|TZ/TZA/Tanzania/Tanzanian/Tanzania, United Republic of|
        TH/THA/Thailand/Thai|TL/TLS/Timor-Leste/Timorese/East Timor|TG/TGO/Togo/Togolese|TO/TON/Tonga/Tongan|TT/TTO/Trinidad and Tobago/Trinidadian|
        TN/TUN/Tunisia/Tunisian|TR/TUR/Türkiye/Turkish/Turkey|TM/TKM/Turkmenistan/Turkmen|TV/TUV/Tuvalu/Tuvaluan|UG/UGA/Uganda/Ugandan|
        UA/UKR/Ukraine/Ukrainian|AE/ARE/United Arab Emirates/Emirati/UAE|
        GB/GBR/United Kingdom/British/British citizen/Great Britain/UK/United Kingdom of Great Britain and Northern Ireland|
        US/USA/United States/American/United States of America/U.S.A./U.S. citizen|UY/URY/Uruguay/Uruguayan|UZ/UZB/Uzbekistan/Uzbekistani/Uzbek|
        VU/VUT/Vanuatu/Ni-Vanuatu|VA/VAT/Vatican City/Vatican/Holy See|VE/VEN/Venezuela/Venezuelan/Venezuela, Bolivarian Republic of|
        VN/VNM/Vietnam/Vietnamese/Viet Nam|YE/YEM/Yemen/Yemeni|ZM/ZMB/Zambia/Zambian|ZW/ZWE/Zimbabwe/Zimbabwean
        """
}

/// The states of the US by code and name: an address says "OR" where a form's list says "Oregon".
nonisolated enum USStates {
    /// "OR" or "Oregon" → ("OR", "Oregon"). Nil when it isn't a state.
    static func state(_ value: String) -> (code: String, name: String)? {
        let value = value.trimmingCharacters(in: .whitespaces)
        return all.first { $0.code.caseInsensitiveCompare(value) == .orderedSame || $0.name.caseInsensitiveCompare(value) == .orderedSame }
    }

    private static let all: [(code: String, name: String)] = """
        AL Alabama|AK Alaska|AZ Arizona|AR Arkansas|CA California|CO Colorado|CT Connecticut|DE Delaware|DC District of Columbia|FL Florida|
        GA Georgia|HI Hawaii|ID Idaho|IL Illinois|IN Indiana|IA Iowa|KS Kansas|KY Kentucky|LA Louisiana|ME Maine|MD Maryland|MA Massachusetts|
        MI Michigan|MN Minnesota|MS Mississippi|MO Missouri|MT Montana|NE Nebraska|NV Nevada|NH New Hampshire|NJ New Jersey|NM New Mexico|
        NY New York|NC North Carolina|ND North Dakota|OH Ohio|OK Oklahoma|OR Oregon|PA Pennsylvania|RI Rhode Island|SC South Carolina|
        SD South Dakota|TN Tennessee|TX Texas|UT Utah|VT Vermont|VA Virginia|WA Washington|WV West Virginia|WI Wisconsin|WY Wyoming|
        AS American Samoa|GU Guam|MP Northern Mariana Islands|PR Puerto Rico|VI Virgin Islands
        """
        .split(whereSeparator: { $0 == "|" || $0 == "\n" })
        .map { (String($0.prefix(2)), String($0.dropFirst(3))) }
}
