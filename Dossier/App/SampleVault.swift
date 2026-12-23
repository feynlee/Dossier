#if DEBUG
import SwiftData
import SwiftUI
import UIKit

/// A vault of made-up documents for UI tests: launched with `-SampleVault`, Dossier starts with these and
/// nothing else. Debug builds only.
///
/// They have a database of their own (see `VaultStore`), so the documents you added to this iPhone stay.
enum SampleVault {
    nonisolated static let launchArgument = "-SampleVault"

    nonisolated static var isRequested: Bool { has(launchArgument) || isLarge }

    /// `-SampleVaultLarge`: about 150 documents in place of five, to measure the speed with.
    nonisolated static var isLarge: Bool { has("-SampleVaultLarge") }

    nonisolated private static func has(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// With `-SampleVaultStale` too, the samples count as read with older instructions, so Dossier reads them
    /// all again on launch, as it does after an update changes how documents are read.
    static var isStale: Bool { has("-SampleVaultStale") }

    struct Sample {
        var file: String
        var kind: DocumentKind
        var title: String
        var placement: LibraryPlacement
        var facts: [(FactKey, String)]
        /// What the document records: section, label, value.
        var contents: [(String, String, String)] = []
        /// Trips on an I-94 record.
        var trips: [(date: String, isArrival: Bool, port: String)] = []
    }

    private static let samples: [Sample] = [
        Sample(
            file: "Passport scan.pdf", kind: .passport, title: "Passport",
            placement: LibraryPlacement(person: "Li", category: "Identity", folder: "Passports", name: "Li · Passport · 2019-03-14 to 2029-03-14"),
            facts: [(.givenNames, "LI"), (.surname, "SAMPLE"), (.issueDate, "2019-03-14"), (.expiryDate, "2029-03-14")]
        ),
        Sample(
            file: "EAD 2022.pdf", kind: .employmentAuthorization, title: "EAD card",
            placement: LibraryPlacement(person: "Mei", category: "Immigration", folder: "EAD cards", name: "Mei · EAD card C09 · 2022-05-01 to 2024-04-30"),
            facts: [(.givenNames, "MEI"), (.surname, "SAMPLE"), (.validFrom, "2022-05-01"), (.validUntil, "2024-04-30")]
        ),
        Sample(
            file: "EAD 2024.pdf", kind: .employmentAuthorization, title: "EAD card",
            placement: LibraryPlacement(person: "Mei", category: "Immigration", folder: "EAD cards", name: "Mei · EAD card C09 · 2024-05-01 to 2026-04-30"),
            facts: [(.givenNames, "MEI"), (.surname, "SAMPLE"), (.validFrom, "2024-05-01"), (.validUntil, "2026-04-30")]
        ),
        Sample(
            file: "Lease 2023.pdf", kind: .lease, title: "Lease for 88 Pine Ave",
            placement: LibraryPlacement(person: LibraryPlacement.household, category: "Home", folder: "Leases", name: "Household · Lease 88 Pine Ave · 2023-06-01 to 2024-05-31"),
            facts: [(.leaseStartDate, "2023-06-01"), (.leaseEndDate, "2024-05-31")]
        ),
        Sample(
            file: "Medical exam.pdf", kind: .other, title: "Report of medical examination",
            placement: LibraryPlacement(person: "Li", category: "Health", folder: "Medical exams", name: "Li · Medical exam I-693 · 2024-02-10"),
            facts: [(.givenNames, "LI"), (.issueDate, "2024-02-10")],
            contents: [
                ("Tuberculosis", "IGRA result", "Negative"),
                ("Chest X-ray", "Result", "Normal"),
                ("Vaccinations", "MMR · dose 1", "2019-04-02 · Lot MM55"),
                ("Vaccinations", "MMR · dose 2", "2019-05-07 · Lot MM61"),
            ]
        ),
    ]

    /// Replaces everything in the vault with the samples.
    static func load(into container: ModelContainer) {
        setKeyDocumentsAside()
        // The large vault stays from one start to the next, so that a start that is measured doesn't make it.
        let made = isLarge ? "large 1 \(URL.documentsDirectory.path)" : nil
        if let made, UserDefaults.standard.string(forKey: madeKey) == made { return }
        // Each value is sealed with the key, and reading the key from the Keychain takes longer than that.
        VaultKeys.shared.keepingStandardKey { make(isLarge ? large() : samples, in: ModelContext(container)) }
        UserDefaults.standard.set(true, forKey: "hasOnboarded")
        UserDefaults.standard.set(made, forKey: madeKey)
    }

    private static let madeKey = "sampleVaultMade"
    private static let keyDocumentsAside = "keyDocumentsBeforeSamples"

    /// Each run starts with the sample's own Key documents: none pinned, taken out or reordered. Yours come back
    /// with the next start without samples.
    private static func setKeyDocumentsAside() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: keyDocumentsAside) == nil {
            defaults.set(defaults.string(forKey: KeyDocuments.storageKey) ?? "", forKey: keyDocumentsAside)
        }
        defaults.removeObject(forKey: KeyDocuments.storageKey)
    }

    /// A start without samples.
    static func putKeyDocumentsBack() {
        let defaults = UserDefaults.standard
        guard let yours = defaults.string(forKey: keyDocumentsAside) else { return }
        defaults.set(yours, forKey: KeyDocuments.storageKey)
        defaults.removeObject(forKey: keyDocumentsAside)
    }

    private static func make(_ samples: [Sample], in context: ModelContext) {
        ImportCoordinator.deleteAllRecords(context: context)
        let folder = URL.documentsDirectory.appending(path: "Samples", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for (index, sample) in samples.enumerated() {
            let url = folder.appending(path: sample.file)
            let pdf = page(for: sample)
            try? pdf.write(to: url)
            let document = SourceDocument(
                contentHash: FileAccess.contentHash(pdf), fileName: sample.file, kind: sample.kind, title: sample.title,
                engine: .privateCloudCompute, pageCount: 1
            )
            document.bookmark = try? FileAccess.bookmark(for: url)
            document.ingestedAt = .now.addingTimeInterval(Double(-index * 60))
            document.placement = sample.placement
            document.placementIsYours = true
            document.readVersion = isStale ? 0 : DocumentExtractor.readingVersion
            context.insert(document)
            for (key, value) in sample.facts {
                guard let sealed = try? Sealer.shared.seal(value, sensitive: key.isSensitive) else { continue }
                let hint = key.isSensitive ? try? Sealer.shared.seal(Verifier.hint(value), sensitive: false) : nil
                let fact = Fact(key: key, sealedValue: sealed, sealedHint: hint, status: .verified, check: .pageText, page: 1)
                if key.isDate, key != .dateOfBirth { fact.plainDate = SimpleDate(iso: value)?.date }
                if let profileKey = ProfileKey.allCases.first(where: { $0.factKey == key }), profileKey.isSensitive {
                    fact.fingerprint = try? Sealer.shared.fingerprint(Reconciler.normalize(value, for: profileKey))
                }
                fact.document = document
                context.insert(fact)
            }
            for (position, (section, label, value)) in sample.contents.enumerated() {
                guard let sealed = try? Sealer.shared.seal(value, sensitive: false) else { continue }
                let fact = Fact(key: .detail, sealedValue: sealed, sealedHint: nil, status: .verified, check: .pageText, page: 1)
                fact.label = label
                fact.section = section
                fact.position = position
                fact.document = document
                context.insert(fact)
            }
            for trip in sample.trips {
                guard let date = try? Sealer.shared.seal(trip.date, sensitive: false),
                      let port = try? Sealer.shared.seal(trip.port, sensitive: false) else { continue }
                let event = TravelEvent(sealedDate: date, isArrival: trip.isArrival, sealedPort: port)
                event.document = document
                context.insert(event)
            }
        }
        try? context.save()
    }

    /// A one-page PDF that says what it is, in the shape of such a document: a card, or a letter.
    private static func page(for sample: Sample) -> Data {
        let isCard = sample.kind.likelyAspect > 1, margin: CGFloat = isCard ? 24 : 64
        let size = isCard ? CGSize(width: 486, height: (486 / sample.kind.likelyAspect).rounded()) : CGSize(width: 612, height: 792)
        let color = UIColor(CategoryStyle.of(sample.placement.category).flap)
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            context.beginPage()
            func write(_ text: String, at y: CGFloat, _ font: UIFont, _ color: UIColor = .black) {
                (text as NSString).draw(
                    in: CGRect(x: margin, y: y, width: size.width - 2 * margin, height: 200), withAttributes: [.font: font, .foregroundColor: color]
                )
            }
            func fill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: UIColor) {
                color.setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: 3).fill()
            }
            let lines = UIColor(white: 0.86, alpha: 1)
            if isCard {
                fill(0, 0, size.width, 62, color)
                write(sample.title, at: 18, .boldSystemFont(ofSize: 22), .white)
                fill(margin, 84, 110, 138, UIColor(white: 0.8, alpha: 1))
                for (row, width) in [190, 260, 220, 280, 150].enumerated() { fill(margin + 130, 92 + CGFloat(row) * 27, CGFloat(width), 11, lines) }
            } else {
                fill(margin, 60, 44, 44, color)
                write(sample.title, at: 124, .boldSystemFont(ofSize: 28))
                write(sample.placement.name, at: 170, .systemFont(ofSize: 14), UIColor(white: 0.35, alpha: 1))
                for row in 0..<16 { fill(margin, 230 + CGFloat(row) * 26, CGFloat(row % 5 == 4 ? 250 : 484 - row % 3 * 30), 9, lines) }
            }
            write("Sample document for testing. Not a real record.", at: size.height - (isCard ? 30 : 60), .systemFont(ofSize: 12), .gray)
        }
    }
}
#endif
