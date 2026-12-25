import Foundation

private struct Remark: Decodable {
    let type, code, summary, text: String?

    var occupancy: ServiceInformation.Occupancy? {
        switch code {
        case "text.occup.loc.max.11": return .low
        case "text.occup.loc.max.12": return .medium
        case "text.occup.loc.max.13": return .high
        default: return nil
        }
    }

    var notice: String? {
        guard occupancy == nil, !["OPERATOR", "text.occup."].contains(where: { code?.hasPrefix($0) == true }),
              !["local-fare-zone", "foreign-id", "stop-dhid", "stop-website", "transit-authority"].contains(type ?? "")
        else { return nil }
        let title = summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let message = body.isEmpty ? title : body
        return message.isEmpty ? nil : message
    }
}

private func serviceInformation(_ occupancy: String?, _ remarks: [Remark]?) -> ServiceInformation {
    var seen = Set<String>()
    let notices = (remarks ?? []).compactMap(\.notice).filter { seen.insert($0).inserted }
    return ServiceInformation(
        occupancy: occupancy.flatMap { ServiceInformation.Occupancy(rawValue: $0.lowercased()) }
            ?? (remarks ?? []).compactMap(\.occupancy).first,
        notices: notices
    )
}

struct RadarResponseDTO: Decodable {
    let movements: [MovementDTO]
    let realtimeDataUpdatedAt: Int?

    private enum CodingKeys: String, CodingKey {
        case movements, realtimeDataUpdatedAt
    }

    init(from decoder: Decoder) throws {
        // The radar endpoint also returns HTTP 200 with [] for an empty area.
        if let array = try? decoder.unkeyedContainer(), array.isAtEnd {
            movements = []
            realtimeDataUpdatedAt = nil
            return
        }
        let object = try decoder.container(keyedBy: CodingKeys.self)
        movements = try object.decode([MovementDTO].self, forKey: .movements)
        realtimeDataUpdatedAt = try object.decodeIfPresent(Int.self, forKey: .realtimeDataUpdatedAt)
    }
}

struct MovementDTO: Decodable {
    private let occupancy: String?
    private let remarks: [Remark]?
    let direction: String?
    let tripId: String
    let line: LineDTO
    let location: LocationDTO?
    let nextStopovers: [StopoverDTO]?
    let polyline: FeatureCollectionDTO?

    func vehicle(prefix: String = "") -> Vehicle? {
        guard let location else { return nil }
        return Vehicle(
            id: prefix + tripId,
            line: line.model(),
            direction: direction ?? "Direction unavailable",
            coordinate: location.coordinate(),
            nextStopovers: (nextStopovers ?? []).compactMap { $0.model() },
            movementPath: polyline?.coordinates() ?? [],
            service: serviceInformation(occupancy, remarks)
        )
    }
}

struct LineDTO: Decodable {
    let id: String
    let name: String?
    let product: String?
    let productName: String?
    let `operator`: OperatorDTO?
    let color: LineColorDTO?

    func model() -> TransitLine {
        TransitLine(
            id: id,
            name: name ?? productName ?? "Route",
            product: TransitProduct(apiValue: product),
            operatorName: `operator`?.name,
            colorHex: color?.bg
        )
    }
}

struct OperatorDTO: Decodable {
    let name: String?
}

struct LineColorDTO: Decodable {
    let bg: String?
}

struct LocationDTO: Decodable {
    let latitude: Double
    let longitude: Double

    func coordinate() -> Coordinate {
        Coordinate(latitude: latitude, longitude: longitude)
    }
}

struct StopDTO: Decodable {
    struct ParentStation: Decodable { let id: String }

    let station: ParentStation?
    let stops: [StopDTO]?
    let id: String
    let name: String
    let location: LocationDTO?
    let distance: Int?
    let products: [String: Bool]?

    var busBoardingPoints: [Coordinate] {
        let points = (stops ?? []).compactMap { child -> Coordinate? in
            guard child.products?["bus"] != false, let point = child.location?.coordinate(),
                  point.validTransitPoint else { return nil }
            return point
        }
        var unique: [Coordinate] = []
        for point in points where !unique.contains(where: { $0.location.distance(from: point.location) < 3 }) {
            unique.append(point)
        }
        return unique
    }

    func nearbyModel() -> NearbyStop? {
        guard let location else { return nil }
        let enabled = products?.compactMap { key, value in
            value ? TransitProduct(apiValue: key) : nil
        } ?? []
        return NearbyStop(
            id: station?.id ?? id,
            name: name,
            coordinate: location.coordinate(),
            distance: distance,
            products: Set(enabled)
        )
    }
}

struct StopoverDTO: Decodable {
    private let occupancy: String?
    private let remarks: [Remark]?
    let cancelled: Bool?
    let plannedArrivalPlatform, plannedDeparturePlatform: String?
    let stop: StopDTO?
    let arrival: String?
    let plannedArrival: String?
    let arrivalDelay: Int?
    let departure: String?
    let plannedDeparture: String?
    let departureDelay: Int?
    let arrivalPlatform: String?
    let departurePlatform: String?

    func model() -> Stopover? {
        guard let stop else { return nil }
        return Stopover(
            id: "\(stop.id)-\(arrival ?? departure ?? plannedArrival ?? plannedDeparture ?? "stop")",
            stopID: stop.id,
            name: stop.name,
            coordinate: stop.location?.coordinate(),
            arrival: DateParser.date(arrival),
            plannedArrival: DateParser.date(plannedArrival),
            departure: DateParser.date(departure),
            plannedDeparture: DateParser.date(plannedDeparture),
            arrivalDelay: arrivalDelay,
            departureDelay: departureDelay,
            platform: departurePlatform ?? arrivalPlatform,
            service: serviceInformation(occupancy, remarks),
            isCancelled: cancelled == true,
            plannedPlatform: plannedDeparturePlatform ?? plannedArrivalPlatform
        )
    }
}

struct DeparturesResponseDTO: Decodable {
    let departures: [DepartureDTO]
}

struct DepartureDTO: Decodable {
    private let occupancy: String?
    private let remarks: [Remark]?
    let cancelled: Bool?
    let plannedPlatform: String?
    let tripId: String
    let line: LineDTO
    let direction: String?
    let when: String?
    let plannedWhen: String?
    let delay: Int?
    let platform: String?

    func model() -> Departure {
        Departure(
            id: "\(tripId)-\(plannedWhen ?? when ?? "departure")",
            tripID: tripId,
            line: line.model(),
            direction: direction ?? "Direction unavailable",
            when: DateParser.date(when),
            plannedWhen: DateParser.date(plannedWhen),
            delay: delay,
            platform: platform,
            service: serviceInformation(occupancy, remarks),
            isCancelled: cancelled == true,
            plannedPlatform: plannedPlatform
        )
    }
}

struct TripResponseDTO: Decodable {
    let trip: TripDTO
}

struct TripDTO: Decodable {
    private let occupancy: String?
    private let remarks: [Remark]?
    let cancelled: Bool?
    let id: String
    let line: LineDTO
    let direction: String?
    let currentLocation: LocationDTO?
    let stopovers: [StopoverDTO]?
    let polyline: FeatureCollectionDTO?

    func model(prefix: String = "") -> TripDetails {
        TripDetails(
            id: prefix + id,
            line: line.model(),
            direction: direction ?? "Direction unavailable",
            stopovers: (stopovers ?? []).compactMap { $0.model() },
            path: polyline?.coordinates() ?? [],
            currentLocation: currentLocation?.coordinate(),
            service: serviceInformation(occupancy, remarks),
            isCancelled: cancelled == true
        )
    }
}

struct FeatureCollectionDTO: Decodable {
    let features: [FeatureDTO]

    func coordinates() -> [Coordinate] {
        features.flatMap { $0.geometry?.coordinatePairs() ?? [] }
            .filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }
            .map { Coordinate(latitude: $0[1], longitude: $0[0]) }
    }
}

struct FeatureDTO: Decodable {
    let geometry: GeometryDTO?
}

struct GeometryDTO: Decodable {
    let type: String
    let coordinates: GeoJSONCoordinates

    func coordinatePairs() -> [[Double]] {
        switch coordinates {
        case .point(let point): return [point]
        case .line(let line): return line
        case .multi(let lines): return lines.flatMap { $0 }
        case .unsupported: return []
        }
    }
}

enum GeoJSONCoordinates: Decodable {
    case point([Double])
    case line([[Double]])
    case multi([[[Double]]])
    case unsupported

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let point = try? container.decode([Double].self) {
            self = .point(point)
        } else if let line = try? container.decode([[Double]].self) {
            self = .line(line)
        } else if let multi = try? container.decode([[[Double]]].self) {
            self = .multi(multi)
        } else {
            self = .unsupported
        }
    }
}

struct WeatherResponseDTO: Decodable {
    struct Units: Decodable {
        let temperature: String
        enum CodingKeys: String, CodingKey { case temperature = "temperature_2m" }
    }
    let units: Units
    enum CodingKeys: String, CodingKey { case current, units = "current_units" }
    let current: CurrentWeatherDTO
}

struct CurrentWeatherDTO: Decodable {
    let time: Double
    let temperature: Double
    let apparentTemperature: Double
    let weatherCode: Int
    let windSpeed: Double
    let isDay: Int

    enum CodingKeys: String, CodingKey {
        case time
        case temperature = "temperature_2m"
        case apparentTemperature = "apparent_temperature"
        case weatherCode = "weather_code"
        case windSpeed = "wind_speed_10m"
        case isDay = "is_day"
    }

    func model() -> Weather {
        Weather(
            temperature: temperature,
            apparentTemperature: apparentTemperature,
            weatherCode: weatherCode,
            windSpeed: windSpeed,
            isDay: isDay == 1,
            observedAt: Date(timeIntervalSince1970: time)
        )
    }
}
