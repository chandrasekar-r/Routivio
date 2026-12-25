import CoreLocation
import SwiftUI

@main
struct WatchDepartures: App {
    var body: some Scene {
        WindowGroup { WatchBoard() }
    }
}

@MainActor
private final class WatchStops: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var location: CLLocationCoordinate2D?
    @Published var unavailable = false
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func locate() {
        unavailable = false
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: unavailable = true
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        location = locations.last?.coordinate
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        unavailable = true
    }
}

private struct WatchBoard: View {
    @StateObject private var gps = WatchStops()
    @State private var service = TransitService()
    @State private var stops: [NearbyStop] = []
    @State private var message = ""
    @State private var locating = false
    private let demoStop = NearbyStop(id: "900100003", name: "Berlin Alexanderplatz",
                                      coordinate: Coordinate(latitude: 52.521, longitude: 13.412),
                                      distance: nil, products: [])

    var body: some View {
        NavigationStack {
            List {
                Button {
                    locating = true
                    message = ""
                    gps.locate()
                } label: { Label("Find nearby stops", systemImage: "location") }
                if locating { ProgressView() }
                if gps.unavailable { Text("Location unavailable").font(.caption) }
                if !message.isEmpty { Text(message).font(.caption) }
                ForEach(stops.isEmpty ? [demoStop] : stops) { stop in
                    NavigationLink(stop.name) { WatchDepartureRows(stop: stop, service: service) }
                }
            }
            .navigationTitle("Departures")
            .onChange(of: gps.unavailable) { if gps.unavailable { locating = false } }
            .task(id: gps.location.map(Coordinate.init)) {
                guard let location = gps.location else { return }
                defer { locating = false }
                do {
                    let result = try await service.nearbyStops(at: location)
                    try Task.checkCancellation()
                    stops = Array(result.filter { $0.mappedLines == nil }.prefix(15))
                    if stops.isEmpty { message = "No nearby departure boards" }
                } catch is CancellationError { }
                catch { message = "Nearby stops unavailable" }
            }
        }
    }
}

private struct WatchDepartureRows: View {
    let stop: NearbyStop
    let service: TransitService
    @State private var rows: [Departure] = []
    @State private var failed = false
    @State private var loading = true

    var body: some View {
        List {
            if loading { ProgressView() }
            else if failed { Text("Departures unavailable") }
            else if rows.isEmpty { Text("No upcoming departures") }
            ForEach(rows) { row in
                VStack(alignment: .leading) {
                    Text(row.line.displayName + " · " + row.direction).font(.headline)
                    if row.isCancelled {
                        Text("Cancelled").foregroundStyle(.orange).font(.caption)
                    } else if let time = row.when ?? row.plannedWhen {
                        Text(time, style: .time).font(.caption)
                    }
                }
            }
        }
        .navigationTitle(stop.name)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            rows = Array(try await service.departures(stopID: stop.id).prefix(20))
            failed = false
        } catch is CancellationError { }
        catch { failed = true }
    }
}
