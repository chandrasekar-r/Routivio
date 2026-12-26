import CoreLocation
import Foundation

enum ServiceError: LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case decodingFailed
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "The service address could not be created."
        case .httpStatus(let code): return "The service returned HTTP \(code). Please try again shortly."
        case .decodingFailed: return "The service response was not in the expected format."
        case .emptyResponse: return "No information is available for this selection."
        }
    }
}

enum RadarSource: String, Sendable {
    case europe = "Transitous", vbb = "VBB", bvg = "BVG"

    var endpoint: URL {
        switch self {
        case .europe: return URL(string: "https://api.transitous.org/api/v6")!
        case .vbb: return URL(string: "https://v6.vbb.transport.rest")!
        case .bvg: return URL(string: "https://v6.bvg.transport.rest")!
        }
    }

    // The two upstream systems assign different IDs to the same trip.
    static let bvgPrefix = "bvg:"
}

struct RadarUpdate: Sendable {
    let vehicles: [Vehicle]
    let realtimeUpdatedAt: Date?
    let source: RadarSource
}

/// What the Blood RoutivioRadar module returned for one radar response.
struct RadarCoreOutcome: Sendable {
    enum Status: Sendable { case ok, stale, decodeFailed }
    let status: Status
    let updatedAt: Date?
    let vehicles: [Vehicle]
}

/// Installed by RoutivioApp. When nil (the standalone checks) TransitService uses its Swift decoder.
enum RadarCoreBridge {
    static var decode: ((String, RadarViewport, RadarSource, Date) -> RadarCoreOutcome?)?
}

actor TransitService {
    let session: URLSession
    var europeCache: EuropeWindow?
    private let baseURL = RadarSource.vbb.endpoint
    private var retryPrimaryAt: ContinuousClock.Instant?
    private let cooldown: Duration

    init(session: URLSession = .shared, cooldown: Duration = .seconds(90)) {
        self.cooldown = cooldown
        self.session = session
    }

    func radar(in viewport: RadarViewport, followingBackup: Bool = false) async throws -> RadarUpdate {
        guard viewport.intersectsServiceArea else { throw ServiceError.emptyResponse }
        if !viewport.center.inBerlin { return try await europeanRadar(viewport) }
        // Don't repeatedly pay the primary timeout, or interrupt an active
        // VBB follow session just because the cooldown has elapsed.
        let useBackup = followingBackup || (retryPrimaryAt.map { $0 > .now } ?? false)
        let order: [RadarSource] = useBackup ? [.vbb, .bvg] : [.bvg, .vbb]
        for source in order {
            try Task.checkCancellation()
            do {
                let update = try await positions(in: viewport, from: source)
                try Task.checkCancellation()
                if source == .bvg { retryPrimaryAt = nil }
                return update
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                if source == .bvg { retryPrimaryAt = .now.advanced(by: cooldown) }
                if source == order.last { throw error }
            }
        }
        throw ServiceError.emptyResponse
    }

    private func positions(in viewport: RadarViewport, from source: RadarSource) async throws -> RadarUpdate {
        let url = source.endpoint.appendingPathComponent("radar")
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "north", value: String(viewport.north)),
            URLQueryItem(name: "west", value: String(viewport.west)),
            URLQueryItem(name: "south", value: String(viewport.south)),
            URLQueryItem(name: "east", value: String(viewport.east)),
            URLQueryItem(name: "results", value: "160"),
            URLQueryItem(name: "duration", value: "30"),
            URLQueryItem(name: "frames", value: "0"),
            URLQueryItem(name: "polylines", value: "false"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "pretty", value: "false")
        ]
        let text = try await fetchText(components, cachePolicy: .reloadIgnoringLocalCacheData,
                                       timeout: source == .bvg ? 8 : 6)
        // Blood owns the decode, timestamp check and viewport clipping (Blood/RoutivioRadar).
        if let outcome = RadarCoreBridge.decode?(text, viewport, source, Date()) {
            switch outcome.status {
            case .ok:
                return RadarUpdate(vehicles: outcome.vehicles, realtimeUpdatedAt: outcome.updatedAt, source: source)
            case .stale:
                throw ServiceError.emptyResponse
            case .decodeFailed:
                throw ServiceError.decodingFailed
            }
        }
        // Fallback: the original Swift decoder (also used by the standalone checks when
        // the bridge is not installed).
        let response: RadarResponseDTO
        do {
            response = try JSONDecoder().decode(RadarResponseDTO.self, from: Data(text.utf8))
        } catch {
            throw ServiceError.decodingFailed
        }
        let timestamp = response.realtimeDataUpdatedAt.map { Date(timeIntervalSince1970: Double($0)) }
        if let timestamp, !(-300...60).contains(timestamp.timeIntervalSinceNow) {
            throw ServiceError.emptyResponse
        }
        let prefix = source == .bvg ? RadarSource.bvgPrefix : ""
        let vehicles = response.movements.compactMap { $0.vehicle(prefix: prefix) }
        if !response.movements.isEmpty && vehicles.isEmpty { throw ServiceError.decodingFailed }
        // An empty viewport is a successful read, even if every reported
        // vehicle is outside the pitched map’s visible footprint.
        return RadarUpdate(vehicles: vehicles.filter { viewport.contains($0.coordinate) },
                           realtimeUpdatedAt: timestamp, source: source)
    }

    func nearbyStops(at coordinate: CLLocationCoordinate2D) async throws -> [NearbyStop] {
        let point = Coordinate(coordinate)
        if !point.inBerlin {
            func mapped() -> [NearbyStop] {
                guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Stops") else { return [] }
                return (try? MappedStops.nearby(point,directory:folder)) ?? []
            }
            do {
                let scheduled = try await europeanStops(point)
                try Task.checkCancellation()
                return scheduled.isEmpty ? mapped() : scheduled
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                let fallback = mapped()
                guard !fallback.isEmpty else { throw error }
                return fallback
            }
        }
        var components = URLComponents(url: baseURL.appendingPathComponent("locations/nearby"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.6f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.6f", coordinate.longitude)),
            URLQueryItem(name: "results", value: "20"),
            URLQueryItem(name: "distance", value: "2000"),
            URLQueryItem(name: "stops", value: "true"),
            URLQueryItem(name: "poi", value: "false"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "pretty", value: "false")
        ]
        let response: [StopDTO] = try await fetch(components)
        var seen = Set<String>()
        return response.compactMap { $0.nearbyModel() }.filter { seen.insert($0.id).inserted }
    }

    private var boardingCache: [String: (at: Date, points: [Coordinate])] = [:]

    func busBoardingPoints(for stopID: String) async -> [Coordinate] {
        if let match = boardingCache[stopID], Date().timeIntervalSince(match.at) < 900 { return match.points }
        guard stopID.matchesVBBStationID else { return [] }
        var request = URLComponents(url: baseURL.appendingPathComponent("stops/" + stopID), resolvingAgainstBaseURL: false)
        request?.queryItems = [URLQueryItem(name: "subStops", value: "true"),
                               URLQueryItem(name: "entrances", value: "false")]
        do {
            let station: StopDTO = try await fetch(request, timeout: 5)
            let points = station.busBoardingPoints
            if boardingCache.count >= 64 { boardingCache.removeAll() }
            boardingCache[stopID] = (Date(), points)
            return points
        } catch { return [] }
    }

    func departures(stopID: String) async throws -> [Departure] {
        if stopID.hasPrefix("osm:") || stopID.hasPrefix("local:") { return [] }
        if stopID.hasPrefix("eu:") { return try await europeanDepartures(String(stopID.dropFirst(3))) }
        var components = URLComponents(
            url: baseURL.appendingPathComponent("stops/\(stopID)/departures"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "duration", value: "60"),
            URLQueryItem(name: "results", value: "40"),
            URLQueryItem(name: "remarks", value: "true"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "pretty", value: "false")
        ]
        let response: DeparturesResponseDTO = try await fetch(components, cachePolicy: .reloadIgnoringLocalCacheData)
        return response.departures.map { $0.model() }
    }

    func trip(id: String, includeRemarks: Bool = true) async throws -> TripDetails {
        if id.hasPrefix("eu:") { return try await europeanTrip(String(id.dropFirst(3))) }
        let isBVG = id.hasPrefix(RadarSource.bvgPrefix)
        let rawID = isBVG ? String(id.dropFirst(RadarSource.bvgPrefix.count)) : id
        let host = isBVG ? RadarSource.bvg.endpoint : baseURL
        guard let segment = rawID.addingPercentEncoding(withAllowedCharacters: Self.pathComponentAllowed),
              !segment.isEmpty, var components = URLComponents(url: host, resolvingAgainstBaseURL: false)
        else { throw ServiceError.invalidURL }
        components.percentEncodedPath = "/trips/" + segment
        components.queryItems = [
            URLQueryItem(name: "stopovers", value: "true"),
            URLQueryItem(name: "remarks", value: includeRemarks ? "true" : "false"),
            URLQueryItem(name: "polyline", value: "true"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "pretty", value: "false")
        ]
        let response: TripResponseDTO = try await fetch(components)
        return response.trip.model(prefix: isBVG ? RadarSource.bvgPrefix : "")
    }

    func journeys(from origin: CLLocationCoordinate2D, to destination: PlaceResult) async throws -> [RouteSuggestion] {
        let start = Coordinate(origin)
        if !start.inBerlin || !destination.coordinate.inBerlin {
            return try await europeanRoutes(start, destination.coordinate)
        }
        // VBB journey planning can take tens of seconds at peak times, while
        // Transitous usually answers in well under a second. Race both and keep
        // the first non-empty answer; the other provider stays as a fallback.
        let raced: Result<[RouteSuggestion], Error> = await withTaskGroup(of: Result<[RouteSuggestion], Error>.self) { group in
            group.addTask {
                do { return .success(try await self.europeanRoutes(start, destination.coordinate)) }
                catch { return .failure(error) }
            }
            group.addTask {
                do { return .success(try await self.vbbRoutes(from: origin, to: destination)) }
                catch { return .failure(error) }
            }
            var lastError: Error?
            var sawEmpty = false
            while let outcome = await group.next() {
                switch outcome {
                case .success(let routes):
                    if !routes.isEmpty {
                        group.cancelAll()
                        return .success(routes)
                    }
                    sawEmpty = true
                case .failure(let error):
                    lastError = error
                }
            }
            if Task.isCancelled { return .failure(CancellationError()) }
            if sawEmpty { return .success([]) }
            return .failure(lastError ?? ServiceError.emptyResponse)
        }
        return try raced.get()
    }

    func stepFreeRoutes(from origin: CLLocationCoordinate2D, to destination: PlaceResult,
                        liftStatus: LiftStatus) async throws -> [RouteSuggestion] {
        guard Coordinate(origin).inBerlin, destination.coordinate.inBerlin else { return [] }
        async let outages = liftStatus.allOutages()
        let response = try await requestVBBRoutes(from: origin, to: destination, stepFree: true)
        let affected = Set(try await outages.map(\.stationID))
        return response.journeys.filter { $0.avoidsLiftOutages(affected) }.compactMap {
            $0.model(origin: Coordinate(origin), destination: destination.coordinate)
        }
    }

    private func vbbRoutes(from origin: CLLocationCoordinate2D, to destination: PlaceResult) async throws -> [RouteSuggestion] {
        let response = try await requestVBBRoutes(from: origin, to: destination, stepFree: false)
        return response.journeys.compactMap {
            $0.model(origin: Coordinate(origin), destination: destination.coordinate)
        }
    }

    private func requestVBBRoutes(from origin: CLLocationCoordinate2D, to destination: PlaceResult,
                                  stepFree: Bool) async throws -> JourneysResponseDTO {
        var components = URLComponents(url: baseURL.appendingPathComponent("journeys"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "from.latitude", value: String(format: "%.6f", origin.latitude)),
            URLQueryItem(name: "from.longitude", value: String(format: "%.6f", origin.longitude)),
            URLQueryItem(name: "from.address", value: "Start"),
            URLQueryItem(name: "to.latitude", value: String(format: "%.6f", destination.coordinate.latitude)),
            URLQueryItem(name: "to.longitude", value: String(format: "%.6f", destination.coordinate.longitude)),
            URLQueryItem(name: "to.address", value: destination.name),
            URLQueryItem(name: "results", value: "4"),
            URLQueryItem(name: "stopovers", value: "true"),
            URLQueryItem(name: "polylines", value: "true"),
            URLQueryItem(name: "remarks", value: "false"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "pretty", value: "false")
        ]
        if stepFree { components?.queryItems?.append(URLQueryItem(name: "accessibility", value: "complete")) }
        return try await fetch(components, cachePolicy: .reloadIgnoringLocalCacheData)
    }

    private func fetchText(_ components: URLComponents?, cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy, timeout: TimeInterval = 35) async throws -> String {
        guard let url = components?.url else { throw ServiceError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: cachePolicy, timeoutInterval: timeout)
        request.setValue("Routivio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ServiceError.httpStatus(http.statusCode)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func fetch<T: Decodable>(_ components: URLComponents?, cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy, timeout: TimeInterval = 35) async throws -> T {
        let text = try await fetchText(components, cachePolicy: cachePolicy, timeout: timeout)
        do {
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        } catch {
            throw ServiceError.decodingFailed
        }
    }

    private static let pathComponentAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
}

struct WeatherService: Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func currentWeather(at coordinate: CLLocationCoordinate2D) async throws -> Weather {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.5f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.5f", coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,is_day"),
            URLQueryItem(name: "temperature_unit", value: "celsius"),
            URLQueryItem(name: "timeformat", value: "unixtime")
        ]
        guard let url = components?.url else { throw ServiceError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("Routivio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ServiceError.httpStatus(http.statusCode)
        }
        do {
            let response = try JSONDecoder().decode(WeatherResponseDTO.self, from: data)
            let reading = response.current.model()
            guard response.units.temperature == "°C", let time = reading.observedAt,
                  (-1800...300).contains(time.timeIntervalSinceNow) else { throw ServiceError.decodingFailed }
            return reading
        } catch {
            throw ServiceError.decodingFailed
        }
    }
}
