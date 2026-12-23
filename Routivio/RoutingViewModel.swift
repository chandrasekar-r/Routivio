import Combine
import CoreLocation
import Foundation
import MapKit

@MainActor
final class RoutingViewModel: ObservableObject {
    @Published var searchQuery = ""
    @Published private(set) var searchResults: [PlaceResult] = []
    @Published private(set) var isSearching = false
    @Published var searchError: String?

    @Published var selectedMode: TravelMode = .transit
    @Published private(set) var selectedPlace: PlaceResult?
    @Published private(set) var suggestions: [RouteSuggestion] = []
    @Published private(set) var isLoadingRoutes = false
    @Published var routeError: String?
    @Published private(set) var activeRoute: RouteSuggestion?

    private let placeService = PlaceSearchService()
    private let directionsService = AppleDirectionsService()
    private let transitService = TransitService()
    private var searchTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?

    func searchPlaces(region: MKCoordinateRegion, immediate: Bool = false) {
        searchTask?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            searchResults = []
            searchError = nil
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task { [weak self] in
            if !immediate {
                do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            }
            do {
                let results = try await self?.placeService.search(query: query, region: region)
                try Task.checkCancellation()
                self?.searchResults = results ?? []
                self?.searchError = nil
                self?.isSearching = false
            } catch is CancellationError {
                return
            } catch {
                self?.searchResults = []
                self?.searchError = "Place search failed. \(error.localizedDescription)"
                self?.isSearching = false
            }
        }
    }

    func selectPlace(_ place: PlaceResult) {
        selectedPlace = place
        suggestions = []
        routeError = nil
        activeRoute = nil
    }

    func loadRoutes(origin: CLLocationCoordinate2D) {
        routeTask?.cancel()
        guard let selectedPlace else { return }
        isLoadingRoutes = true
        routeError = nil
        let mode = selectedMode
        routeTask = Task { [weak self] in
            defer { self?.isLoadingRoutes = false }
            do {
                let routes: [RouteSuggestion]
                if mode == .transit {
                    routes = try await self?.transitService.journeys(
                        from: origin,
                        to: selectedPlace
                    ) ?? []
                } else {
                    routes = try await self?.directionsService.routes(
                        from: origin,
                        to: selectedPlace,
                        mode: mode
                    ) ?? []
                }
                try Task.checkCancellation()
                self?.suggestions = routes.sorted { $0.duration < $1.duration }
            } catch is CancellationError {
                return
            } catch {
                self?.suggestions = []
                self?.routeError = "No \(mode.title.lowercased()) routes could be loaded. \(error.localizedDescription)"
            }
        }
    }

    func showOnMap(_ route: RouteSuggestion) {
        activeRoute = route
    }

    func clearRoute() {
        activeRoute = nil
        selectedPlace = nil
        suggestions = []
        routeTask?.cancel()
    }
}
