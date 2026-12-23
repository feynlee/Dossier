import Charts
import SwiftUI

/// Timeline › Overview: homes, status, documents and trips as swimlanes on one axis, days abroad per year,
/// and a crosshair that answers "on this date".
struct TimelineOverviewView: View {
    let timeline: LifeTimeline

    /// Read only by the views that show it: this one, with both charts, isn't drawn again while a finger moves.
    @State private var selection = SelectedDate()

    var body: some View {
        List {
            Section {
                Lanes(lanes: TimelineLanes(timeline), selection: selection)
            } footer: {
                Text("Tap or drag across the chart to see a date.")
            }

            OnSelectedDate(timeline: timeline, selection: selection)

            Section("Days outside the US") {
                DaysAbroadChart(timeline: timeline).frame(height: 150)
            }
        }
    }
}

/// The date you chose on the chart.
@Observable
private final class SelectedDate {
    /// Where the crosshair is.
    private(set) var date: Date?
    /// The day it's on. A finger passes many positions within one day.
    private(set) var day: SimpleDate?

    func select(_ date: Date) {
        if date != self.date { self.date = date }
        let day = SimpleDate(utc: date)
        if day != self.day { self.day = day }
    }
}

/// The chart with the bands of the chosen day lit. The chart is drawn again only when other bands light up.
private struct Lanes: View {
    let lanes: TimelineLanes
    let selection: SelectedDate

    var body: some View {
        LanesChart(lanes: lanes, active: lanes.active(on: selection.day), selection: selection)
            .equatable()
            .frame(height: CGFloat(80 + 26 * lanes.count))
    }
}

private struct LanesChart: View, Equatable {
    let lanes: TimelineLanes
    let active: Set<TimelineLanes.Band.ID>
    let selection: SelectedDate

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.active == rhs.active && lhs.lanes == rhs.lanes && lhs.selection === rhs.selection
    }

    var body: some View {
        Chart {
            ForEach(lanes.homes) { mark($0) }
            ForEach(lanes.gaps, id: \.start) { gap in
                RectangleMark(xStart: .value("From", gap.start.date), xEnd: .value("To", gap.end.date), y: .value("Lane", "Homes"), height: 18)
                    .foregroundStyle(Color.dsWarning.opacity(0.35))
            }
            ForEach(lanes.statuses) { mark($0) }
            ForEach(lanes.documents) { mark($0) }
            ForEach(lanes.trips) { trip in
                PointMark(x: .value("Departed", trip.departure.date), y: .value("Lane", "Trips"))
                    .symbol { Capsule().fill(Color.dsTint).frame(width: 3, height: 14) }
            }
            RuleMark(x: .value("Today", lanes.today.date))
                .foregroundStyle(.primary)
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartXScale(domain: lanes.range)
        .chartXAxis {
            AxisMarks(values: .stride(by: .year)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.year(.twoDigits), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let lane = value.as(String.self) { Text(lane).font(.caption2).lineLimit(1) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame {
                    Crosshair(selection: selection, proxy: proxy, plot: geometry[plotFrame])
                }
            }
        }
        .chartDateSelection { selection.select($0) }
    }

    private func mark(_ band: TimelineLanes.Band) -> some ChartContent {
        let isActive = active.contains(band.id)
        return RectangleMark(
            xStart: .value("From", max(band.start.date, lanes.range.lowerBound)),
            xEnd: .value("To", min(band.end.date, lanes.range.upperBound)),
            y: .value("Lane", band.lane), height: 18
        )
        .foregroundStyle(isActive ? Color.dsTintFill : Color.dsTintSoft)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .annotation(position: .overlay, alignment: .leading) {
            if !band.name.isEmpty {
                Text(band.name).font(.system(size: 9, weight: .semibold)).foregroundStyle(isActive ? Color.white : Color.primary).padding(.leading, 4).lineLimit(1)
            }
        }
    }
}

/// The dashed line on the chosen date. Over the chart and not a mark in it: a finger that moves draws this line,
/// and not the whole chart.
private struct Crosshair: View {
    let selection: SelectedDate
    let proxy: ChartProxy
    let plot: CGRect

    var body: some View {
        if let date = selection.date, let x = proxy.position(forX: date) {
            Path { path in
                path.move(to: CGPoint(x: plot.minX + x, y: plot.minY))
                path.addLine(to: CGPoint(x: plot.minX + x, y: plot.maxY))
            }
            .stroke(Color.dsTint, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        }
    }
}

private struct DaysAbroadChart: View {
    let timeline: LifeTimeline

    var body: some View {
        Chart(Array(timeline.years), id: \.self) { year in
            let days = timeline.daysAbroad(in: year)
            BarMark(x: .value("Year", String(year)), y: .value("Days", days))
                .foregroundStyle(days > 0 ? Color.dsTintFill : Color.dsTintSoft)
                .annotation(position: .top) {
                    if days > 0 { Text("\(days)").font(.caption2).foregroundStyle(.secondary) }
                }
        }
        .chartYAxis(.hidden)
    }
}

private struct OnSelectedDate: View {
    let timeline: LifeTimeline
    let selection: SelectedDate

    var body: some View {
        if let day = selection.day { OnDateCard(timeline: timeline, date: day) }
    }
}

/// "On 15 Mar 2023": where you lived, your status, and which documents were valid.
private struct OnDateCard: View {
    let timeline: LifeTimeline
    let date: SimpleDate

    var body: some View {
        Section("On \(date.display)") {
            LabeledContent("Home", value: timeline.home(on: date)?.address ?? "Not on record")
            let statuses = timeline.statuses(on: date)
            LabeledContent("Status", value: statuses.isEmpty ? "Not on record" : statuses.map(\.name).joined(separator: ", "))
            let documents = timeline.validDocuments(on: date)
            LabeledContent("Valid documents", value: documents.isEmpty ? "None on record" : documents.map(\.name).joined(separator: ", "))
            if let trip = timeline.trips.first(where: { $0.departure <= date && date < ($0.arrival ?? ($0.isOngoing ? timeline.today : $0.departure)) }) {
                LabeledContent("Travelling", value: trip.destination ?? "Outside the US")
            }
        }
    }
}
