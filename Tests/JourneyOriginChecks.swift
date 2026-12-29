// Standalone, offline routing regression checks. See BUILD_ON_MAC.md.
import Foundation
import MapKit

@MainActor
private final class StubRoutes {
    struct Request {
        let origin: Coordinate
        let destination: PlaceResult
        let mode: TravelMode
        let stepFree: Bool
        let continuation: CheckedContinuation<[RouteSuggestion], Error>
    }

    private(set) var requests: [Request] = []
    private var completed: Set<Int> = []

    func load(_ origin: Coordinate, _ destination: PlaceResult, _ mode: TravelMode,
              _ stepFree: Bool) async throws -> [RouteSuggestion] {
        // Deliberately ignore cancellation until the test releases the request,
        // mimicking a provider that responds after an origin change.
        try await withCheckedThrowingContinuation { continuation in
            requests.append(Request(origin: origin, destination: destination, mode: mode,
                                    stepFree: stepFree, continuation: continuation))
        }
    }

    func finish(_ index: Int) {
        precondition(completed.insert(index).inserted)
        let request = requests[index]
        request.continuation.resume(returning: [
            RouteSuggestion(id: "route-\(index)", mode: request.mode, title: "Test route",
                            origin: request.origin, destination: request.destination.coordinate,
                            departure: nil, arrival: nil, duration: 600, distance: 1000,
                            walkingDistance: 0, transfers: 0, legs: [],
                            coordinates: [request.origin, request.destination.coordinate])
        ])
    }
}

@main
struct JourneyOriginChecks {
    @MainActor
    static func main() async {
        let gps = Coordinate(latitude: 52.521, longitude: 13.412)
        let remoteGPS = Coordinate(latitude: 48.206, longitude: 16.349)
        let center = Coordinate(latitude: 52.510, longitude: 13.401)
        let start = PlaceResult(id: "start", name: "Berlin Hauptbahnhof", subtitle: "Berlin",
                                coordinate: Coordinate(latitude: 52.525, longitude: 13.369))
        let destination = PlaceResult(id: "destination", name: "Alexanderplatz", subtitle: "Berlin",
                                      coordinate: Coordinate(latitude: 52.522, longitude: 13.414))

        precondition(JourneyOrigin.currentLocation.coordinate(currentLocation: gps) == gps)
        precondition(JourneyOrigin.currentLocation.coordinate(currentLocation: nil) == nil)
        precondition(JourneyOrigin.place(start).coordinate(currentLocation: remoteGPS) == start.coordinate)
        precondition(JourneyOrigin.place(start).coordinate(currentLocation: nil) == start.coordinate)
        precondition(JourneyOrigin.mapCenter(center).coordinate(currentLocation: remoteGPS) == center)

        let suite = "Routivio.JourneyOriginChecks.\(UUID().uuidString)"
        guard let preferences = UserDefaults(suiteName: suite) else { fatalError("Test defaults unavailable") }
        defer { preferences.removePersistentDomain(forName: suite) }
        let provider = StubRoutes()
        let plan = RoutingViewModel(routeLoader: { origin, place, mode, stepFree in
            try await provider.load(origin, place, mode, stepFree)
        }, preferences: preferences)

        // The origin editor keeps the unsent destination draft separate.
        let region = MKCoordinateRegion(center: gps.clCoordinate,
                                        span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1))
        plan.searchQuery = "A"
        plan.beginPlaceSearch(.origin, region: region)
        plan.originSearchQuery = "B"
        plan.beginPlaceSearch(.destination, region: region)
        precondition(plan.searchQuery == "A" && plan.originSearchQuery == "B")
        plan.beginPlaceSearch(.origin, region: region)
        precondition(plan.originSearchQuery.isEmpty && plan.searchQuery == "A")

        // GPS is the default, with no silent substitution when unavailable.
        precondition(plan.journeyOrigin == .currentLocation)
        plan.selectPlace(destination)
        plan.loadRoutes(currentLocation: nil)
        precondition(plan.routeError != nil && !plan.isLoadingRoutes && provider.requests.isEmpty)
        plan.loadRoutes(currentLocation: gps)
        await until { provider.requests.count == 1 }
        precondition(provider.requests[0].origin == gps)
        provider.finish(0)
        await until { !plan.isLoadingRoutes }
        precondition(plan.suggestions.first?.origin == gps)

        // Each transport mode receives the explicit place, not GPS, even
        // when GPS is in another city or entirely unavailable.
        plan.showOnMap(plan.suggestions[0])
        precondition(plan.activeRoute != nil)
        precondition(plan.selectOrigin(.place(start)))
        precondition(plan.activeRoute == nil && plan.suggestions.isEmpty)
        precondition(plan.selectedPlace == destination)
        plan.avoidsLiftOutages = true
        for mode in TravelMode.allCases {
            plan.selectedMode = mode
            let index = provider.requests.count
            plan.loadRoutes(currentLocation: mode == .walking ? nil : remoteGPS)
            await until { provider.requests.count == index + 1 }
            let request = provider.requests[index]
            precondition(request.origin == start.coordinate && request.destination == destination)
            precondition(request.mode == mode && request.stepFree == (mode == .transit))
            provider.finish(index)
            await until { !plan.isLoadingRoutes }
            precondition(plan.suggestions.first?.origin == start.coordinate)
        }

        // A map-center choice is explicit and stays fixed despite GPS changes.
        plan.selectOrigin(.mapCenter(center))
        let centerIndex = provider.requests.count
        plan.loadRoutes(currentLocation: remoteGPS)
        await until { provider.requests.count == centerIndex + 1 }
        precondition(provider.requests[centerIndex].origin == center)
        provider.finish(centerIndex)
        await until { !plan.isLoadingRoutes }
        precondition(plan.recentPlaces.allSatisfy { $0.coordinate != center && $0.coordinate != gps })

        // Nearly identical endpoints produce a useful error without a request.
        plan.selectOrigin(.place(destination))
        let count = provider.requests.count
        plan.loadRoutes(currentLocation: gps)
        precondition(plan.routeError?.contains("different") == true && provider.requests.count == count)

        // A late response cannot resurrect an old route, hide the current
        // loading indicator, or overwrite suggestions for the newer origin.
        plan.selectOrigin(.place(start))
        plan.loadRoutes(currentLocation: gps)
        await until { provider.requests.count == count + 1 }
        plan.selectOrigin(.mapCenter(center))
        plan.loadRoutes(currentLocation: gps)
        await until { provider.requests.count == count + 2 }
        provider.finish(count)
        for _ in 0..<4 { await Task.yield() }
        precondition(plan.isLoadingRoutes && plan.suggestions.isEmpty)
        provider.finish(count + 1)
        await until { !plan.isLoadingRoutes }
        precondition(plan.suggestions.count == 1 && plan.suggestions[0].origin == center)

        // Clearing the journey restores GPS for the next search.
        plan.clearRoute()
        precondition(plan.journeyOrigin == .currentLocation && plan.selectedPlace == nil)
        precondition(plan.suggestions.isEmpty && plan.activeRoute == nil && plan.routeError == nil)
        print("JourneyOriginChecks passed")
    }

    @MainActor
    private static func until(_ condition: () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        precondition(condition(), "Timed out waiting for route request")
    }
}
