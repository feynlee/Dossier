import Foundation

/// What Timeline › Overview draws, one lane under the other: homes, status, each document, and trips. Worked out
/// once for a timeline, so that a finger on the chart only asks which bands its date is in.
nonisolated struct TimelineLanes: Equatable, Sendable {
    /// From one date to another in a lane.
    struct Band: Identifiable, Equatable, Sendable {
        let id: String
        let lane: String
        /// Written on the band. Empty for a document, whose lane has its name.
        let name: String
        let start: SimpleDate
        let end: SimpleDate
        /// It has no end yet: a home you live in, a status you have.
        let isCurrent: Bool
    }

    let homes: [Band]
    let gaps: [LifeTimeline.Gap]
    let statuses: [Band]
    let documents: [Band]
    /// The day each trip starts.
    let trips: [Trip]
    let today: SimpleDate
    /// The time the chart shows: whole years.
    let range: ClosedRange<Date>

    struct Trip: Identifiable, Equatable, Sendable {
        let id: String
        let departure: SimpleDate
    }

    var count: Int { 3 + documents.count }

    init(_ timeline: LifeTimeline) {
        let years = timeline.years, today = timeline.today
        let first = SimpleDate(year: years.lowerBound, month: 1, day: 1) ?? .distantPast
        let last = SimpleDate(year: years.upperBound + 1, month: 1, day: 1) ?? .distantFuture
        func band(_ id: String, in lane: String, named name: String, from start: SimpleDate?, to end: SimpleDate?) -> Band {
            Band(id: "\(lane)|\(id)", lane: lane, name: name, start: start ?? first, end: end ?? today, isCurrent: end == nil)
        }
        homes = timeline.homes.map { band($0.id, in: "Homes", named: $0.address.components(separatedBy: ",").first ?? $0.address, from: $0.start, to: $0.end) }
        gaps = timeline.gaps
        statuses = timeline.statuses.map { band($0.id, in: "Status", named: $0.name, from: $0.start, to: $0.end) }
        documents = timeline.documents.map { band($0.id, in: $0.name, named: "", from: $0.start, to: $0.end) }
        trips = timeline.trips.map { Trip(id: $0.id, departure: $0.departure) }
        self.today = today
        range = first.date...last.date
    }

    /// The bands that a day is in. Without a day, the ones that have no end yet.
    func active(on day: SimpleDate?) -> Set<Band.ID> {
        var active: Set<Band.ID> = []
        for band in [homes, statuses, documents].joined() where day.map({ band.start <= $0 && $0 <= band.end }) ?? band.isCurrent {
            active.insert(band.id)
        }
        return active
    }
}
