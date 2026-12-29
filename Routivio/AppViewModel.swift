import ActivityKit
import Combine
import CoreLocation
import Foundation
import MapKit
import SwiftUI
import WidgetKit

@MainActor
final class AppViewModel: ObservableObject {
    private let saved = SavedTransit(defaults: SavedTransit.shared ?? .standard)
    @Published private(set) var savedStops: [NearbyStop] = []
    @Published private(set) var savedLines: [TransitLine] = []
    @Published private(set) var cachedDeparturesAt: Date?
    let liftStatus = LiftStatus()

    func toggleSavedStop(_ stop: NearbyStop) {
        savedStops = SavedTransit.toggled(stop, in: savedStops)
        saved.write(savedStops, key: SavedTransit.Kind.stops.rawValue)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func toggleSavedLine(_ line: TransitLine) {
        savedLines = SavedTransit.toggled(line, in: savedLines)
        saved.write(savedLines, key: SavedTransit.Kind.lines.rawValue)
    }

    func openSavedStop(id: String) {
        if let stop = savedStops.first(where: { $0.id == id }) { openStop(stop) }
    }

    @Published private(set) var mapCity = "Transit map"
    private var cityTask: Task<Void, Never>?
    private var cityCenter: Coordinate?
    private var cityAnchor: Coordinate?
    private var cityCache: [(point: Coordinate, name: String)] = []

    @Published private(set) var vehicles: [Vehicle] = []
    @Published private(set) var radarSource: RadarSource = .bvg
    @Published private(set) var feedState: FeedState = .idle
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var realtimeUpdatedAt: Date?
    @Published private(set) var weather: Weather?
    @Published private(set) var nearbyStops: [NearbyStop] = []
    @Published private(set) var gpsStops: [NearbyStop] = []
    private var gpsStopsAnchor: CLLocationCoordinate2D?
    private var gpsStopsRequestedAt: Date?
    private var gpsStopsTask: Task<Void, Never>?

    var mapNearbyStops: [NearbyStop] {
        isFollowingUser || nearbyStops.isEmpty ? gpsStops : nearbyStops
    }

    func loadGPSStops(at coordinate: CLLocationCoordinate2D) {
        guard showsNearbyStops, Coordinate(coordinate).validTransitPoint else { return }
        let now = Date()
        if let anchor = gpsStopsAnchor, let previous = gpsStopsRequestedAt,
           anchor.distance(to: coordinate) < 300, now.timeIntervalSince(previous) < 120 { return }
        if let anchor = gpsStopsAnchor, anchor.distance(to: coordinate) >= 300 { gpsStops = [] }
        gpsStopsAnchor = coordinate
        gpsStopsRequestedAt = now
        gpsStopsTask?.cancel()
        gpsStopsTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stops = try await transitService.nearbyStops(at: coordinate)
                try Task.checkCancellation()
                let origin = Coordinate(coordinate).location
                gpsStops = Array(stops.sorted {
                    $0.coordinate.location.distance(from: origin) < $1.coordinate.location.distance(from: origin)
                }.prefix(12))
                let nearbyBusStops = gpsStops.filter {
                    $0.products.contains(.bus) && $0.id.matchesVBBStationID &&
                        $0.coordinate.location.distance(from: origin) <= 650
                }.prefix(4)
                await withTaskGroup(of: (String, [Coordinate]).self) { group in
                    for stop in nearbyBusStops {
                        group.addTask { [transitService] in
                            (stop.id, await transitService.busBoardingPoints(for: stop.id))
                        }
                    }
                    for await (id, points) in group where points.count > 1 {
                        guard !Task.isCancelled,
                              let index = gpsStops.firstIndex(where: { $0.id == id }) else { continue }
                        gpsStops[index].boardingPoints = points
                    }
                }
            } catch {
                if !Task.isCancelled {
                    // Let the next location update retry sooner without replacing the live vehicle status.
                    gpsStopsRequestedAt = Date().addingTimeInterval(-90)
                }
            }
        }
    }

    @Published private(set) var departures: [Departure] = []
    /// The stop the current departures belong to, so map tags never show another stop's lines.
    @Published private(set) var departuresStopID: String?
    @Published private(set) var selectedTrip: TripDetails?
    @Published private(set) var isLoadingNearby = false
    @Published private(set) var isLoadingDepartures = false
    @Published private(set) var isLoadingTrip = false

    @Published var enabledProducts: Set<TransitProduct> = TransitProduct.berlinLocal
    @Published var selectedLineID: String?
    @Published private(set) var routeLineIDs: Set<String>?
    private var routeLineKeys: Set<String>?
    @Published var selectedVehicleID: String? {
        didSet {
            if selectedVehicleID != followedVehicleID { followedVehicleID = nil }
        }
    }
    @Published var followedVehicleID: String? {
        didSet {
            if oldValue != followedVehicleID { followMissedSince = nil }
            if oldValue != followedVehicleID { followedRailLevel = .unknown }
            if oldValue != followedVehicleID, let active = rideActivity {
                rideActivity = nil
                rideExit = nil
                rideStops = []
                Task { await active.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }
    @Published var streetFollowCamera = false
    @Published var followedRailLevel: RailLevel = .unknown
    @Published private var followMissedSince: Date?
    var followIsLastKnown: Bool { followMissedSince != nil }

    private var rideActivity: Activity<RideActivity>?
    private var rideExit: Stopover?
    private var rideStops: [Stopover] = []

    func startFollowing(_ vehicle: Vehicle, exit: Stopover?) {
        isFollowingUser = false
        followedVehicleID = vehicle.id
        if let prior = rideActivity { Task { await prior.end(nil, dismissalPolicy: .immediate) } }
        rideActivity = nil
        rideExit = exit
        rideStops = selectedTrip?.stopovers.filter { !$0.isCancelled } ?? []
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = RideActivity(line: vehicle.line.displayName, direction: vehicle.direction)
        rideActivity = try? Activity.request(attributes: attributes, content: rideContent(vehicle), pushType: nil)
    }

    private func rideContent(_ vehicle: Vehicle) -> ActivityContent<RideActivity.ContentState> {
        let count = RideProgress.stopsUntilExit(nextID: vehicle.nextStop?.stopID, exitID: rideExit?.stopID,
                                                stopIDs: rideStops.map(\.stopID))
        return ActivityContent(state: .init(nextStop: vehicle.nextStop?.name, delay: vehicle.delay,
                                             exitStop: rideExit?.name, stopsUntilExit: count),
                               staleDate: Date().addingTimeInterval(120))
    }
    @Published var selectedStopID: String?
    private var openedStop: NearbyStop?
    @Published var activeSheet: AppSheet?
    @Published var errorMessage: String?
    @Published var mapAppearance: MapAppearance = .realistic
    @Published var showsMovementPaths = true
    @Published var showsNearbyStops = true
    @Published var isFollowingUser = false
    @Published var focusCoordinate: Coordinate?
    @Published var visibleRegion = MKCoordinateRegion(
        center: .linkedBerlinView,
        span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.16)
    )

    private let transitService: TransitService
    private let weatherService: WeatherService
    private weak var locationManager: LocationManager?
    private var viewport: RadarViewport?
    private var routeArea: RadarViewport?
    private var requestID = UUID()
    private var radarTask: Task<Void, Never>?
    private var weatherArea: Coordinate?
    private var weatherToken = UUID()
    private var weatherTask: Task<Void, Never>?
    private var tripTask: Task<Void, Never>?
    private var lastWeatherCoordinate: Coordinate?
    private var lastWeatherUpdate: Date?
    private var routePathCache: [String: [Coordinate]] = [:]
    private var routePathRetryAfter: [String: Date] = [:]
    private var routePathTask: Task<Void, Never>?

    init(transitService: TransitService = TransitService(), weatherService: WeatherService = WeatherService()) {
        self.transitService = transitService
        self.weatherService = weatherService
        savedStops = saved.read([NearbyStop].self, key: SavedTransit.Kind.stops.rawValue) ?? []
        savedLines = saved.read([TransitLine].self, key: SavedTransit.Kind.lines.rawValue) ?? []
    }

    var displayedVehicles: [Vehicle] {
        vehicles.filter { vehicle in
            guard selectedLineID == nil || selectedLineID == vehicle.line.id else { return false }
            // A chosen route is an explicit lens: show the lines it uses even
            // when that mode is toggled off, since a route may mix modes.
            if routeLineIDs != nil { return isOnActiveRoute(vehicle.line) }
            return enabledProducts.contains(vehicle.line.product)
        }
    }

    /// VBB radar and Transitous describe the same line with different IDs
    /// (`de-vbb-…` vs `eu:SUBWAY:U2`), so a route also matches by name + mode.
    private func isOnActiveRoute(_ line: TransitLine) -> Bool {
        RouteLineMatcher.matches(line: line, ids: routeLineIDs ?? [], keys: routeLineKeys ?? [])
    }

    var mapVehicles: [Vehicle] { displayedVehicles }

    var activeLines: [TransitLine] {
        var lines: [String: TransitLine] = [:]
        for vehicle in vehicles where enabledProducts.contains(vehicle.line.product) {
            lines[vehicle.line.id] = vehicle.line
        }
        return lines.values.sorted {
            if $0.product == $1.product {
                return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
            return $0.product.title < $1.product.title
        }
    }

    var movementPaths: [VehiclePath] {
        guard showsMovementPaths else { return [] }
        var seenPaths = Set<[Coordinate]>()
        return mapVehicles.compactMap { vehicle in
            guard vehicle.movementPath.count >= 2,
                  seenPaths.insert(vehicle.movementPath).inserted else { return nil }
            // Draw only unique road geometries in the viewport. Opposite directions
            // and route variants retain their own paths instead of sharing a line.
            return VehiclePath(
                id: vehicle.id,
                lineName: vehicle.line.displayName,
                product: vehicle.line.product,
                colorHex: vehicle.line.colorHex,
                coordinates: vehicle.movementPath
            )
        }
    }

    var selectedVehicle: Vehicle? {
        guard let selectedVehicleID else { return nil }
        return vehicles.first { $0.id == selectedVehicleID }
    }

    var selectedStop: NearbyStop? {
        guard let selectedStopID else { return nil }
        if openedStop?.id == selectedStopID { return openedStop }
        return nearbyStops.first { $0.id == selectedStopID }
            ?? gpsStops.first { $0.id == selectedStopID }
            ?? savedStops.first { $0.id == selectedStopID }
    }

    func vehicleCount(for line: TransitLine) -> Int {
        vehicles.count { $0.line.id == line.id }
    }

    func start(location: LocationManager) {
        locationManager = location
        location.start()
        if radarTask == nil { restartRadar() }
        if viewport != nil { scheduleWeather() }
        if let cityCenter { updateCity(at:cityCenter) }
    }

    // Use the center of the unobstructed map, even while GPS is elsewhere.
    func updateCity(at center: Coordinate) {
        guard CLLocationCoordinate2DIsValid(center.clCoordinate) else { return }
        cityCenter = center
        guard locationManager != nil else { return }
        if let cityAnchor, cityAnchor.location.distance(from:center.location) < 150 { return }
        cityTask?.cancel()
        if let hit = cityCache.last(where: { $0.point.location.distance(from:center.location) < 150 }) {
            cityAnchor = hit.point
            mapCity = hit.name
            return
        }
        if let cityAnchor, cityAnchor.location.distance(from:center.location) > 4000 {
            mapCity = "Transit map"
        }
        cityAnchor = center
        cityTask = Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(650))
                for delay in [0, 5, 30] {
                    if delay > 0 { try await Task.sleep(for:.seconds(delay)) }
                    let name = try? await Self.cityName(at:center.location)
                    try Task.checkCancellation()
                    guard let self else { return }
                    if let name, !name.isEmpty {
                        self.mapCity = name
                        self.cityCache.append((center,name))
                        if self.cityCache.count > 40 { self.cityCache.removeFirst() }
                        return
                    }
                    self.mapCity = "Transit map"
                }
                self?.cityAnchor = nil
            } catch { return }
        }
    }

    private static func cityName(at location: CLLocation) async throws -> String? {
        if #available(iOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location:location) else { return nil }
            let address = try await request.mapItems.first?.addressRepresentations
            return address?.cityName ?? address?.regionName
        }
        let place = try await CLGeocoder().reverseGeocodeLocation(location).first
        return place?.locality ?? place?.subAdministrativeArea ?? place?.administrativeArea ?? place?.country
    }

    private func scheduleWeather() {
        let center = Coordinate(visibleRegion.center)
        if let area = weatherArea, weatherTask != nil,
           area.clCoordinate.distance(to:center.clCoordinate) < 1000 { return }
        weatherArea = center
        weatherTask?.cancel()
        weatherToken = UUID()
        weather = nil
        weatherTask = Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(450))
                while !Task.isCancelled {
                    await self?.refreshWeatherIfNeeded(force:true)
                    let delay = self?.weather == nil ? 60 : 600
                    try await Task.sleep(for:.seconds(delay))
                }
            } catch { return }
        }
    }

    private var customizedModes = false

    var radarLabel: String {
        if let area = radarViewport, !area.intersectsServiceArea {
            return area.tooWide ? "Zoom in for transit" : "Move the map to a valid area"
        }
        if feedState != .live { return feedState.title }
        if radarSource == .europe { return vehicles.isEmpty ? "No trips here" : "Estimated" }
        return "Live " + radarSource.rawValue
    }

    /// While a route is chosen, radar polls the route's own footprint so its
    /// live vehicles stay visible even when the fitted 3D map is too wide.
    private var radarViewport: RadarViewport? {
        if let routeArea { return routeArea }
        guard let id = followedVehicleID, let vehicle = vehicles.first(where: { $0.id == id }),
              let viewport else { return viewport }
        if viewport.center.inBerlin != vehicle.coordinate.inBerlin { return viewport }
        return viewport.coveringFollowFix(vehicle.coordinate)
    }

    var europeanMap: Bool { radarViewport.map { $0.intersectsServiceArea && !$0.center.inBerlin } ?? false }

    func updateViewport(_ area: RadarViewport) {
        if DesignSmoke.screen != nil { return }
        guard viewport != area else { return }
        let initial = viewport == nil
        if routeArea != nil {
            // A chosen route owns the radar footprint (see filterToRoute).
            // Keep recording the screen viewport for when the route clears.
            viewport = area
            if !customizedModes {
                let modes = area.center.inBerlin ? TransitProduct.berlinLocal : Set(TransitProduct.allCases).subtracting([.unknown])
                if enabledProducts != modes { enabledProducts = modes }
            }
            if locationManager != nil { scheduleWeather() }
            return
        }
        if viewport?.center.inBerlin != area.center.inBerlin ||
            (!area.intersectsServiceArea && followedVehicleID == nil) {
            vehicles = []
            selectedLineID = nil
            followedVehicleID = nil
            feedState = .idle
            lastUpdated = nil
            errorMessage = nil
        }
        if !customizedModes {
            let modes = area.center.inBerlin ? TransitProduct.berlinLocal : Set(TransitProduct.allCases).subtracting([.unknown])
            if enabledProducts != modes { enabledProducts = modes }
        }
        viewport = area
        if locationManager != nil { scheduleWeather() }
        if vehicles.contains(where: { $0.id != followedVehicleID && !area.contains($0.coordinate) }) {
            vehicles.removeAll { $0.id != followedVehicleID && !area.contains($0.coordinate) }
        }
        // A tracking camera never settles. Keep the poll alive and use
        // the latest footprint on each request and again on receipt.
        if followedVehicleID != nil, radarTask != nil, radarViewport?.intersectsServiceArea == true { return }
        if !area.intersectsServiceArea {
            feedState = .idle
            errorMessage = nil
            lastUpdated = nil
        }
        restartRadar(immediate:initial)
    }

    private func restartRadar(immediate:Bool = true) {
        radarTask?.cancel()
        radarTask = nil
        requestID = UUID()
        guard locationManager != nil, radarViewport?.intersectsServiceArea == true else { return }
        radarTask = Task { [weak self] in
            do {
                if !immediate { try await Task.sleep(for:.milliseconds(self?.europeanMap == true ? 650 : 240)) }
                var backoff = 5
                while !Task.isCancelled {
                    let next = ContinuousClock.now.advanced(by: .seconds(5))
                    await self?.refreshRadar()
                    if case .stale = self?.feedState {
                        try await Task.sleep(for:.seconds(backoff))
                        backoff = min(30, backoff*2)
                    } else {
                        backoff = 5
                        let retry = ContinuousClock.now.advanced(by: .seconds(1))
                        var wake = max(next, retry)
                        // A timed segment can finish between polls. Reevaluate the
                        // cached timetable as it ends so the next leg starts on time.
                        if self?.radarSource == .europe,
                           let end = self?.vehicles.compactMap({ $0.segmentTime?.end }).min() {
                            let remaining = max(0.01, end.timeIntervalSinceNow)
                            wake = min(wake, ContinuousClock.now.advanced(by: .seconds(remaining)))
                        }
                        try await Task.sleep(until: wake, clock: .continuous)
                    }
                }
            } catch { return }
        }
    }

    func stop() {
        gpsStopsTask?.cancel()
        gpsStopsTask = nil
        gpsStopsRequestedAt = nil
        cityTask?.cancel()
        cityTask = nil
        cityAnchor = nil
        requestID = UUID()
        radarTask?.cancel()
        weatherTask?.cancel()
        tripTask?.cancel()
        routePathTask?.cancel()
        radarTask = nil
        weatherTask = nil
        weatherToken = UUID()
        tripTask = nil
        routePathTask = nil
        locationManager?.stop()
        locationManager = nil
        isFollowingUser = false
    }

    func refreshAll() async {
        async let radar: () = refreshRadar(forcePaths: true)
        async let weather: () = refreshWeatherIfNeeded(force: true)
        _ = await (radar, weather)
    }

    func refreshRadar(forcePaths: Bool = false) async {
        guard let viewport = radarViewport, viewport.intersectsServiceArea else { return }
        let token = UUID()
        requestID = token
        if vehicles.isEmpty && errorMessage == nil { feedState = .loading }
        do {
            let tracking = followedVehicleID != nil && radarSource == .vbb
            let result = try await transitService.radar(in: viewport, followingBackup: tracking)
            guard requestID == token else { return }
            try Task.checkCancellation()
            if radarSource != result.source {
                routePathTask?.cancel()
                radarSource = result.source
            }
            let previousPaths = Dictionary(vehicles.map { ($0.id, $0.movementPath) }, uniquingKeysWith: { first, _ in first })
            let currentArea = routeArea ?? self.viewport ?? viewport
            var updatedVehicles = result.vehicles.filter {
                $0.id == followedVehicleID || (currentArea.intersectsServiceArea && currentArea.contains($0.coordinate))
            }.map { vehicle -> Vehicle in
                var vehicle = vehicle
                if vehicle.movementPath.count >= 2 { return vehicle }
                vehicle.movementPath = routePathCache[vehicle.id] ?? previousPaths[vehicle.id] ?? []
                return vehicle
            }
            if let id = followedVehicleID, !updatedVehicles.contains(where: { $0.id == id }),
               let lastFix = vehicles.first(where: { $0.id == id }) {
                // A view change or a partial feed can briefly omit the followed
                // trip. Keep the same motor and its current route until the
                // feed recovers or the hold expires.
                let now = Date()
                if followMissedSince == nil { followMissedSince = now }
                if let missed = followMissedSince, now.timeIntervalSince(missed) < 25 {
                    updatedVehicles.append(lastFix)
                }
            } else {
                followMissedSince = nil
            }
            let ids = Set(updatedVehicles.map(\.id))
            routePathCache = routePathCache.filter { ids.contains($0.key) }
            routePathRetryAfter = routePathRetryAfter.filter { ids.contains($0.key) }
            vehicles = updatedVehicles
            if let activity = rideActivity, let vehicle = updatedVehicles.first(where: { $0.id == followedVehicleID }) {
                let content = rideContent(vehicle)
                Task { await activity.update(content) }
            }
            lastUpdated = Date()
            realtimeUpdatedAt = result.realtimeUpdatedAt
            feedState = .live
            errorMessage = nil
            if result.source != .europe { scheduleRoutePathUpdates(force: forcePaths) }
        } catch is CancellationError {
            return
        } catch {
            guard requestID == token, !Task.isCancelled else { return }
            let message: String
            if !viewport.center.inBerlin {
                message = "Transitous is unavailable. " + error.localizedDescription
            } else if case ServiceError.httpStatus(503) = error {
                message = "Both vehicle feeds are unavailable."
            } else if (error as? URLError)?.code == .timedOut {
                message = "Neither vehicle feed responded successfully."
            } else {
                message = error.localizedDescription
            }
            feedState = .stale(message)
            errorMessage = message + (vehicles.isEmpty ? " Retrying automatically." : " Showing last known positions.")
        }
    }

    /// Trip polylines contain the actual road geometry; radar only supplies fixes.
    /// Hydrate a small visible batch at a time so path loading never blocks live updates.
    private func scheduleRoutePathUpdates(force: Bool) {
        guard routePathTask == nil else { return }
        let now = Date()
        let candidates = mapVehicles.filter { vehicle in
            guard !force else { return true }
            guard vehicle.movementPath.count < 2 else { return false }
            return routePathRetryAfter[vehicle.id].map { $0 <= now } ?? true
        }
        let selectedVehicleID = self.selectedVehicleID
        let selectedLineID = self.selectedLineID
        let routeLineIDs = self.routeLineIDs
        let routeLineKeys = self.routeLineKeys
        let batch = candidates.sorted { lhs, rhs in
            func priority(_ vehicle: Vehicle) -> Int {
                if vehicle.id == selectedVehicleID { return 0 }
                if vehicle.line.id == selectedLineID { return 1 }
                if RouteLineMatcher.matches(line: vehicle.line,
                                             ids: routeLineIDs ?? [], keys: routeLineKeys ?? []) { return 2 }
                return 3
            }
            return priority(lhs) < priority(rhs)
        }.prefix(5)
        guard !batch.isEmpty else { return }

        routePathTask = Task { [weak self] in
            defer { self?.routePathTask = nil }
            var resolvedPaths: [String: [Coordinate]] = [:]
            for vehicle in batch {
                guard let self, !Task.isCancelled else { return }
                guard self.mapVehicles.contains(where: { $0.id == vehicle.id }) else { continue }
                do {
                    let trip = try await self.transitService.trip(id: vehicle.id, includeRemarks: false)
                    try Task.checkCancellation()
                    guard trip.path.count >= 2 else { continue }
                    resolvedPaths[vehicle.id] = trip.path
                    self.routePathCache[vehicle.id] = trip.path
                    self.routePathRetryAfter.removeValue(forKey: vehicle.id)
                } catch {
                    if !Task.isCancelled {
                        self.routePathRetryAfter[vehicle.id] = Date().addingTimeInterval(60)
                    }
                }
            }
            guard let self, !Task.isCancelled, !resolvedPaths.isEmpty else { return }
            self.vehicles = self.vehicles.map { vehicle in
                guard let path = resolvedPaths[vehicle.id] else { return vehicle }
                var updated = vehicle
                updated.movementPath = path
                return updated
            }
        }
    }

    func refreshWeatherIfNeeded(force: Bool = false) async {
        let coordinate = Coordinate(visibleRegion.center)
        if !force, let lastWeatherCoordinate, let lastWeatherUpdate,
           Date().timeIntervalSince(lastWeatherUpdate) < 600,
           lastWeatherCoordinate.clCoordinate.distance(to: coordinate.clCoordinate) < 5_000 {
            return
        }
        let token = UUID()
        weatherToken = token
        do {
            let reading = try await weatherService.currentWeather(at: coordinate.clCoordinate)
            guard token == weatherToken, !Task.isCancelled else { return }
            weather = reading
            lastWeatherCoordinate = coordinate
            lastWeatherUpdate = Date()
        } catch is CancellationError {
            return
        } catch {
            guard token == weatherToken else { return }
            if Date().timeIntervalSince(weather?.observedAt ?? .distantPast) > 1800 { weather = nil }
        }
    }

    func toggleProduct(_ product: TransitProduct) {
        customizedModes = true
        if enabledProducts.contains(product) {
            if enabledProducts.count > 1 { enabledProducts.remove(product) }
        } else {
            enabledProducts.insert(product)
        }
        if let selectedLineID, !activeLines.contains(where: { $0.id == selectedLineID }) {
            self.selectedLineID = nil
        }
    }

    func filterToRoute(_ route: RouteSuggestion?) {
        guard let route else {
            routeLineIDs = nil
            routeLineKeys = nil
            routeArea = nil
            if viewport?.intersectsServiceArea != true {
                vehicles = []
                feedState = .idle
                lastUpdated = nil
            }
            restartRadar()
            return
        }
        let lines = route.legs.compactMap { leg in
            leg.kind == .transit ? leg.line : nil
        }
        routeLineIDs = Set(lines.map(\.id))
        routeLineKeys = RouteLineMatcher.keys(for: lines)
        routeArea = RadarViewport.aroundRoute(route)
        selectedLineID = nil
        selectedVehicleID = nil
        selectedTrip = nil
        tripTask?.cancel()
        isLoadingTrip = false
        errorMessage = nil
        restartRadar(immediate: true)
    }

    func selectLine(_ line: TransitLine?) {
        selectedLineID = line?.id
        selectedVehicleID = nil
        selectedTrip = nil
        // The map frames the whole line (LineFocus) when selectedLineID changes.
    }

    func openVehicle(id: String) {
        selectedVehicleID = id
        activeSheet = .vehicle(id)
        loadTrip(id: id)
    }

    func loadTrip(id: String) {
        tripTask?.cancel()
        isLoadingTrip = true
        selectedTrip = nil
        tripTask = Task { [weak self] in
            defer { self?.isLoadingTrip = false }
            do {
                guard let self else { return }
                let trip = try await self.transitService.trip(id: id)
                try Task.checkCancellation()
                if trip.path.count >= 2, !id.hasPrefix("eu:") {
                    self.routePathCache[id] = trip.path
                    if let index = self.vehicles.firstIndex(where: { $0.id == id }) {
                        self.vehicles[index].movementPath = trip.path
                    }
                }
                self.selectedTrip = trip
            } catch is CancellationError {
                return
            } catch {
                self?.errorMessage = "Trip details could not be loaded. \(error.localizedDescription)"
            }
        }
    }

    func closeSheet() {
        activeSheet = nil
        selectedVehicleID = nil
        selectedStopID = nil
        openedStop = nil
        selectedTrip = nil
        tripTask?.cancel()
    }

    func loadNearby(at coordinate: CLLocationCoordinate2D) async {
        isLoadingNearby = true
        defer { isLoadingNearby = false }
        do {
            nearbyStops = try await transitService.nearbyStops(at: coordinate)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = "Nearby stops could not be loaded. \(error.localizedDescription)"
        }
    }

    func openStop(_ stop: NearbyStop) {
        openedStop = stop
        selectedStopID = stop.id
        activeSheet = .stop(stop.id)
    }

    func loadDepartures(stopID: String) async {
        let request = UUID()
        departureRequest = request
        isLoadingDepartures = true
        cachedDeparturesAt = nil
        departures = []
        departuresStopID = nil
        defer { if departureRequest == request { isLoadingDepartures = false } }
        let key = DepartureSnapshot.key(stopID)
        do {
            let rows = try await transitService.departures(stopID: stopID)
            guard departureRequest == request, selectedStopID == stopID, !Task.isCancelled else { return }
            departures = rows
            departuresStopID = stopID
            if !stopID.hasPrefix("osm:") && !stopID.hasPrefix("local:") {
                saved.write(DepartureSnapshot(fetchedAt: Date(), rows: rows), key: key)
            }
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard departureRequest == request, selectedStopID == stopID, !Task.isCancelled else { return }
            if let snapshot = saved.read(DepartureSnapshot.self, key: key),
               Date().timeIntervalSince(snapshot.fetchedAt) < 3600 {
                departures = snapshot.upcoming(at: Date())
                departuresStopID = stopID
                cachedDeparturesAt = snapshot.fetchedAt
                errorMessage = nil
            } else {
                errorMessage = "Departures could not be loaded. \(error.localizedDescription)"
            }
        }
    }

    private var departureRequest = UUID()

    func focusOnSelectedTrip() {
        if let coordinate = selectedVehicle?.coordinate ?? selectedTrip?.currentLocation ?? selectedTrip?.path.first {
            focusCoordinate = coordinate
        }
        // Dismiss the sheet but preserve the selected trip and its full map path.
        activeSheet = nil
        selectedStopID = nil
    }
}

private extension CLLocationCoordinate2D {
    func distance(to other: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}


#if DEBUG
extension AppViewModel {
    // Deterministic UI smoke fixtures; never active in a release build.
    func seedDesignSmoke(_ screen: String) {
        let start = Coordinate(latitude: 52.5219, longitude: 13.4132)
        let end = Coordinate(latitude: 52.5096, longitude: 13.3760)
        let now = Date()
        let line = TransitLine(id: "smoke-u2", name: "U2", product: .subway, operatorName: "BVG", colorHex: "DA421E")
        let stop = NearbyStop(id: "smoke-stop", name: "Alexanderplatz", coordinate: start, distance: 180, products: [.subway])
        let next = Stopover(id: "smoke-next", stopID: stop.id, name: stop.name, coordinate: start,
                            arrival: now.addingTimeInterval(240), plannedArrival: nil,
                            departure: now.addingTimeInterval(300), plannedDeparture: nil,
                            arrivalDelay: 0, departureDelay: 0, platform: "2")
        let vehicle = Vehicle(id: "smoke-trip", line: line, direction: "Potsdamer Platz", coordinate: start,
                              nextStopovers: [next], movementPath: [start, end])
        mapCity = "Berlin"
        feedState = .live
        lastUpdated = now
        weather = Weather(temperature: 7, apparentTemperature: 5, weatherCode: 3, windSpeed: 5, isDay: true, observedAt: now)
        vehicles = screen == "empty" ? [] : Array(0..<8).map { index in
            index == 0 ? vehicle : Vehicle(id: "smoke-trip-\(index)", line: line, direction: vehicle.direction,
                                           coordinate: start, nextStopovers: [next], movementPath: [start, end])
        }
        nearbyStops = [stop]
        gpsStops = [stop]
        departures = [Departure(id: "smoke-departure", tripID: vehicle.id, line: line, direction: vehicle.direction,
                                when: next.departure, plannedWhen: next.departure, delay: 0, platform: "2")]
        departuresStopID = stop.id
        selectedTrip = TripDetails(id: vehicle.id, line: line, direction: vehicle.direction,
                                   stopovers: [next], path: [start, end], currentLocation: start)
        switch screen {
        case "search": activeSheet = .search
        case "origin": activeSheet = .originSearch(returnTo: .search)
        case "routes": activeSheet = .routes
        case "details": activeSheet = .routeDetails
        case "nearby": activeSheet = .nearby
        case "departures": selectedStopID = stop.id; activeSheet = .stop(stop.id)
        case "lines": activeSheet = .lines
        case "trip": selectedVehicleID = vehicle.id; activeSheet = .vehicle(vehicle.id)
        case "follow": selectedVehicleID = vehicle.id; followedVehicleID = vehicle.id
        default: break
        }
    }
}
#endif
