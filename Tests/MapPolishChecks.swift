// Standalone checks for the map polish helpers. See BUILD_ON_MAC.md.
import MapKit

@main struct MapPolishChecks {
    static func line(_ id: String, _ name: String, _ product: TransitProduct) -> TransitLine {
        TransitLine(id: id, name: name, product: product, operatorName: nil, colorHex: nil)
    }

    static func main() {
        let berlin = Coordinate(latitude: 52.5219, longitude: 13.4132)
        let u2 = line("de-vbb-u2", "U2", .subway)
        let s5 = line("de-vbb-s5", "S5", .suburban)
        let east = Coordinate(latitude: 52.5250, longitude: 13.4500)
        let west = Coordinate(latitude: 52.5100, longitude: 13.3200)

        // Line isolation frames only the selected line: its vehicles plus loaded geometry.
        let vehicles = [
            Vehicle(id: "a", line: u2, direction: "Pankow", coordinate: berlin, nextStopovers: [], movementPath: [berlin, east]),
            Vehicle(id: "b", line: s5, direction: "Strausberg", coordinate: west, nextStopovers: [], movementPath: []),
        ]
        let points = LineFocus.coordinates(line: u2.id, vehicles: vehicles)
        precondition(points == [berlin, berlin, east], "only U2 points, vehicle first then its path")
        precondition(LineFocus.coordinates(line: "missing", vehicles: vehicles).isEmpty)
        precondition(LineFocus.rect([]) == nil, "no live vehicle means no camera move")
        let rect = LineFocus.rect(points)!
        precondition(rect.contains(MKMapPoint(berlin.clCoordinate)) && rect.contains(MKMapPoint(east.clCoordinate)))
        precondition(!rect.contains(MKMapPoint(west.clCoordinate)), "other lines do not widen the frame")
        let single = LineFocus.rect([berlin])!
        let minimum = 1200 * MKMapPointsPerMeterAtLatitude(berlin.latitude)
        precondition(single.width >= minimum * 0.999 && single.height >= minimum * 0.999, "a lone vehicle keeps context")
        precondition(LineFocus.rect([Coordinate(latitude: 120, longitude: 13)]) == nil, "invalid points are ignored")

        // Car diagrams use the same RollingStock as the 3D consists.
        func cars(_ product: TransitProduct, _ name: String, berlin: Bool = true) -> CarComposition? {
            CarComposition.of(product: product, line: name, berlin: berlin)
        }
        precondition(cars(.suburban, "S5")?.cars == 8)
        precondition(cars(.subway, "U2")?.cars == 8 && cars(.subway, "U1")?.cars == 8)
        precondition(cars(.subway, "U8")?.cars == 6 && cars(.subway, "U5")?.cars == 6)
        precondition(cars(.tram, "M4")?.cars == 7 && cars(.tram, "M4")?.articulated == true)
        precondition(cars(.tram, "12")?.cars == 5)
        precondition(cars(.regional, "RE1")?.cars == 5 && cars(.regional, "RE1")?.articulated == false)
        precondition(cars(.bus, "100") == nil && cars(.ferry, "F10") == nil)
        precondition(cars(.subway, "U2")?.estimated == false)
        let vienna = cars(.subway, "U4", berlin: false)!
        precondition(vienna.estimated && vienna.caption.hasPrefix("Estimated"), "non-Berlin consists are labelled estimated")
        precondition(cars(.suburban, "S5")!.caption.hasPrefix("Typical 8-car"))
        precondition(CarComposition.of(vehicles[0]) == cars(.subway, "U2"))

        // Station tags: distinct live lines, ordered by mode then name, cancelled-only lines dropped.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let m10 = line("de-vbb-m10", "M10", .tram)
        let bus = line("de-vbb-200", "200", .bus)
        let rows: [(TransitLine, Bool)] = [(m10, false), (u2, false), (bus, true), (s5, false), (u2, false),
                                          (line("eu:U2", "U2", .subway), false)]
        let departures = rows.enumerated().map { index, row in
            Departure(id: String(index), tripID: "t\(index)", line: row.0, direction: "X", when: nil,
                      plannedWhen: now, delay: nil, platform: nil, isCancelled: row.1)
        }
        let tags = StationLines.lines(departures)
        precondition(tags.map(\.displayName) == ["S5", "U2", "M10"], "\(tags.map(\.displayName))")
        let many = (1...12).map { Departure(id: "\($0)", tripID: "\($0)", line: line("l\($0)", "\($0)", .bus),
                                             direction: "X", when: nil, plannedWhen: now, delay: nil, platform: nil) }
        precondition(StationLines.lines(many).count == 8)
        precondition(StationLines.lines(many).first?.displayName == "1" && StationLines.lines(many)[1].displayName == "2")
        print("MapPolishChecks passed")
    }
}
