import AppIntents
import SwiftData
import SwiftUI

// Siri and Shortcuts. Every intent needs the device unlocked, speaks only the last four characters of a
// number, and never shows a full number: that stays behind Face ID in the app.

/// A document by the name `DocumentNaming` gives it: "Passport" is yours, "Mei’s passport" is Mei's.
struct DocumentEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Document"
    static let defaultQuery = DocumentQuery()

    var id: String { name.id }
    var name: NamedDocument
    var kind: DocumentKind

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name.title)", subtitle: name.detail.map { "\($0)" as LocalizedStringResource },
            image: .init(systemName: kind.symbol), synonyms: name.synonyms.map { "\($0)" as LocalizedStringResource }
        )
    }
}

struct DocumentQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [DocumentEntity] {
        try VaultIntentData.entities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [DocumentEntity] {
        let entities = try VaultIntentData.entities()
        return DocumentNaming.matching(string, in: entities.map(\.name)).compactMap { name in entities.first { $0.id == name.id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [DocumentEntity] {
        Array(try VaultIntentData.entities().filter { $0.kind != .addedByYou && $0.kind != .lease }.prefix(SiriPhrases.documents))
    }
}

enum VaultIntentData {
    static func documents() throws -> [SourceDocument] {
        try VaultStore.container.mainContext.fetch(FetchDescriptor<SourceDocument>(sortBy: [SortDescriptor(\.ingestedAt, order: .reverse)]))
    }

    /// The documents that were read, with what Siri calls them, the ones you're most likely to mean first.
    static func entities() throws -> [DocumentEntity] {
        let documents = try documents().filter { !$0.isGone && $0.state != .awaitingDecision && ($0.isReady || !$0.facts.isEmpty) }
        // Siri asks while Dossier isn't on screen, so the vault key stays in memory only for this read.
        let sources = VaultKeys.shared.keepingStandardKey { VaultFacts.reuse(for: documents) { namingSources(documents) } }
        let kinds = Dictionary(sources.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        return DocumentNaming.names(sources, owner: LibraryGroups.owner(documents.compactMap(\.placement)))
            .map { DocumentEntity(name: $0, kind: kinds[$0.id] ?? .other) }
    }

    static func namingSources(_ documents: [SourceDocument], today: SimpleDate = .today) -> [DocumentNaming.Source] {
        let statuses = DocumentLifecycle.statuses(documents.map(\.lifecycleEntry), today: today)
        return documents.map { document in
            let kind = document.kind, facts = CurrentFacts(document), period = facts.period(of: kind)
            // The number is only for documents without a date to tell them apart by.
            let number = period.until == nil ? DocumentNaming.numberKeys(of: kind).lazy.compactMap { facts[$0] }.first : nil
            return DocumentNaming.Source(
                id: document.contentHash, kind: kind, title: document.title, person: document.placement?.person,
                status: statuses[document.contentHash] ?? .current, period: period,
                hint: number?.sealedHint.flatMap { VaultReader.open($0) }, fileName: document.fileName
            )
        }
    }

    static func document(_ entity: DocumentEntity) throws -> SourceDocument {
        guard let document = try documents().first(where: { $0.contentHash == entity.id }) else {
            throw IntentError.message("That document isn’t in Dossier any more.")
        }
        return document
    }

    static func timeline() throws -> LifeTimeline {
        TimelineLoader.timeline(from: try documents())
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case message(String)
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .message(let text): "\(text)"
        }
    }
}

// MARK: Intents

struct DocumentNumberIntent: AppIntent {
    static let title: LocalizedStringResource = "Get a document number"
    static let description = IntentDescription("Tells you the last four characters of a document’s number and when it expires.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication

    @Parameter(title: "Document") var document: DocumentEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let facts = CurrentFacts(try VaultIntentData.document(document))
        guard let fact = DocumentNaming.numberKeys(of: document.kind).lazy.compactMap({ facts[$0] }).first else {
            throw IntentError.message("Dossier didn’t find a number on \(document.name.phrase).")
        }
        let expiry = facts.period(of: document.kind).until
        let hint = fact.sealedHint.flatMap { VaultReader.open($0) } ?? ""
        return .result(dialog: "\(document.name.number(endingIn: hint, expiry: expiry, today: .today))") {
            IntentSnippet(
                symbol: document.kind.symbol, title: document.name.title, value: VaultReader.masked(fact),
                detail: expiry.map { "\($0 < .today ? "Expired" : "Expires") \($0.display) · open Dossier to reveal" } ?? "Open Dossier to reveal"
            )
        }
    }
}

struct ExpiryIntent: AppIntent {
    static let title: LocalizedStringResource = "Check when a document expires"
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication

    @Parameter(title: "Document") var document: DocumentEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Each kind prints its end under its own name: an EAD card is "valid until", a lease "ends".
        guard let expiry = CurrentFacts(try VaultIntentData.document(document)).period(of: document.kind).until else {
            throw IntentError.message("Dossier didn’t find an expiry date on \(document.name.phrase).")
        }
        return .result(dialog: "\(document.name.expiry(expiry, today: .today))")
    }
}

struct WhereDidILiveIntent: AppIntent {
    static let title: LocalizedStringResource = "Find where I lived"
    static let description = IntentDescription("Tells you your address in a given year, from your leases and records.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication

    @Parameter(title: "Year", requestValueDialog: "Which year?") var year: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let timeline = try VaultIntentData.timeline()
        let homes = timeline.homes(in: year)
        guard let last = homes.last else {
            return .result(dialog: "Dossier doesn’t have an address for \(String(year)).") {
                IntentSnippet(symbol: "house", title: String(year), value: "No address on file", detail: "Add one in the Timeline tab")
            }
        }
        let spoken = homes.count == 1
            ? "In \(String(year)) you lived at \(last.address)."
            : "In \(String(year)) you lived at \(homes.count) addresses. The last was \(last.address)."
        return .result(dialog: "\(spoken)") {
            IntentSnippet(symbol: "house", title: String(year), value: last.address, detail: "\(intervalText(last.start, last.end)) · \(last.source)")
        }
    }
}

struct DaysAbroadIntent: AppIntent {
    static let title: LocalizedStringResource = "Count days outside the US"
    static let description = IntentDescription("Counts days outside the US in a year from your I-94 travel history.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication

    @Parameter(title: "Year", requestValueDialog: "Which year?") var year: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let timeline = try VaultIntentData.timeline()
        let trips = timeline.trips(in: year)
        let days = timeline.daysAbroad(in: year)
        let dayText = days == 1 ? "1 day" : "\(days) days"
        let tripText = trips.count == 1 ? "1 trip" : "\(trips.count) trips"
        return .result(dialog: "In \(String(year)) you spent \(dayText) outside the US, over \(tripText).")
    }
}

/// Siri takes at most ten shortcuts and 1,000 phrases from an app, and counts a phrase once for each name that can
/// go in it. So it's offered only so many names: with more, it would know the facts and none of the documents.
nonisolated enum SiriPhrases {
    static let limit = 1000
    static let facts = 190
    static let documents = 40
}

struct DossierShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskDossierIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Ask \(.applicationName) a question",
                "Look something up in \(.applicationName)",
            ],
            shortTitle: "Ask Dossier",
            systemImageName: "questionmark.bubble"
        )
        AppShortcut(
            intent: SearchDossierIntent(),
            phrases: [
                "Search \(.applicationName)",
                "Search in \(.applicationName)",
                "Find something in \(.applicationName)",
            ],
            shortTitle: "Search Dossier",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: GetFactIntent(),
            phrases: [
                "What’s \(\.$fact) in \(.applicationName)",
                "What is \(\.$fact) in \(.applicationName)",
                "Find \(\.$fact) in \(.applicationName)",
                "Look up \(\.$fact) in \(.applicationName)",
            ],
            shortTitle: "Look up a fact",
            systemImageName: "text.magnifyingglass"
        )
        AppShortcut(
            intent: DocumentNumberIntent(),
            phrases: [
                "What’s my \(\.$document) number in \(.applicationName)",
                "What’s \(\.$document) number in \(.applicationName)",
                "Get my \(\.$document) number from \(.applicationName)",
            ],
            shortTitle: "Document number",
            systemImageName: "person.text.rectangle"
        )
        AppShortcut(
            intent: ExpiryIntent(),
            phrases: [
                "When does my \(\.$document) expire in \(.applicationName)",
                "When does \(\.$document) expire in \(.applicationName)",
            ],
            shortTitle: "Expiry date",
            systemImageName: "clock"
        )
        AppShortcut(
            intent: WhereDidILiveIntent(),
            phrases: ["Where did I live with \(.applicationName)", "Ask \(.applicationName) where I lived"],
            shortTitle: "Where I lived",
            systemImageName: "house"
        )
        AppShortcut(
            intent: DaysAbroadIntent(),
            phrases: ["How many days was I abroad in \(.applicationName)", "Ask \(.applicationName) about days abroad"],
            shortTitle: "Days abroad",
            systemImageName: "airplane"
        )
    }
}

/// The card Siri shows under its answer: the same badged tile as the app.
struct IntentSnippet: View {
    let symbol: String
    let title: String
    let value: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            BadgedTile(symbol: symbol, badge: .verified)
            VStack(alignment: .leading, spacing: 2) {
                Text("DOSSIER · \(title.uppercased())").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(value).font(.dsFieldValue)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
    }
}

nonisolated extension SimpleDate {
    /// "14 March 2029", for speech.
    var spoken: String {
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        return "\(day) \(months[month - 1]) \(year)"
    }
}
