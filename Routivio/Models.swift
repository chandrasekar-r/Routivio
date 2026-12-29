import CoreLocation
import Foundation

struct Coordinate: Hashable, Codable, Sendable {
    let latitude: Double
    let longitude: Double

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

enum TransitProduct: String, Codable, CaseIterable, Identifiable, Sendable {
    case suburban, subway, tram, bus, ferry, regional, express, unknown

    var id: String { rawValue }

    static let berlinLocal: Set<TransitProduct> = [.suburban, .subway, .tram, .bus, .ferry]

    var title: String {
        switch self {
        case .suburban: return "S-Bahn"
        case .subway: return "U-Bahn"
        case .tram: return "Tram"
        case .bus: return "Bus"
        case .ferry: return "Ferry"
        case .regional: return "Regional"
        case .express: return "Express"
        case .unknown: return "Other"
        }
    }

    var symbol: String {
        switch self {
        case .suburban, .regional, .express: return "train.side.front.car"
        case .subway: return "tram.fill.tunnel"
        case .tram: return "tram.fill"
        case .bus: return "bus.fill"
        case .ferry: return "ferry.fill"
        case .unknown: return "point.topleft.down.to.point.bottomright.curvepath.fill"
        }
    }

    var mapIconName: String {
        switch self {
        case .suburban, .regional, .express: return "TransportSBahn3D"
        case .subway: return "TransportUBahn3D"
        case .tram: return "TransportTram3D"
        case .bus: return "TransportBus3D"
        case .ferry: return "TransportFerry3D"
        case .unknown: return "TransportBus3D"
        }
    }

    init(apiValue: String?) {
        self = TransitProduct(rawValue: apiValue ?? "") ?? .unknown
    }
}

struct TransitLine: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let name: String
    let product: TransitProduct
    let operatorName: String?
    let colorHex: String?

    var displayName: String { name.isEmpty ? product.title : name }
}

struct Stopover: Identifiable, Hashable, Sendable {
    let id: String
    let stopID: String
    let name: String
    let coordinate: Coordinate?
    let arrival: Date?
    let plannedArrival: Date?
    let departure: Date?
    let plannedDeparture: Date?
    let arrivalDelay: Int?
    let departureDelay: Int?
    let platform: String?

    var effectiveDate: Date? { arrival ?? departure ?? plannedArrival ?? plannedDeparture }
    var delay: Int? { arrivalDelay ?? departureDelay }
    var service = ServiceInformation()
    var isCancelled = false
    var plannedPlatform: String?
    var platformChanged: Bool { platform != nil && plannedPlatform != nil && platform != plannedPlatform }
}

struct TimedContinuation: Hashable, Sendable {
    let path: [Coordinate]
    let duration: TimeInterval
}

struct Vehicle: Identifiable, Hashable, Sendable {
    let id: String
    let line: TransitLine
    let direction: String
    var coordinate: Coordinate
    var bearing: Double? = nil
    let nextStopovers: [Stopover]
    var movementPath: [Coordinate]
    var segmentTime: DateInterval? = nil
    var continuation: TimedContinuation? = nil

    var nextStop: Stopover? { nextStopovers.first }
    var delay: Int? { nextStop?.delay }
    var service = ServiceInformation()
}

struct VehiclePath: Identifiable, Hashable, Sendable {
    let id: String
    let lineName: String
    let product: TransitProduct
    let colorHex: String?
    let coordinates: [Coordinate]
}

struct NearbyStop: Identifiable, Hashable, Sendable, Codable {
    let id: String
    var mappedLines: String? = nil
    var frequencyBoard: Bool { id.hasPrefix("local:freq") }
    var isAirport: Bool { id.hasPrefix("local:air") }
    let name: String
    let coordinate: Coordinate
    let distance: Int?
    let products: Set<TransitProduct>
    var boardingPoints: [Coordinate]?
}

struct Departure: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let tripID: String
    let line: TransitLine
    let direction: String
    let when: Date?
    let plannedWhen: Date?
    let delay: Int?
    let platform: String?

    var isLive: Bool { when != nil && !isCancelled }
    var service = ServiceInformation()
    var isCancelled = false
    var plannedPlatform: String?
    var platformChanged: Bool { platform != nil && plannedPlatform != nil && platform != plannedPlatform }
}

struct TripDetails: Identifiable, Hashable, Sendable {
    let id: String
    let line: TransitLine
    let direction: String
    let stopovers: [Stopover]
    let path: [Coordinate]
    let currentLocation: Coordinate?
    var service = ServiceInformation()
    var isCancelled = false
}

struct Weather: Hashable, Sendable {
    let temperature: Double
    let apparentTemperature: Double
    let weatherCode: Int
    let windSpeed: Double
    let isDay: Bool
    let observedAt: Date?

    var summary: String {
        switch weatherCode {
        case 0: return "Clear"
        case 1, 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorm"
        default: return "Local weather"
        }
    }

    var symbol: String {
        switch weatherCode {
        case 0: return isDay ? "sun.max.fill" : "moon.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

enum FeedState: Equatable {
    case idle
    case loading
    case live
    case stale(String)

    var title: String {
        switch self {
        case .idle: return "Connecting"
        case .loading: return "Updating"
        case .live: return "Live"
        case .stale: return "Last known"
        }
    }
}

enum MapAppearance: String, CaseIterable, Identifiable {
    case realistic, satellite, flat

    var id: String { rawValue }
    var title: String {
        switch self {
        case .realistic: return "3D Standard"
        case .satellite: return "3D Satellite"
        case .flat: return "Flat"
        }
    }

    var symbol: String {
        switch self {
        case .realistic: return "building.2.fill"
        case .satellite: return "globe.europe.africa.fill"
        case .flat: return "map.fill"
        }
    }
}

enum OriginSearchReturn: String, Hashable {
    case search, routes, routeDetails

    var page: AppSheet {
        switch self {
        case .search: return .search
        case .routes: return .routes
        case .routeDetails: return .routeDetails
        }
    }
}

enum AppSheet: Identifiable, Hashable {
    case lines
    case nearby
    case about
    case vehicle(String)
    case stop(String)
    case search
    case originSearch(returnTo: OriginSearchReturn)
    case routes
    case routeDetails

    var id: String {
        switch self {
        case .lines: return "lines"
        case .nearby: return "nearby"
        case .about: return "about"
        case .vehicle(let id): return "vehicle-\(id)"
        case .stop(let id): return "stop-\(id)"
        case .search: return "search"
        case .originSearch(let returnTo): return "origin-search-\(returnTo.rawValue)"
        case .routes: return "routes"
        case .routeDetails: return "route-details"
        }
    }
}

enum DateParser {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let standard: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        return fractional.date(from: value) ?? standard.date(from: value)
    }

    static func localDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        formatter.timeZone = .current
        return formatter.date(from: value)
    }
}

// Radar accepts a rectangle. The screen footprint can be a trapezoid
// on a pitched map, so also check each fix against its four edges.
struct RadarViewport: Equatable, Sendable {
    let corners: [Coordinate]
    let north, south, east, west: Double

    init(corners: [Coordinate]) {
        self.corners = corners
        north = (corners.map(\.latitude).max() ?? 0)
        south = (corners.map(\.latitude).min() ?? 0)
        east = (corners.map(\.longitude).max() ?? 0)
        west = (corners.map(\.longitude).min() ?? 0)
    }

    var center: Coordinate { Coordinate(latitude:(north+south)/2, longitude:(east+west)/2) }
    var tooWide: Bool { north-south > 0.12 || east-west > 0.20 }
    var intersectsServiceArea: Bool {
        north > south && east > west && !tooWide && center.validTransitPoint && west >= -180 && east <= 180
    }

    func coveringFollowFix(_ fix: Coordinate) -> RadarViewport {
        let latitudeRadius = 0.005
        let longitudeRadius = min(0.04, latitudeRadius / max(0.12, cos(fix.latitude * .pi / 180)))
        func rectangle(north: Double, south: Double, east: Double, west: Double) -> RadarViewport {
            RadarViewport(corners: [
                Coordinate(latitude: north, longitude: east),
                Coordinate(latitude: south, longitude: east),
                Coordinate(latitude: south, longitude: west),
                Coordinate(latitude: north, longitude: west)
            ])
        }
        let tracking = rectangle(north: min(90, fix.latitude + latitudeRadius),
                                 south: max(-90, fix.latitude - latitudeRadius),
                                 east: min(180, fix.longitude + longitudeRadius),
                                 west: max(-180, fix.longitude - longitudeRadius))
        guard intersectsServiceArea else { return tracking }
        let combined = rectangle(north: max(north, tracking.north), south: min(south, tracking.south),
                                 east: max(east, tracking.east), west: min(west, tracking.west))
        return combined.intersectsServiceArea ? combined : tracking
    }

    func contains(_ point: Coordinate) -> Bool {
        guard point.latitude >= south, point.latitude <= north,
              point.longitude >= west, point.longitude <= east else { return false }
        var positive = false, negative = false
        for i in corners.indices {
            let a = corners[i], b = corners[(i+1) % corners.count]
            let cross = (b.longitude-a.longitude)*(point.latitude-a.latitude)
                - (b.latitude-a.latitude)*(point.longitude-a.longitude)
            if cross > 0 { positive = true }
            if cross < 0 { negative = true }
            if positive && negative { return false }
        }
        return true
    }
}

// Local OSM extracts are a stop directory, never a source of departure times.
enum MappedStops {
    static func nearby(_ point: Coordinate, directory: URL, now: Date = Date()) throws -> [NearbyStop] {
        let index = try String(contentsOf: directory.appendingPathComponent("index.tsv"), encoding:.utf8)
        var stops: [String:NearbyStop] = [:]
        var scheduled: [NearbyStop] = []
        for row in index.split(whereSeparator: \.isNewline) {
            let item = row.split(separator:"\t")
            guard item.count == 4, let y = Double(item[1]), let x = Double(item[2]),
                  let radius = Double(item[3]),
                  point.location.distance(from:Coordinate(latitude:y,longitude:x).location) <= radius+2100 else { continue }
            let file = directory.appendingPathComponent(String(item[0]) + ".tsv")
            let text = try String(contentsOf:file,encoding:.utf8)
            let records = text.split(whereSeparator: \.isNewline)
            let frequency = item[0].hasPrefix("freq")
            var column = 5
            if frequency {
                guard let header = records.first else { continue }
                let dates = header.split(separator:"\t")
                guard let zone = dates.first.flatMap({TimeZone(identifier:String($0))}) else { continue }
                let format = DateFormatter()
                format.locale = Locale(identifier:"en_US_POSIX")
                format.timeZone = zone
                format.dateFormat = "yyyyMMdd"
                let prefix = format.string(from:now)+"="
                guard let entry = dates.first(where: { $0.hasPrefix(prefix) }),
                      let offset = Int(entry.dropFirst(prefix.count)),offset >= 0 else { continue }
                column += offset
            }
            for record in records.dropFirst(frequency ? 1 : 0) {
                let v = record.split(separator:"\t",omittingEmptySubsequences:false)
                guard v.count > column, let lat = Double(v[1]), let lon = Double(v[2]) else { continue }
                let location = Coordinate(latitude:lat,longitude:lon)
                let distance = point.location.distance(from:location.location)
                guard distance <= 2000 else { continue }
                let id = frequency || item[0].hasPrefix("air") ? "local:\(item[0]):\(v[0])" : "osm:\(item[0]):\(v[0])"
                var stop = NearbyStop(id:id,name:String(v[4]),coordinate:location,distance:Int(distance),
                                      products:[TransitProduct(apiValue:String(v[3]))])
                stop.mappedLines = String(v[column]).replacingOccurrences(of:" | ",with:"\n")
                if frequency {
                    if !v[column].isEmpty { scheduled.append(stop) }
                } else { stops[id] = stop }
            }
        }
        let candidates = scheduled.isEmpty ? Array(stops.values) : scheduled
        return Array(candidates.sorted { ($0.distance ?? 0,$0.id) < ($1.distance ?? 0,$1.id) }.prefix(40))
    }
}

struct ServiceInformation: Hashable, Sendable, Codable {
    enum Occupancy: String, Hashable, Sendable, Codable {
        case low, medium, high
        var label: String { rawValue.capitalized + " occupancy expected" }
    }
    var occupancy: Occupancy?
    var notices: [String] = []
}
