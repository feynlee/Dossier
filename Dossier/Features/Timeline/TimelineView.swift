import SwiftData
import SwiftUI

/// The Timeline tab: one history shown three ways — List, Map and Overview — driven by one selected year.
struct TimelineView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case list = "List"
        case map = "Map"
        case overview = "Overview"
        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var modelContext
    @State private var mode = Mode.list
    @State private var selectedYear = SimpleDate.today.year
    /// Nil until the documents were read.
    @State private var timeline: LifeTimeline?
    /// `VaultSaves.count` when they were read.
    @State private var readAt = 0
    /// Grows with each save.
    @State private var saves = 0
    @State private var geocoder = Geocoder()
    @State private var gapToFill: LifeTimeline.Gap?

    var body: some View {
        NavigationStack {
            Group {
                if let timeline {
                    if timeline.isEmpty {
                        ContentUnavailableView {
                            Label("No history yet", systemImage: "clock")
                        } description: {
                            Text("Leases, licences, immigration documents and I-94 travel records you add to your folder will appear here.")
                        }
                    } else {
                        switch mode {
                        case .list: TimelineListView(timeline: timeline, selectedYear: $selectedYear, onFillGap: { gapToFill = $0 })
                        case .map: TimelineMapView(timeline: timeline, selectedYear: $selectedYear, geocoder: geocoder)
                        case .overview: TimelineOverviewView(timeline: timeline)
                        }
                    }
                } else {
                    // For the moment that reading takes: "No history yet" would be wrong.
                    Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                }
            }
            // One view fades into the next: they show the same years.
            .animation(.smooth(duration: 0.25), value: mode)
            .navigationTitle("Timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    modePicker.frame(width: 280)
                }
            }
            .navigationDestination(for: LifeTimeline.Trip.self) { trip in
                if let timeline { TripDetailView(trip: trip, timeline: timeline) }
            }
            .sheet(item: $gapToFill) { gap in AddAddressView(gap: gap) }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves += 1 }
        .task(id: saves) { await load() }
    }

    private var modePicker: some View {
        Picker("View", selection: $mode) {
            ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// Reads the documents, when something was saved since the last time or it's another day.
    private func load() async {
        let count = VaultSaves.count
        if let timeline, readAt == count, timeline.today == .today { return }
        let oldestFirst = FetchDescriptor<SourceDocument>(sortBy: [SortDescriptor(\.ingestedAt)])
        guard let documents = try? modelContext.fetch(oldestFirst), let timeline = await TimelineLoader.load(from: documents) else { return }
        self.timeline = timeline
        readAt = count
        if !timeline.years.contains(selectedYear) { selectedYear = timeline.years.upperBound }
    }
}

extension LifeTimeline.Gap: Identifiable {
    var id: String { start.iso }
}

/// "Aug 2020 – Jul 2022", or "Jan 2023 – now".
nonisolated func intervalText(_ start: SimpleDate?, _ end: SimpleDate?) -> String {
    let from = start?.monthYear ?? "?"
    guard let end else { return "\(from) – now" }
    return from == end.monthYear ? from : "\(from) – \(end.monthYear)"
}

nonisolated func dayRangeText(_ start: SimpleDate, _ end: SimpleDate?) -> String {
    guard let end else { return "\(start.display) – now" }
    return "\(start.display) – \(end.display)"
}
