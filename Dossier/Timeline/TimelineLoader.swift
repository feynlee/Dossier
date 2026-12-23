import CoreLocation
import Foundation
import MapKit
import SwiftData

/// Builds a `LifeTimeline` from the vault. Values are opened with the vault key (no Face ID: nothing here is
/// a high-sensitivity number) and kept only in memory.
enum TimelineLoader {
    static func timeline(from documents: [SourceDocument], today: SimpleDate = .today) -> LifeTimeline {
        if let prepared = VaultFacts.inUse?.timeline { return prepared }
        var rows = Rows()
        for document in documents.owners { rows.add(document) }
        return rows.timeline(today: today)
    }

    /// The same, with the documents read in short turns. Nil when the task was cancelled, or when something was
    /// saved meanwhile.
    static func load(from documents: [SourceDocument]) async -> LifeTimeline? {
        var rows = Rows()
        var turns = VaultTurns()
        for document in documents.owners {
            guard await turns.pause() else { return nil }
            rows.add(document)
        }
        return rows.timeline(today: .today)
    }

    /// The homes, statuses, papers and trips that documents show, added one document at a time.
    struct Rows {
        private var homes: [LifeTimeline.Home] = []
        private var statuses: [LifeTimeline.Span] = []
        private var spans: [LifeTimeline.Span] = []
        private var travel: [LifeTimeline.TravelRow] = []

        func timeline(today: SimpleDate) -> LifeTimeline {
            LifeTimeline(homes: homes, statuses: statuses, documents: spans, travel: travel, today: today)
        }

        mutating func add(_ document: SourceDocument) {
            let id = document.contentHash, kind = document.kind, title = document.title
            let facts = CurrentFacts(document)
            let review = facts.toCheck > 0
            let text = { (key: FactKey) -> String? in facts[key].flatMap { VaultReader.value(of: $0) } }
            let date = { (key: FactKey) -> SimpleDate? in text(key).flatMap(SimpleDate.init(iso:)) }

            switch kind {
            case .lease, .addedByYou:
                if let address = text(.address), let start = date(.leaseStartDate) ?? date(.validFrom) ?? date(.issueDate) {
                    homes.append(.init(id: id, address: address, start: start, end: date(.leaseEndDate) ?? date(.validUntil), source: title, needsReview: review))
                }
            case .driversLicense, .stateID:
                if let address = text(.address), let start = date(.issueDate) {
                    homes.append(.init(id: id, address: address, start: start, end: nil, source: title, fromLicence: true, needsReview: review))
                }
            case .greenCard:
                if let start = date(.residentSince) ?? date(.issueDate) {
                    let category = text(.uscisCategory).map { " (\($0))" } ?? ""
                    statuses.append(.init(id: id, name: "Permanent resident\(category)", start: start, end: nil, source: title, needsReview: review))
                }
            case .employmentAuthorization:
                if let start = date(.validFrom) ?? date(.issueDate) {
                    let category = text(.uscisCategory).map { " \($0)" } ?? ""
                    statuses.append(.init(id: id, name: "EAD\(category)", start: start, end: date(.validUntil) ?? date(.expiryDate), source: title, needsReview: review))
                }
            case .uscisNotice, .i94:
                if let start = date(.validFrom), let name = text(.uscisCategory) ?? text(.classOfAdmission) {
                    statuses.append(.init(id: id, name: name, start: start, end: date(.validUntil) ?? date(.admitUntil), source: title, needsReview: review))
                }
            case .passport, .visa, .other:
                break
            }

            if [.passport, .greenCard, .employmentAuthorization, .visa, .driversLicense, .stateID].contains(kind),
               let expiry = date(.expiryDate) {
                spans.append(.init(id: id, name: title, start: date(.issueDate), end: expiry, source: document.fileName, needsReview: review))
            }

            for event in document.travel {
                guard let day = VaultReader.open(event.sealedDate).flatMap(SimpleDate.init(iso:)) else { continue }
                travel.append(.init(
                    id: event.uuid.uuidString,
                    date: day,
                    isArrival: event.isArrival,
                    port: VaultReader.open(event.sealedPort) ?? "",
                    destination: event.sealedDestination.flatMap { VaultReader.open($0) },
                    needsReview: review
                ))
            }
        }
    }

    /// Finds the stored travel event behind a trip, for editing its destination.
    static func travelEvent(for trip: LifeTimeline.Trip, in context: ModelContext) -> TravelEvent? {
        guard let id = UUID(uuidString: trip.departureID) else { return nil }
        return try? context.fetch(FetchDescriptor<TravelEvent>(predicate: #Predicate { $0.uuid == id })).first
    }
}

/// Turns addresses into coordinates with MapKit. Only the address string is sent to Apple's geocoder, never a
/// document. Results stay in memory for this launch.
@Observable
final class Geocoder {
    private(set) var coordinates: [String: CLLocationCoordinate2D] = [:]
    @ObservationIgnored private var pending: Set<String> = []

    func coordinate(for address: String) -> CLLocationCoordinate2D? { coordinates[address] }

    func resolve(_ addresses: [String]) async {
        for address in addresses where coordinates[address] == nil && !pending.contains(address) {
            pending.insert(address)
            defer { pending.remove(address) }
            guard let request = MKGeocodingRequest(addressString: address),
                  let item = try? await request.mapItems.first else { continue }
            coordinates[address] = item.location.coordinate
        }
    }
}
