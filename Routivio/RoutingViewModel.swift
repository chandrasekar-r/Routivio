import Combine
import CoreLocation
import Foundation
import MapKit

@MainActor
final class RoutingViewModel: NSObject, ObservableObject {
    @Published var searchQuery = ""
    @Published private(set) var searchResults: [PlaceResult] = []
    @Published private(set) var searchSuggestions: [PlaceSuggestion] = []
    @Published private(set) var isSearching = false
    @Published private(set) var resolvingSuggestionID: String?
    @Published var searchError: String?
    @Published private(set) var recentPlaces: [PlaceResult] = []

    @Published var avoidsLiftOutages = false
    private let liftStatus = LiftStatus()
    @Published var selectedMode: TravelMode = .transit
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
    private var previousSearchQuery = ""
    private var resolveToken = UUID()
    private static let recentPlacesKey = "routivio.recentPlaces"

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        if let data = UserDefaults.standard.data(forKey: Self.recentPlacesKey),
           let places = try? JSONDecoder().decode([PlaceResult].self, from: data) {
            recentPlaces = Array(places.prefix(5))
        }
    }

    /// Keeps the first screen responsive while looking:
    /// - completions stream from MapKit without waiting for a debounce (Apple Maps' flow);
    /// - cached queries and bundled city matches render synchronously;
    /// - the full local search runs after a short debounce and cancels the previous request.
    func searchPlaces(region: MKCoordinateRegion, immediate: Bool = false) {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration &+= 1
        let generation = searchGeneration
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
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
            guard resolveToken == token else { return nil }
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
        selectedPlace = place
        suggestions = []
        routeError = nil
        activeRoute = nil
        remember(place)
    }

    private func remember(_ place: PlaceResult) {
        recentPlaces.removeAll { $0.id == place.id }
        recentPlaces.insert(place, at: 0)
        if recentPlaces.count > 5 { recentPlaces.removeLast(recentPlaces.count - 5) }
        if let data = try? JSONEncoder().encode(recentPlaces) {
            UserDefaults.standard.set(data, forKey: Self.recentPlacesKey)
        }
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
                if mode == .transit, let self, self.avoidsLiftOutages,
                   Coordinate(origin).inBerlin, selectedPlace.coordinate.inBerlin {
                    routes = try await self.transitService.stepFreeRoutes(from: origin, to: selectedPlace,
                                                                           liftStatus: self.liftStatus)
                } else if mode == .transit {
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
                guard !Task.isCancelled else { return }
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

extension RoutingViewModel: @preconcurrency MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let current = PlaceSearchText.normalized(searchQuery)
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
        let current = PlaceSearchText.normalized(searchQuery)
        guard PlaceSearchText.normalized(completer.queryFragment) == current else { return }
        // Autocomplete is best-effort; the full search below can still succeed.
        searchSuggestions = []
    }
}
