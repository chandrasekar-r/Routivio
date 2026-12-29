import Combine
import CoreLocation
import Foundation
import MapKit

@MainActor
final class RoutingViewModel: NSObject, ObservableObject {
    enum SearchTarget: Equatable { case destination, origin }
    typealias RouteLoader = @MainActor (Coordinate, PlaceResult, TravelMode, Bool) async throws -> [RouteSuggestion]

    @Published var searchQuery = ""
    @Published var originSearchQuery = ""
    @Published private(set) var searchResults: [PlaceResult] = []
    @Published private(set) var searchSuggestions: [PlaceSuggestion] = []
    @Published private(set) var isSearching = false
    @Published private(set) var resolvingSuggestionID: String?
    @Published var searchError: String?
    @Published private(set) var recentPlaces: [PlaceResult] = []

    @Published var avoidsLiftOutages = false
    private let liftStatus = LiftStatus()
    @Published var selectedMode: TravelMode = .transit
    @Published private(set) var journeyOrigin: JourneyOrigin = .currentLocation
    @Published private(set) var selectedPlace: PlaceResult?
    @Published private(set) var suggestions: [RouteSuggestion] = []
    @Published private(set) var isLoadingRoutes = false
    @Published var routeError: String?
    @Published private(set) var activeRoute: RouteSuggestion?

    private let placeService = PlaceSearchService()
    private let directionsService = AppleDirectionsService()
    private let transitService = TransitService()
    private let completer = MKLocalSearchCompleter()
    private var searchTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?
    private var searchGeneration = 0
    private var routeGeneration = 0
    private var searchTarget: SearchTarget = .destination
    private var currentSearchQuery: String {
        searchTarget == .origin ? originSearchQuery : searchQuery
    }
    private var previousSearchQuery = ""
    private var resolveToken = UUID()
    private static let recentPlacesKey = "routivio.recentPlaces"
    private let routeLoader: RouteLoader?
    private let preferences: UserDefaults

    override init() {
        routeLoader = nil
        preferences = .standard
        super.init()
        configureSearch()
    }

    /// Injectable request boundary for offline routing regression tests.
    init(routeLoader: @escaping RouteLoader, preferences: UserDefaults) {
        self.routeLoader = routeLoader
        self.preferences = preferences
        super.init()
        configureSearch()
    }

    private func configureSearch() {
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        if let data = preferences.data(forKey: Self.recentPlacesKey),
           let places = try? JSONDecoder().decode([PlaceResult].self, from: data) {
            recentPlaces = Array(places.prefix(5))
        }
    }

    /// Keep the destination draft separate from the origin editor and
    /// invalidate completions belonging to the other field.
    func beginPlaceSearch(_ target: SearchTarget, region: MKCoordinateRegion) {
        searchTask?.cancel()
        searchGeneration &+= 1
        resolveToken = UUID()
        resolvingSuggestionID = nil
        completer.cancel()
        completer.queryFragment = ""
        previousSearchQuery = ""
        searchSuggestions = []
        searchResults = []
        searchError = nil
        isSearching = false
        searchTarget = target
        if target == .origin { originSearchQuery = "" }
        searchPlaces(for: target, region: region, immediate: true)
    }

    /// Keeps the first screen responsive while looking:
    /// - completions stream from MapKit without waiting for a debounce (Apple Maps' flow);
    /// - cached queries and bundled city matches render synchronously;
    /// - the full local search runs after a short debounce and cancels the previous request.
    func searchPlaces(for target: SearchTarget, region: MKCoordinateRegion, immediate: Bool = false) {
        guard target == searchTarget else { return }
        searchTask?.cancel()
        searchTask = nil
        searchGeneration &+= 1
        let generation = searchGeneration
        let query = currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let comparable = PlaceSearchText.normalized(query)
        let previous = previousSearchQuery
        previousSearchQuery = comparable

        guard comparable.count >= 2 else {
            completer.cancel()
            completer.queryFragment = ""
            searchSuggestions = []
            searchResults = []
            searchError = nil
            isSearching = false
            resolvingSuggestionID = nil
            resolveToken = UUID()
            return
        }

        // A completion resolution belongs to the query that produced it.
        if resolvingSuggestionID != nil {
            resolvingSuggestionID = nil
            resolveToken = UUID()
        }
        completer.region = region
        if completer.queryFragment != query { completer.queryFragment = query }

        let related = !previous.isEmpty && (comparable.hasPrefix(previous) || previous.hasPrefix(comparable))
        if !related { searchSuggestions = [] }

        if let cached = placeService.cachedResults(query: query, region: region) {
            searchResults = PlaceSearchService.merge(
                local: placeService.directoryMatches(query: query),
                network: cached
            )
            searchError = nil
            isSearching = false
            return
        }

        let local = placeService.directoryMatches(query: query)
        let retained = related
            ? searchResults.filter { PlaceSearchText.matches($0.name + " " + $0.subtitle, query: query) }
            : []
        searchResults = retained.isEmpty ? local : retained
        searchError = nil
        isSearching = true

        searchTask = Task { [weak self] in
            if !immediate && query.count > 2 {
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            }
            do {
                guard let self else { return }
                let results = try await self.placeService.search(query: query, region: region)
                guard !Task.isCancelled, self.searchGeneration == generation else { return }
                self.searchResults = PlaceSearchService.merge(local: local, network: results)
                self.searchError = nil
                self.isSearching = false
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled, self.searchGeneration == generation else { return }
                self.searchError = "Place search failed. \(error.localizedDescription)"
                self.isSearching = false
            }
        }
    }

    /// Resolves an autocomplete completion into a coordinate-backed place.
    /// Called from a tap only; completion requests are much cheaper than a
    /// fresh natural-language search.
    func resolveSuggestion(_ suggestion: PlaceSuggestion) async -> PlaceResult? {
        let token = UUID()
        resolveToken = token
        resolvingSuggestionID = suggestion.id
        defer { if resolveToken == token { resolvingSuggestionID = nil } }
        do {
            let place = try await placeService.resolve(suggestion)
            guard resolveToken == token, !Task.isCancelled else { return nil }
            guard let place else {
                searchError = "That place could not be opened. Try another result."
                return nil
            }
            return place
        } catch is CancellationError {
            return nil
        } catch {
            guard resolveToken == token, !Task.isCancelled else { return nil }
            searchError = "Place search failed. \(error.localizedDescription)"
            return nil
        }
    }

    func selectPlace(_ place: PlaceResult) {
        invalidateRouteRequests()
        selectedPlace = place
        searchQuery = place.name
        activeRoute = nil
        remember(place)
    }

    @discardableResult
    func selectOrigin(_ origin: JourneyOrigin) -> Bool {
        guard journeyOrigin != origin else { return false }
        invalidateRouteRequests()
        journeyOrigin = origin
        activeRoute = nil
        // Only explicitly selected named places enter the existing recent
        // searches list. Never save a GPS coordinate or map-center snapshot.
        if case .place(let place) = origin { remember(place) }
        return true
    }

    private func remember(_ place: PlaceResult) {
        recentPlaces.removeAll { $0.id == place.id }
        recentPlaces.insert(place, at: 0)
        if recentPlaces.count > 5 { recentPlaces.removeLast(recentPlaces.count - 5) }
        if let data = try? JSONEncoder().encode(recentPlaces) {
            preferences.set(data, forKey: Self.recentPlacesKey)
        }
    }

    private func invalidateRouteRequests() {
        routeTask?.cancel()
        routeTask = nil
        routeGeneration &+= 1
        suggestions = []
        routeError = nil
        isLoadingRoutes = false
    }

    func loadRoutes(currentLocation: Coordinate?) {
        invalidateRouteRequests()
        guard let selectedPlace else { return }
        guard let origin = journeyOrigin.coordinate(currentLocation: currentLocation) else {
            routeError = "Current location is unavailable. Choose a starting point or enable GPS."
            return
        }
        guard origin.location.distance(from: selectedPlace.coordinate.location) > 10 else {
            routeError = "Choose a different starting point or destination."
            return
        }
        isLoadingRoutes = true
        let mode = selectedMode
        let stepFree = avoidsLiftOutages && mode == .transit &&
            origin.inBerlin && selectedPlace.coordinate.inBerlin
        let generation = routeGeneration
        routeTask = Task { [weak self] in
            defer {
                if let self, self.routeGeneration == generation {
                    self.isLoadingRoutes = false
                }
            }
            do {
                guard let self else { return }
                let routes: [RouteSuggestion]
                if let routeLoader = self.routeLoader {
                    routes = try await routeLoader(origin, selectedPlace, mode, stepFree)
                } else if stepFree {
                    routes = try await self.transitService.stepFreeRoutes(from: origin.clCoordinate, to: selectedPlace,
                                                                           liftStatus: self.liftStatus)
                } else if mode == .transit {
                    routes = try await self.transitService.journeys(
                        from: origin.clCoordinate,
                        to: selectedPlace
                    )
                } else {
                    routes = try await self.directionsService.routes(
                        from: origin.clCoordinate,
                        to: selectedPlace,
                        mode: mode
                    )
                }
                try Task.checkCancellation()
                guard self.routeGeneration == generation else { return }
                self.suggestions = routes.sorted { $0.duration < $1.duration }
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled, self.routeGeneration == generation else { return }
                self.suggestions = []
                self.routeError = "No \(mode.title.lowercased()) routes could be loaded. \(error.localizedDescription)"
            }
        }
    }

    func showOnMap(_ route: RouteSuggestion) {
        activeRoute = route
    }

    func clearRoute() {
        invalidateRouteRequests()
        activeRoute = nil
        selectedPlace = nil
        journeyOrigin = .currentLocation
        searchQuery = ""
    }
}

extension RoutingViewModel: @preconcurrency MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let current = PlaceSearchText.normalized(currentSearchQuery)
        guard current.count >= 2,
              PlaceSearchText.normalized(completer.queryFragment) == current else { return }
        var seen = Set<String>()
        var suggestions: [PlaceSuggestion] = []
        for completion in completer.results where suggestions.count < 5 {
            let suggestion = PlaceSuggestion(completion)
            if seen.insert(suggestion.id).inserted { suggestions.append(suggestion) }
        }
        searchSuggestions = suggestions
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let current = PlaceSearchText.normalized(currentSearchQuery)
        guard PlaceSearchText.normalized(completer.queryFragment) == current else { return }
        // Autocomplete is best-effort; the full search below can still succeed.
        searchSuggestions = []
    }
}


#if DEBUG
extension RoutingViewModel {
    func seedDesignSmoke(_ screen: String) {
        guard screen == "routes" || screen == "details" else { return }
        let start = Coordinate(latitude: 52.5219, longitude: 13.4132)
        let end = Coordinate(latitude: 52.5096, longitude: 13.3760)
        let destination = PlaceResult(id: "smoke-destination", name: "Potsdamer Platz", subtitle: "Berlin", coordinate: end)
        let now = Date()
        let line = TransitLine(id: "smoke-u2", name: "U2", product: .subway, operatorName: "BVG", colorHex: "DA421E")
        let leg = RouteLeg(id: "smoke-leg", kind: .transit, title: "U2 to Potsdamer Platz", originName: "Alexanderplatz",
                           destinationName: destination.name, line: line, departure: now.addingTimeInterval(300),
                           arrival: now.addingTimeInterval(900), distance: 2500, coordinates: [start, end], instructions: [],
                           stopoverCount: 4, delay: 0, tripID: "smoke-trip")
        let route = RouteSuggestion(id: "smoke-route", mode: .transit, title: "U2", origin: start, destination: end,
                                    departure: leg.departure, arrival: leg.arrival, duration: 600, distance: 2500,
                                    walkingDistance: 180, transfers: 0, legs: [leg], coordinates: [start, end])
        selectedPlace = destination
        searchQuery = destination.name
        journeyOrigin = .mapCenter(start)
        suggestions = [route]
        if screen == "details" { activeRoute = route }
    }
}
#endif
