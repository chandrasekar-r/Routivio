import MapKit

// Data helpers behind the map polish: line isolation framing, the car
// composition diagram and station line tags. Everything here is derived from
// live vehicles, loaded route geometry, departures or RollingStock specs.

enum LineFocus {
    /// Points that frame a selected line: each live vehicle of the line plus the
    /// route geometry already loaded for it. Empty when no vehicle is live.
    static func coordinates(line id: String, vehicles: [Vehicle]) -> [Coordinate] {
        vehicles.filter { $0.line.id == id }.flatMap { [$0.coordinate] + $0.movementPath }
            .filter(\.validTransitPoint)
    }

    /// Smallest map rectangle holding the points, widened to at least
    /// `minimumMetres` on each side so a single vehicle does not zoom to street level.
    static func rect(_ coordinates: [Coordinate], minimumMetres: Double = 1200) -> MKMapRect? {
        let points = coordinates.filter(\.validTransitPoint).map { MKMapPoint($0.clCoordinate) }
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        var rect = MKMapRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let minimum = minimumMetres * MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)
        if rect.width < minimum { rect = rect.insetBy(dx: -(minimum - rect.width) / 2, dy: 0) }
        if rect.height < minimum { rect = rect.insetBy(dx: 0, dy: -(minimum - rect.height) / 2) }
        return rect
    }
}

/// The car layout drawn on the train sheet, taken from the same RollingStock
/// specs that size the 3D consist on the map.
struct CarComposition: Equatable {
    let cars: Int
    let articulated: Bool
    let name: String
    /// Outside Berlin the stock is a generic default, not a verified fleet spec.
    let estimated: Bool

    static func of(_ vehicle: Vehicle) -> CarComposition? {
        of(product: vehicle.line.product, line: vehicle.line.name, berlin: vehicle.coordinate.inBerlin)
    }

    static func of(product: TransitProduct, line: String, berlin: Bool) -> CarComposition? {
        guard let stock = RollingStock.stock(for: product, line: line, berlin: berlin), stock.cars > 1 else { return nil }
        return CarComposition(cars: stock.cars, articulated: stock.joint == .articulation,
                              name: stock.name, estimated: !berlin)
    }

    var caption: String {
        let unit = articulated ? "\(cars)-section" : "\(cars)-car"
        return estimated ? "Estimated \(unit) train · \(name)" : "Typical \(unit) formation · \(name)"
    }
}

enum StationLines {
    /// Distinct lines departing from a stop, ordered by mode then name, for the
    /// floating tags on the map. Cancelled-only lines are left out.
    static func lines(_ departures: [Departure], limit: Int = 8) -> [TransitLine] {
        var seen = Set<String>()
        var lines: [TransitLine] = []
        for departure in departures where !departure.isCancelled {
            let key = departure.line.product.rawValue + "|" + departure.line.displayName
            if seen.insert(key).inserted { lines.append(departure.line) }
        }
        let order = TransitProduct.allCases
        lines.sort {
            let a = order.firstIndex(of: $0.product) ?? order.count, b = order.firstIndex(of: $1.product) ?? order.count
            if a != b { return a < b }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        return Array(lines.prefix(limit))
    }
}
