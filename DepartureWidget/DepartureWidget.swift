import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct WidgetStop: AppEntity {
    let id: String
    let name: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Saved stop"
    static let defaultQuery = SavedStopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct SavedStopQuery: EntityQuery {
    func suggestedEntities() async throws -> [WidgetStop] {
        guard let defaults = SavedTransit.shared else { return [] }
        let stops = SavedTransit(defaults: defaults).read([NearbyStop].self, key: "stops") ?? []
        return stops.filter { $0.mappedLines == nil }.map { WidgetStop(id: $0.id, name: $0.name) }
    }
    func entities(for identifiers: [String]) async throws -> [WidgetStop] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }
    func defaultResult() async -> WidgetStop? { try? await suggestedEntities().first }
}

struct SelectDepartureStop: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Departure stop"
    @Parameter(title: "Saved stop") var stop: WidgetStop?
}

struct BoardEntry: TimelineEntry {
    let date: Date
    let stop: WidgetStop?
    let snapshot: DepartureSnapshot?
    let stale: Bool
}

struct BoardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BoardEntry {
        BoardEntry(date: Date(), stop: WidgetStop(id: "", name: "Departures"), snapshot: nil, stale: false)
    }

    func snapshot(for configuration: SelectDepartureStop, in context: Context) async -> BoardEntry {
        let stop = await resolvedStop(configuration)
        let saved = stop.flatMap { cached($0) }
        return BoardEntry(date: Date(), stop: stop, snapshot: saved, stale: saved != nil)
    }

    func timeline(for configuration: SelectDepartureStop, in context: Context) async -> Timeline<BoardEntry> {
        let now = Date()
        let stop = await resolvedStop(configuration)
        var snapshot = stop.flatMap { cached($0) }
        var stale = snapshot != nil
        if let stop {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForResource = 10
            if let rows = try? await TransitService(session: URLSession(configuration: config)).departures(stopID: stop.id) {
                snapshot = DepartureSnapshot(fetchedAt: Date(), rows: rows)
                stale = false
                if let defaults = SavedTransit.shared {
                    SavedTransit(defaults: defaults).write(snapshot, key: DepartureSnapshot.key(stop.id))
                }
            }
        }
        let next = now.addingTimeInterval(900)
        let initial = BoardEntry(date: now, stop: stop, snapshot: snapshot, stale: stale)
        let transitions = Set((snapshot?.upcoming(at: now) ?? []).compactMap { row -> Date? in
            guard let date = row.when ?? row.plannedWhen, date < next else { return nil }
            return date.addingTimeInterval(1)
        }).sorted().prefix(12)
        return Timeline(entries: [initial] + transitions.map {
            BoardEntry(date: $0, stop: stop, snapshot: snapshot, stale: stale)
        }, policy: .after(next))
    }

    private func resolvedStop(_ configuration: SelectDepartureStop) async -> WidgetStop? {
        if let stop = configuration.stop {
            return try? await SavedStopQuery().entities(for: [stop.id]).first
        }
        return await SavedStopQuery().defaultResult()
    }

    private func cached(_ stop: WidgetStop) -> DepartureSnapshot? {
        guard let defaults = SavedTransit.shared,
              let data = SavedTransit(defaults: defaults).read(DepartureSnapshot.self, key: DepartureSnapshot.key(stop.id)),
              Date().timeIntervalSince(data.fetchedAt) < 3600 else { return nil }
        return data
    }
}

struct DepartureWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BoardEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.stop?.name ?? "Routivio").font(.headline).lineLimit(1)
            if let snapshot = entry.snapshot {
                if entry.stale {
                    Text("Last updated \(snapshot.fetchedAt, style: .time)").font(.caption2).foregroundStyle(.secondary)
                }
                let rows = Array(snapshot.upcoming(at: entry.date).prefix(family == .systemSmall ? 2 : 3))
                ForEach(rows) { row in
                    HStack {
                        Text(row.line.displayName).bold()
                        Text(row.direction).lineLimit(1)
                        Spacer(minLength: 4)
                        if row.isCancelled {
                            Text("Cancelled").foregroundStyle(.orange)
                        } else if let date = row.when ?? row.plannedWhen {
                            Text(timerInterval: entry.date...max(date, entry.date), countsDown: true)
                                .monospacedDigit().frame(minWidth: 42, alignment: .trailing)
                        }
                    }.font(.caption)
                }
                if rows.isEmpty { Text("No upcoming departures").font(.caption) }
            } else {
                Text(entry.stop == nil ? "Save a stop in Routivio" : "Departures unavailable").font(.caption)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(stopURL)
    }

    private var stopURL: URL? {
        guard let stop = entry.stop else { return nil }
        var url = URLComponents()
        url.scheme = "routivio"
        url.host = "stop"
        url.queryItems = [URLQueryItem(name: "id", value: stop.id)]
        return url.url
    }
}

struct DepartureWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Departures", intent: SelectDepartureStop.self, provider: BoardProvider()) {
            DepartureWidgetView(entry: $0)
        }
        .configurationDisplayName("Departures")
        .description("See upcoming departures from a saved stop.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct FollowedRideWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivity.self) { context in
            VStack(alignment: .leading, spacing: 5) {
                Text(context.attributes.line + " · " + context.attributes.direction).font(.headline).lineLimit(1)
                if context.isStale { Text("Waiting for fresh trip data").font(.caption) }
                if let next = context.state.nextStop { Text("Next · " + next) }
                if let delay = context.state.delay, delay > 0 {
                    Text("Delayed by \(max(1, (delay + 59) / 60)) min").font(.caption)
                }
                if let stop = context.state.exitStop, let count = context.state.stopsUntilExit {
                    Text(count == 1 ? "Get off at the next stop · " + stop : "Get off in \(count) stops · " + stop)
                        .font(.subheadline.bold())
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(context.attributes.line).bold() }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.isStale { Text("Waiting for fresh trip data") }
                    else { Text(context.state.nextStop ?? context.attributes.direction) }
                }
            } compactLeading: {
                Text(context.attributes.line).lineLimit(1)
            } compactTrailing: {
                if let count = context.state.stopsUntilExit { Text("\(count)") }
                else { Image(systemName: "tram") }
            } minimal: {
                Image(systemName: "tram")
            }
        }
    }
}

@main
struct RoutivioWidgets: WidgetBundle {
    var body: some Widget {
        DepartureWidget()
        FollowedRideWidget()
    }
}
