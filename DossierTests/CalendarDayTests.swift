import Foundation
import SwiftData
import Testing
@testable import Dossier

/// Dates as documents mean them: a whole day, where you are.
@MainActor
struct CalendarDayTests {
    private let context: ModelContext

    init() throws {
        context = ModelContext(try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ))
    }

    private static func day(_ iso: String) -> SimpleDate { SimpleDate(iso: iso)! }

    /// A moment here, on this iPhone's clock.
    private func moment(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: The last valid day

    @Test func aDocumentIsValidOnItsLastDay() {
        func isExpired(at now: Date, kind: DocumentKind, expiry: SimpleDate?, until: SimpleDate?) -> Bool {
            DocumentLifecycle.entry(
                id: "a", kind: kind, person: nil, nationality: nil, address: nil, expiry: expiry?.date,
                period: DocumentPeriod(from: nil, until: until), isReady: true, isRead: true, now: now
            ).isExpired
        }
        let last = Self.day("2026-06-05")
        for (kind, expiry, until) in [(DocumentKind.passport, last, last), (.lease, nil, last)] {
            #expect(!isExpired(at: moment(6, 4, 23, 30), kind: kind, expiry: expiry, until: until), "The evening before")
            #expect(!isExpired(at: moment(6, 5, 0, 30), kind: kind, expiry: expiry, until: until))
            #expect(!isExpired(at: moment(6, 5, 23, 30), kind: kind, expiry: expiry, until: until))
            #expect(isExpired(at: moment(6, 6, 0, 30), kind: kind, expiry: expiry, until: until))
        }
    }

    @Test func aDocumentThatEndsTodayIsNotExpired() throws {
        let document = SourceDocument(contentHash: "a", fileName: "a.pdf", kind: .passport, title: "Passport", engine: .onDevice, pageCount: 1)
        document.state = .ready
        context.insert(document)
        let expiry = Fact(key: .expiryDate, sealedValue: Data(), sealedHint: nil, status: .verified, check: .mrz, page: 1)
        expiry.document = document
        context.insert(expiry)
        expiry.plainDate = SimpleDate.today.date
        #expect(!document.isExpired)
        expiry.plainDate = SimpleDate.today.adding(days: -1).date
        #expect(document.isExpired)
    }

    @Test func todayIsTheDayHere() {
        #expect(SimpleDate(local: moment(1, 1, 0, 1)) == Self.day("2026-01-01"))
        #expect(SimpleDate(local: moment(12, 31, 23, 59)) == Self.day("2026-12-31"))
    }

    // MARK: Trips

    private func row(_ iso: String, arrival: Bool, record: String = "", to destination: String? = nil) -> LifeTimeline.TravelRow {
        .init(id: "\(record)\(iso)\(arrival)", date: Self.day(iso), isArrival: arrival, port: "SEA", destination: destination)
    }

    private func dates(_ trips: [LifeTimeline.Trip]) -> [String] { trips.map { "\($0.departure.iso) \($0.arrival?.iso ?? "?")" } }

    @Test func twoCrossingsOnOneDayAreReadInTheOrderTheyHappened() {
        let rows = [
            row("2026-03-01", arrival: false), row("2026-03-10", arrival: true),
            row("2026-03-10", arrival: false), row("2026-03-20", arrival: true),
            row("2026-05-05", arrival: false), row("2026-05-05", arrival: true),
        ]
        for rows in [rows, rows.reversed(), rows.sorted { $0.isArrival && !$1.isArrival }, rows.sorted { !$0.isArrival && $1.isArrival }] {
            #expect(dates(LifeTimeline.pair(rows)) == ["2026-03-01 2026-03-10", "2026-03-10 2026-03-20", "2026-05-05 2026-05-05"])
        }
    }

    @Test func aCrossingOnTwoTravelHistoriesIsOneTrip() {
        let trips = LifeTimeline.pair([
            row("2026-03-01", arrival: false, record: "old"), row("2026-03-10", arrival: true, record: "old"),
            row("2026-03-01", arrival: false, record: "new", to: "Canada"), row("2026-03-10", arrival: true, record: "new"),
            row("2026-08-01", arrival: false, record: "new"),
        ])
        #expect(dates(trips) == ["2026-03-01 2026-03-10", "2026-08-01 ?"])
        #expect(trips.first?.destination == "Canada", "What you typed stays")
        #expect(trips.last?.isOngoing == true)
    }

    // MARK: A home you haven't moved into yet

    @discardableResult
    private func lease(_ address: String, _ start: SimpleDate, _ end: SimpleDate?) throws -> SourceDocument {
        let document = SourceDocument(contentHash: address, fileName: "\(address).pdf", kind: .lease, title: "Lease for \(address)", engine: .onDevice, pageCount: 1)
        document.state = .ready
        context.insert(document)
        for (key, value) in [(FactKey.address, address), (.leaseStartDate, start.iso), (.leaseEndDate, end?.iso)] {
            guard let value else { continue }
            let fact = Fact(key: key, sealedValue: try Sealer.shared.seal(value, sensitive: false), sealedHint: nil, status: .verified, check: .pageText, page: 1)
            fact.document = document
            context.insert(fact)
        }
        try context.save()
        return document
    }

    private func values(_ slot: String) throws -> [String] {
        let documents = try context.fetch(FetchDescriptor<SourceDocument>())
        return try FormCatalog.build(documents: documents, overrides: []).entries.filter { $0.slot == slot }.map { try Sealer.shared.open($0.sealed) }
    }

    @Test func aLeaseThatStartsLaterIsNotAPreviousAddress() throws {
        try lease("7 Birch Rd, Austin, TX 78701", Self.day("2019-01-01"), Self.day("2021-12-31"))
        try lease("88 Pine Ave, Portland, OR 97205", Self.day("2022-01-01"), nil)
        try lease("412 Alder St, Seattle, WA 98101", SimpleDate.today.adding(days: 20), nil)
        #expect(try values("address.full") == ["88 Pine Ave, Portland, OR 97205"])
        #expect(try values("previousAddress.full") == ["7 Birch Rd, Austin, TX 78701"])
    }

    @Test func aLeaseThatStartsLaterIsNotYourAddressYet() throws {
        try lease("88 Pine Ave, Portland, OR 97205", Self.day("2022-01-01"), SimpleDate.today.adding(days: -5))
        try lease("412 Alder St, Seattle, WA 98101", SimpleDate.today.adding(days: 20), nil)
        #expect(try values("address.full") == ["88 Pine Ave, Portland, OR 97205"], "The last one on record")
        #expect(try values("previousAddress.full").isEmpty)
    }

    /// You typed a new address in Personal information, and the lease on file is for the home before it.
    @Test func anAddressYouTypedIsNotTheOneOnTheLease() throws {
        try lease("88 Pine Ave, Portland, OR 97205", Self.day("2022-01-01"), nil)
        func catalog(typed address: String) throws -> [String: String] {
            let typed = ProfileOverride(key: ProfileKey.currentAddress.rawValue, sealedValue: try Sealer.shared.seal(address, sensitive: false), isSensitive: false)
            context.insert(typed)
            defer { context.delete(typed) }
            let entries = FormCatalog.build(documents: try context.fetch(FetchDescriptor<SourceDocument>()), overrides: [typed]).entries
            return try Dictionary(entries.map { ($0.slot, try Sealer.shared.open($0.sealed)) }, uniquingKeysWith: { first, _ in first })
        }
        let moved = try catalog(typed: "9 Elm St, Boston, MA 02108")
        #expect(moved["address.full"] == "9 Elm St, Boston, MA 02108")
        #expect(moved["address.from"] == nil, "Dossier doesn’t know since when")
        #expect(moved["previousAddress.full"] == "88 Pine Ave, Portland, OR 97205")

        let corrected = try catalog(typed: "88 Pine Avenue, Portland, OR 97205")
        #expect(corrected["address.full"] == "88 Pine Avenue, Portland, OR 97205")
        #expect(corrected["address.from"] == "2022-01-01")
        #expect(corrected["previousAddress.full"] == nil)
    }
}
