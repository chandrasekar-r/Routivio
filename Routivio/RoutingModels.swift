import CoreLocation
import Foundation
import MapKit

struct PlaceResult: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let subtitle: String
    let coordinate: Coordinate
}

/// Journey routing deliberately does not follow the visible map center.
/// Only an explicit map-center selection captures that point as the origin.
enum JourneyOrigin: Hashable {
    case currentLocation
    case place(PlaceResult)
    case mapCenter(Coordinate)

    var title: String {
        switch self {
        case .currentLocation: return "Current location"
        case .place(let place): return place.name
        case .mapCenter: return "Map center"
        }
    }

    var subtitle: String? {
        switch self {
        case .currentLocation: return "GPS"
        case .place(let place): return place.subtitle.isEmpty ? nil : place.subtitle
        case .mapCenter: return "Selected map position"
        }
    }

    func coordinate(currentLocation: Coordinate?) -> Coordinate? {
        switch self {
        case .currentLocation: return currentLocation
        case .place(let place): return place.coordinate
        case .mapCenter(let coordinate): return coordinate
        }
    }
}

enum TravelMode: String, CaseIterable, Identifiable {
    case transit, walking, driving

    var id: String { rawValue }
    var title: String {
        switch self {
        case .transit: return "Transit"
        case .walking: return "Walk"
        case .driving: return "Drive"
        }
    }

    var symbol: String {
        switch self {
        case .transit: return "tram.fill"
        case .walking: return "figure.walk"
        case .driving: return "car.fill"
        }
    }
}

enum RouteLegKind: Hashable {
    case walking, transit, driving
}

struct RouteLeg: Identifiable, Hashable {
    let id: String
    let kind: RouteLegKind
    let title: String
    let originName: String
    let destinationName: String
    let line: TransitLine?
    let departure: Date?
    let arrival: Date?
    let distance: Double?
    let coordinates: [Coordinate]
    let instructions: [String]
    let stopoverCount: Int
    let delay: Int?
    var tripID: String?
    var stops: [NearbyStop] = []
    var boardingStopID: String?

    var duration: TimeInterval? {
        guard let departure, let arrival else { return nil }
        return max(0, arrival.timeIntervalSince(departure))
    }
}

struct RouteSuggestion: Identifiable, Hashable {
    let id: String
    let mode: TravelMode
    let title: String
    let origin: Coordinate
    let destination: Coordinate
    let departure: Date?
    let arrival: Date?
    let duration: TimeInterval
    let distance: Double?
    let walkingDistance: Double
    let transfers: Int
    let legs: [RouteLeg]
    let coordinates: [Coordinate]

    var mapStops: [NearbyStop] {
        var seen = Set<String>()
        return legs.filter { $0.kind == .transit }.flatMap(\.stops).filter { seen.insert($0.id).inserted }
    }

    func incomingRide(at time: Date, vehicles: [Vehicle]) -> (leg: RouteLeg, vehicle: Vehicle?, boarding: Date)? {
        for leg in legs where leg.kind == .transit {
            let vehicle = leg.tripID.flatMap { id in
                vehicles.first { $0.id == id || $0.id == "bvg:" + id || id == "bvg:" + $0.id }
            }
            let update = leg.boardingStopID.flatMap { stopID in
                vehicle?.nextStopovers.first { $0.stopID == stopID && !$0.isCancelled }?.departure
            }
            if let boarding = update ?? leg.departure, boarding >= time { return (leg, vehicle, boarding) }
        }
        return nil
    }

    func nextRide(at time: Date) -> RouteLeg? {
        legs.first { $0.kind == .transit && ($0.departure ?? .distantPast) >= time }
    }

    func transferTime(before leg: RouteLeg) -> TimeInterval? {
        guard let index = legs.firstIndex(of: leg), let departure = leg.departure,
              let previous = legs[..<index].last(where: { $0.kind == .transit }),
              let arrival = previous.arrival else { return nil }
        return max(0, departure.timeIntervalSince(arrival))
    }

    var lineNames: [String] {
        var seen = Set<String>()
        return legs.compactMap { leg in
            guard let name = leg.line?.displayName, !seen.contains(name) else { return nil }
            seen.insert(name)
            return name
        }
    }

    var summary: String {
        var parts = [DurationFormatter.string(duration)]
        if mode == .transit {
            parts.append(transfers == 0 ? "Direct" : "\(transfers) transfer\(transfers == 1 ? "" : "s")")
            if walkingDistance > 0 { parts.append("\(Int(walkingDistance)) m walking") }
        } else if let distance {
            parts.append(distance < 1_000 ? "\(Int(distance)) m" : String(format: "%.1f km", distance / 1_000))
        }
        return parts.joined(separator: " · ")
    }
}

enum DurationFormatter {
    static func string(_ interval: TimeInterval) -> String {
        let minutes = max(1, Int((interval / 60).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let remaining = minutes % 60
        return remaining == 0 ? "\(hours) hr" : "\(hours) hr \(remaining) min"
    }
}

// MARK: - VBB journey decoding

struct JourneysResponseDTO: Decodable {
    let journeys: [JourneyDTO]
}

struct JourneyDTO: Decodable {
    let legs: [JourneyLegDTO]

    func avoidsLiftOutages(_ affected: Set<String>) -> Bool {
        let transit = legs.filter { $0.walking != true && $0.line != nil }
        return !transit.isEmpty && transit.allSatisfy { leg in
            guard let from = leg.origin.id, let to = leg.destination.id,
                  from.matchesVBBStationID, to.matchesVBBStationID else { return false }
            return !affected.contains(from) && !affected.contains(to)
        }
    }

    func model(origin: Coordinate, destination: Coordinate) -> RouteSuggestion? {
        let routeLegs = legs.enumerated().map { $0.element.model(index: $0.offset) }
        guard !routeLegs.isEmpty,
              let departure = routeLegs.compactMap(\.departure).first,
              let arrival = routeLegs.compactMap(\.arrival).last else { return nil }
        let coordinates = RouteGeometry.join(routeLegs.map(\.coordinates))
        let transitCount = routeLegs.filter { $0.kind == .transit }.count
        let walkingDistance = routeLegs.filter { $0.kind == .walking }.compactMap(\.distance).reduce(0, +)
        let names = routeLegs.compactMap { $0.line?.displayName }
        return RouteSuggestion(
            id: UUID().uuidString,
            mode: .transit,
            title: names.isEmpty ? "Public transport" : names.joined(separator: " · "),
            origin: origin,
            destination: destination,
            departure: departure,
            arrival: arrival,
            duration: max(0, arrival.timeIntervalSince(departure)),
            distance: nil,
            walkingDistance: walkingDistance,
            transfers: max(0, transitCount - 1),
            legs: routeLegs,
            coordinates: coordinates
        )
    }
}

struct JourneyLegDTO: Decodable {
    let origin: JourneyPointDTO
    let tripId: String?
    let destination: JourneyPointDTO
    let departure: String?
    let arrival: String?
    let departureDelay: Int?
    let walking: Bool?
    let distance: Int?
    let line: LineDTO?
    let direction: String?
    let polyline: FeatureCollectionDTO?
    let stopovers: [StopoverDTO]?

    func model(index: Int) -> RouteLeg {
        let isWalking = walking == true || line == nil
        let originName = origin.displayName
        let destinationName = destination.displayName
        let transitLine = line?.model()
        let path = polyline?.coordinates() ?? []
        let fallback = [origin.coordinate, destination.coordinate].compactMap { $0 }
        let title: String
        if isWalking {
            title = "Walk to \(destinationName)"
        } else if let transitLine {
            title = "\(transitLine.displayName) toward \(direction ?? destinationName)"
        } else {
            title = "Continue to \(destinationName)"
        }
        var stops: [NearbyStop] = []
        if !isWalking, let product = transitLine?.product {
            if let stop = origin.mapStop(product: product) { stops.append(stop) }
            stops += (stopovers ?? []).compactMap { dto in
                guard let stop = dto.model(), !stop.isCancelled, let point = stop.coordinate else { return nil }
                return NearbyStop(id: stop.stopID, name: stop.name, coordinate: point, distance: nil, products: [product])
            }
            if let stop = destination.mapStop(product: product) { stops.append(stop) }
        }
        return RouteLeg(
            id: "leg-\(index)-\(departure ?? UUID().uuidString)",
            kind: isWalking ? .walking : .transit,
            title: title,
            originName: originName,
            destinationName: destinationName,
            line: transitLine,
            departure: DateParser.date(departure),
            arrival: DateParser.date(arrival),
            distance: distance.map(Double.init),
            coordinates: path.count >= 2 ? path : fallback,
            instructions: [],
            stopoverCount: stopovers?.count ?? 0,
            delay: departureDelay,
            tripID: tripId,
            stops: stops,
            boardingStopID: isWalking ? nil : origin.id
        )
    }
}

struct JourneyPointDTO: Decodable {
    let id: String?
    let name: String?
    let address: String?
    let location: LocationDTO?
    let latitude: Double?
    let longitude: Double?

    var displayName: String { name ?? address ?? "Unnamed location" }

    func mapStop(product: TransitProduct) -> NearbyStop? {
        guard let id, !id.isEmpty, let coordinate else { return nil }
        return NearbyStop(id: id, name: displayName, coordinate: coordinate, distance: nil, products: [product])
    }

    var coordinate: Coordinate? {
        if let location { return location.coordinate() }
        if let latitude, let longitude { return Coordinate(latitude: latitude, longitude: longitude) }
        return nil
    }
}

enum RouteGeometry {
    static func join(_ groups: [[Coordinate]]) -> [Coordinate] {
        var result: [Coordinate] = []
        for group in groups {
            for coordinate in group where result.last != coordinate {
                result.append(coordinate)
            }
        }
        return result
    }
}

// MARK: - Route line matching

/// Route legs and live vehicles can come from different providers: Transitous
/// names the same line `eu:SUBURBAN:S3` while VBB radar reports
/// `de-vbb-…-s3`. Match on the provider ID first, then on the line's public
/// name and mode.
enum RouteLineMatcher {
    static func key(for line: TransitLine) -> String {
        "\(line.product.rawValue)|\(PlaceSearchText.normalized(line.name))"
    }

    static func keys(for lines: [TransitLine]) -> Set<String> {
        Set(lines.map { key(for: $0) })
    }

    static func matches(line: TransitLine, ids: Set<String>, keys: Set<String>) -> Bool {
        ids.contains(line.id) || keys.contains(key(for: line))
    }
}

/// A radar footprint around the chosen route itself: the fitted 3D map's
/// corner footprint can exceed the viewport cutoff even for a modest route.
extension RadarViewport {
    static func aroundRoute(_ route: RouteSuggestion, padding: Double = 0.005) -> RadarViewport? {
        let points = route.coordinates + [route.origin, route.destination]
        guard let north = points.map(\.latitude).max(),
              let south = points.map(\.latitude).min(),
              let east = points.map(\.longitude).max(),
              let west = points.map(\.longitude).min() else { return nil }
        let area = RadarViewport(corners: [
            Coordinate(latitude: min(85, north + padding), longitude: max(-180, west - padding)),
            Coordinate(latitude: min(85, north + padding), longitude: min(180, east + padding)),
            Coordinate(latitude: max(-85, south - padding), longitude: min(180, east + padding)),
            Coordinate(latitude: max(-85, south - padding), longitude: max(-180, west - padding))
        ])
        return area.intersectsServiceArea ? area : nil
    }
}

// MARK: - Apple place search and directions

struct AppleDirectionsService {
    func routes(from origin: CLLocationCoordinate2D, to destination: PlaceResult, mode: TravelMode) async throws -> [RouteSuggestion] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination.coordinate.clCoordinate))
        request.transportType = mode == .walking ? .walking : .automobile
        request.requestsAlternateRoutes = true
        let response = try await MKDirections(request: request).calculate()
        return response.routes.enumerated().map { index, route in
            let points = route.polyline.points()
            let coordinates = (0..<route.polyline.pointCount).map { Coordinate(points[$0].coordinate) }
            let instructions = route.steps.map(\.instructions).filter { !$0.isEmpty }
            let leg = RouteLeg(
                id: "apple-leg-\(index)",
                kind: mode == .walking ? .walking : .driving,
                title: mode == .walking ? "Walk to \(destination.name)" : "Drive to \(destination.name)",
                originName: "Start",
                destinationName: destination.name,
                line: nil,
                departure: Date(),
                arrival: Date().addingTimeInterval(route.expectedTravelTime),
                distance: route.distance,
                coordinates: coordinates,
                instructions: instructions,
                stopoverCount: 0,
                delay: nil
            )
            return RouteSuggestion(
                id: "apple-\(mode.rawValue)-\(index)-\(UUID().uuidString)",
                mode: mode,
                title: route.name.isEmpty ? mode.title : route.name,
                origin: Coordinate(origin),
                destination: destination.coordinate,
                departure: Date(),
                arrival: Date().addingTimeInterval(route.expectedTravelTime),
                duration: route.expectedTravelTime,
                distance: route.distance,
                walkingDistance: mode == .walking ? route.distance : 0,
                transfers: 0,
                legs: [leg],
                coordinates: coordinates
            )
        }
    }
}
