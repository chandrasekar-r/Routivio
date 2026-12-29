import MapKit

enum RailLevel: String {
    case surface, tunnel, unknown
}

/// Local OpenStreetMap track geometry supplies vertical context for the live fixes.
/// Screen position is never used to guess whether a vehicle is underground.
struct RailLevelMap {
    static let berlin: RailLevelMap = {
        let file = Bundle.main.url(forResource: "berlin-rail-levels", withExtension: "tsv", subdirectory: "Rail")
        return RailLevelMap(tsv: file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
    }()

    private enum Network: String {
        case metro, suburban, mainline

        init?(product: TransitProduct) {
            switch product {
            case .subway: self = .metro
            case .suburban: self = .suburban
            case .regional, .express: self = .mainline
            default: return nil
            }
        }
    }

    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    private struct Segment {
        let start: MKMapPoint
        let dx: Double
        let dy: Double
        let squaredLength: Double
        let network: Network
        let level: RailLevel
    }

    private let cellSize = 512.0
    private var cells: [Cell: [Segment]] = [:]

    init(tsv: String) {
        for row in tsv.split(separator: "\n") where row.first != "#" {
            let fields = row.split(separator: "\t")
            guard fields.count == 4, let network = Network(rawValue: String(fields[0])),
                  let level = RailLevel(rawValue: String(fields[1])) else { continue }
            let points = fields[3].split(separator: ";").compactMap { pair -> MKMapPoint? in
                let values = pair.split(separator: ",")
                guard values.count == 2, let latitude = Double(values[0]), let longitude = Double(values[1]),
                      CLLocationCoordinate2DIsValid(.init(latitude: latitude, longitude: longitude)) else { return nil }
                return MKMapPoint(.init(latitude: latitude, longitude: longitude))
            }
            for (start, end) in zip(points, points.dropFirst()) {
                let dx = end.x - start.x, dy = end.y - start.y
                let length = dx*dx + dy*dy
                guard length > 0.001 else { continue }
                let segment = Segment(start: start, dx: dx, dy: dy, squaredLength: length, network: network, level: level)
                let first = cell(x: min(start.x, end.x), y: min(start.y, end.y))
                let last = cell(x: max(start.x, end.x), y: max(start.y, end.y))
                for x in first.x...last.x {
                    for y in first.y...last.y { cells[Cell(x: x, y: y), default: []].append(segment) }
                }
            }
        }
    }

    private func cell(x: Double, y: Double) -> Cell {
        Cell(x: Int(floor(x / cellSize)), y: Int(floor(y / cellSize)))
    }

    func level(at point: MKMapPoint, heading: Double?, product: TransitProduct) -> RailLevel {
        guard let network = Network(product: product), point.x.isFinite, point.y.isFinite else { return .unknown }
        let unit = MKMapPointsPerMeterAtLatitude(point.coordinate.latitude)
        guard unit.isFinite, unit > 0 else { return .unknown }
        let radius = unit * (network == .metro ? 22 : 13)
        let first = cell(x: point.x - radius, y: point.y - radius)
        let last = cell(x: point.x + radius, y: point.y + radius)
        var best: (level: RailLevel, score: Double)?
        var alternative: (level: RailLevel, score: Double)?
        for x in first.x...last.x {
            for y in first.y...last.y {
                for rail in cells[Cell(x: x, y: y)] ?? [] where rail.network == network {
                    let dx = point.x - rail.start.x, dy = point.y - rail.start.y
                    let fraction = min(1, max(0, (dx*rail.dx + dy*rail.dy) / rail.squaredLength))
                    let distance = hypot(dx - fraction*rail.dx, dy - fraction*rail.dy)
                    guard distance <= radius else { continue }
                    let alignment = heading.map { abs(cos($0 - atan2(rail.dx, -rail.dy))) } ?? 1
                    guard alignment >= 0.63 else { continue }
                    let score = distance + (1 - alignment) * unit * 18
                    if let current = best {
                        if score < current.score {
                            if current.level != rail.level { alternative = current }
                            best = (rail.level, score)
                        } else if rail.level != current.level && score < (alternative?.score ?? .infinity) {
                            alternative = (rail.level, score)
                        }
                    } else {
                        best = (rail.level, score)
                    }
                }
            }
        }
        guard let best else { return .unknown }
        if let alternative, alternative.level != best.level && alternative.score - best.score < unit * 2 {
            return .unknown
        }
        return best.level
    }

    func split(_ points: [MKMapPoint], product: TransitProduct) -> [(RailLevel, [MKMapPoint])] {
        guard Network(product: product) != nil else { return [(.surface, points)] }
        var spans: [(RailLevel, [MKMapPoint])] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let distance = a.distance(to: b)
            let count = min(256, max(1, Int(ceil(distance / 12))))
            let heading = atan2(b.x-a.x, a.y-b.y)
            for part in 0..<count {
                let entry = a.towards(b, Double(part) / Double(count))
                let exit = a.towards(b, Double(part + 1) / Double(count))
                let level = level(at: entry.towards(exit, 0.5), heading: heading, product: product)
                if spans.last?.0 == level {
                    spans[spans.count - 1].1.append(exit)
                } else {
                    spans.append((level, [entry, exit]))
                }
            }
        }
        return spans
    }
}
