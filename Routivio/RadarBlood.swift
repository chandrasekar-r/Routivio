import Foundation
import RoutivioRadar

// Blood owns the Berlin radar decode (Blood/RoutivioRadar). This file is the
// Swift bridge: it builds the JSON request, calls the generated radarDecode
// wrapper and maps the response into Routivio models.

private struct RadarBloodRequest: Encodable {
    let body: String
    let prefix: String
    let now: Double
    let corners: [Corner]

    struct Corner: Encodable {
        let latitude: Double
        let longitude: Double
    }
}

private struct RadarBloodResponse: Decodable {
    let status: String
    let updatedAt: Int?
    let movements: Int
    let vehicles: [RadarBloodVehicle]
}

private struct RadarBloodVehicle: Decodable {
    let id: String
    let line: RadarBloodLine
    let direction: String
    let latitude: Double
    let longitude: Double
    let nextStopovers: [RadarBloodStopover]
    let occupancy: String?
    let notices: [String]
}

private struct RadarBloodLine: Decodable {
    let id: String
    let name: String
    let product: String
    let operatorName: String?
    let colorHex: String?
}

private struct RadarBloodStopover: Decodable {
    let id: String
    let stopID: String
    let name: String
    let latitude: Double?
    let longitude: Double?
    let arrivalEpoch: Double?
    let plannedArrivalEpoch: Double?
    let departureEpoch: Double?
    let plannedDepartureEpoch: Double?
    let arrivalDelay: Int?
    let departureDelay: Int?
    let platform: String?
    let plannedPlatform: String?
    let occupancy: String?
    let notices: [String]
    let cancelled: Bool
}

enum RadarBlood {
    // Returns nil when the Blood call or its request cannot be used, so TransitService
    // falls back to its Swift decoder rather than losing the feed.
    static func decode(_ text: String, _ viewport: RadarViewport,
                       _ source: RadarSource, _ now: Date) -> RadarCoreOutcome? {
        let request = RadarBloodRequest(
            body: text,
            prefix: source == .bvg ? RadarSource.bvgPrefix : "",
            now: now.timeIntervalSince1970,
            corners: viewport.corners.map {
                RadarBloodRequest.Corner(latitude: $0.latitude, longitude: $0.longitude)
            }
        )
        guard let data = try? JSONEncoder().encode(request),
              let requestText = String(data: data, encoding: .utf8) else { return nil }
        do {
            let responseText = try RoutivioRadar.radarDecode(requestText)
            let response = try JSONDecoder().decode(RadarBloodResponse.self, from: Data(responseText.utf8))
            switch response.status {
            case "ok":
                let vehicles = response.vehicles.map { $0.vehicle() }
                #if DEBUG
                NSLog("RoutivioRadar: Blood decoded %d vehicles from %d movements", vehicles.count, response.movements)
                #endif
                let updated = response.updatedAt.map { Date(timeIntervalSince1970: Double($0)) }
                return RadarCoreOutcome(status: .ok, updatedAt: updated, vehicles: vehicles)
            case "stale":
                return RadarCoreOutcome(status: .stale, updatedAt: nil, vehicles: [])
            case "decodeFailed":
                return RadarCoreOutcome(status: .decodeFailed, updatedAt: nil, vehicles: [])
            default:
                return nil
            }
        } catch {
            NSLog("RoutivioRadar bridge failed: %@", String(describing: error))
            return nil
        }
    }
}

private extension RadarBloodVehicle {
    func vehicle() -> Vehicle {
        var service = ServiceInformation()
        service.occupancy = occupancy.flatMap { ServiceInformation.Occupancy(rawValue: $0) }
        service.notices = notices
        return Vehicle(
            id: id,
            line: TransitLine(
                id: line.id,
                name: line.name,
                product: TransitProduct(apiValue: line.product),
                operatorName: line.operatorName,
                colorHex: line.colorHex
            ),
            direction: direction,
            coordinate: Coordinate(latitude: latitude, longitude: longitude),
            nextStopovers: nextStopovers.map { $0.stopover() },
            movementPath: [],
            service: service
        )
    }
}

private extension RadarBloodStopover {
    func stopover() -> Stopover {
        var service = ServiceInformation()
        service.occupancy = occupancy.flatMap { ServiceInformation.Occupancy(rawValue: $0) }
        service.notices = notices
        let point: Coordinate? = {
            guard let latitude, let longitude else { return nil }
            return Coordinate(latitude: latitude, longitude: longitude)
        }()
        return Stopover(
            id: id,
            stopID: stopID,
            name: name,
            coordinate: point,
            arrival: arrivalEpoch.map { Date(timeIntervalSince1970: $0) },
            plannedArrival: plannedArrivalEpoch.map { Date(timeIntervalSince1970: $0) },
            departure: departureEpoch.map { Date(timeIntervalSince1970: $0) },
            plannedDeparture: plannedDepartureEpoch.map { Date(timeIntervalSince1970: $0) },
            arrivalDelay: arrivalDelay,
            departureDelay: departureDelay,
            platform: platform,
            service: service,
            isCancelled: cancelled,
            plannedPlatform: plannedPlatform
        )
    }
}
