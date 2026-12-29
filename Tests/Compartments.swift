// Standalone MapKit test for multi-car consists. See BUILD_ON_MAC.md.
import MapKit
@main struct Compartments {
    // MKMapPoint.distance(to:) returns meters, but route offsets use map points.
    static func mapDistance(_ a: MKMapPoint, _ b: MKMapPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }

    static func distanceToLine(_ p: MKMapPoint, _ street: Street) -> Double {
        var best = Double.infinity
        for i in 1..<street.nodes.count {
            let a = street.nodes[i-1], b = street.nodes[i]
            let dx = b.x-a.x, dy = b.y-a.y
            let f = min(1,max(0,((p.x-a.x)*dx + (p.y-a.y)*dy)/(dx*dx+dy*dy)))
            best = min(best, hypot(p.x-a.x-dx*f, p.y-a.y-dy*f))
        }
        return best
    }

    static func offsets(_ stock: RollingStock, unit: Double) -> [Double] {
        (0..<stock.cars).map { stock.offset(of: $0)*unit }
    }

    static func main() {
        // Rolling stock specs.
        let sBahn = RollingStock.stock(for: .suburban, line: "S5", berlin: true)!
        precondition(sBahn.cars == 8 && sBahn.carLength == 18.4 && sBahn.width == 3.0)
        precondition(abs(sBahn.carLength*2 - 36.8) < 0.001, "a 2-car S-Bahn unit is 36.8 m")
        let small = RollingStock.stock(for: .subway, line: "U2", berlin: true)!
        let large = RollingStock.stock(for: .subway, line: "U8", berlin: true)!
        precondition(small.width == 2.3 && small.carLength == 12.63 && small.cars == 8)
        precondition(large.width == 2.65 && large.carLength == 16.46 && large.cars == 6)
        let metro = RollingStock.stock(for: .tram, line: "M4", berlin: true)!
        let tram = RollingStock.stock(for: .tram, line: "12", berlin: true)!
        precondition(metro.cars == 7 && abs(metro.totalLength - (40.0 + 6*0.5)) < 0.001)
        precondition(tram.cars == 5 && abs(tram.carLength*5 - 30.8) < 0.001)
        let regional = RollingStock.stock(for: .regional, line: "RE7", berlin: true)!
        precondition(regional.carLength == 26.8 && regional.width == 2.784 && regional.cars == 5)
        for single in [TransitProduct.bus, .ferry, .unknown] {
            precondition(RollingStock.stock(for: single, line: "100", berlin: true) == nil)
        }
        let vienna = RollingStock.stock(for: .subway, line: "U1", berlin: false)!
        precondition(vienna.name.contains("default"), "non-Berlin stock uses named generic defaults")
        precondition(Consist.magnification(carPoints: 20, widthPoints: 6) == 1 && Consist.magnification(carPoints: 8, widthPoints: 2.75) == 2)
        precondition(Consist.magnification(carPoints: 40, widthPoints: 2.75) == 2, "narrow bodies are widened by the same factor")

        // An L-shaped route: east along a street, then a right-angle turn north.
        let street = Street([Coordinate(latitude: 52.5200, longitude: 13.4050),
                             Coordinate(latitude: 52.5200, longitude: 13.4100),
                             Coordinate(latitude: 52.5230, longitude: 13.4100)])
        let unit = MKMapPointsPerMeterAtLatitude(52.52)
        let turn = street.match(MKMapPoint(CLLocationCoordinate2D(latitude: 52.52, longitude: 13.41)))!
        precondition(street.nodes.count > 3, "a sharp corner must have intermediate points")
        precondition(street.point(turn).distance(to: MKMapPoint(CLLocationCoordinate2D(latitude: 52.52, longitude: 13.41))) < 3)
        let spacing = offsets(large, unit: unit)

        // Lead just after the corner, heading north: trailing cars reach back around it.
        let leadS = turn + 20 * unit
        let lead = street.point(leadS)
        let heading = 0.0 // north in the atan2(dx, -dy) convention
        let forward = Consist.forward(on: street, at: lead, heading: heading)
        precondition(forward == 1)
        let cars = Consist.poses(lead: lead, heading: heading, street: street, forward: forward, offsets: spacing)
        precondition(cars.count == 6)
        precondition(mapDistance(cars[0].point, lead) < 0.001)
        for (k, car) in cars.enumerated() {
            precondition(distanceToLine(car.point, street) < 0.01, "car \(k) left the route")
            precondition(!car.clamped)
            let s = street.match(car.point)!
            precondition(abs(s - (leadS - spacing[k])) < 0.01, "car \(k) spacing")
        }
        // Centre spacing equals one large-profile car plus the coupling gap, in map points.
        precondition(abs((spacing[1]-spacing[0])/unit - (16.46+0.6)) < 0.001)
        // The rear cars are still on the eastbound leg, so they face east while the lead faces north.
        precondition(street.match(cars[5].point)! < turn && abs(cars[5].angle - .pi/2) < 0.01,
                     "rear car should follow the eastbound leg")

        // Reverse travel: heading south on the northbound leg puts the cars ahead in arc distance.
        let reverse = Consist.forward(on: street, at: lead, heading: .pi)
        precondition(reverse == -1)
        let back = Consist.poses(lead: lead, heading: .pi, street: street, forward: reverse,
                                 offsets: Array(spacing.prefix(3)))
        precondition(street.match(back[2].point)! > leadS)

        // Route ends: cars beyond the start clamp to the first node and stay on the line.
        for (spaces, firstClamped) in [(0.5, 1), (1.5, 2)] {
            let startS = spacing[1] * spaces
            let clamped = Consist.poses(lead: street.point(startS), heading: .pi/2,
                                        street: street, forward: 1, offsets: spacing)
            precondition(clamped.count == spacing.count)
            for (k, car) in clamped.enumerated() {
                precondition(car.clamped == (k >= firstClamped))
                let expected = street.point(max(0, startS - spacing[k]))
                precondition(mapDistance(car.point, expected) < 0.001)
                precondition(distanceToLine(car.point, street) < 0.01)
            }
        }

        // Radar fix only: no route, cars line up straight behind the heading at the real spacing.
        let fix = MKMapPoint(CLLocationCoordinate2D(latitude: 52.52, longitude: 13.41))
        let tramOffsets = offsets(metro, unit: unit)
        let straight = Consist.poses(lead: fix, heading: .pi/4, street: nil, forward: 1, offsets: tramOffsets)
        precondition(straight.count == 7)
        for k in 1..<7 {
            let d = mapDistance(straight[k].point, straight[k-1].point)
            precondition(abs(d - (tramOffsets[k]-tramOffsets[k-1])) < 0.01)
            precondition(straight[k].angle == .pi/4)
        }
        let noRoute = Consist.poses(lead: fix, heading: 1, street: Street([]), forward: 1, offsets: tramOffsets)
        precondition(abs(mapDistance(noRoute[6].point, fix) - tramOffsets[6]) < 0.01)
        // Heading of a vehicle that has not moved comes from the track tangent towards its destination.
        let eastward = Consist.tangent(street, at: street.match(street.point(leadS))!, towards: Coordinate(latitude: 52.5230, longitude: 13.4100))
        precondition(eastward != nil && abs(eastward! - 0) < 0.05, "destination north of the corner means heading north")
        let westward = Consist.tangent(street, at: street.match(lead)!, towards: Coordinate(latitude: 52.5200, longitude: 13.4055))
        precondition(westward != nil && abs(abs(westward!) - .pi) < 0.05, "destination west of the corner means heading south")

        // Sample a moving lead and its trailing cars at 60 Hz through the turn.
        let approach = turn - 24 * unit
        let drive = Drive(street: street, a: approach, b: turn + 24 * unit, began: 0, duration: 8,
                          initial: street.point(approach), initialAngle: .pi / 2,
                          speedRatio: 1, wheelbase: 6 * unit, timed: true)
        var previous: [CarPose] = []
        for frame in 0...480 {
            let pose = drive.pose(Double(frame) / 60)
            let cars = Consist.poses(lead: pose.point, heading: pose.angle, street: street,
                                     forward: 1, offsets: Array(spacing.prefix(3)))
            if !previous.isEmpty {
                for (old, car) in zip(previous, cars) {
                    let turn = atan2(sin(car.angle - old.angle), cos(car.angle - old.angle))
                    precondition(abs(turn) < .pi / 60, "a car changed heading too abruptly in one frame")
                    precondition(car.point.distance(to: old.point) < 0.25, "a car jumped through the corner")
                }
            }
            previous = cars
        }
        precondition(abs(previous[0].angle) < 0.01)

        print("PASS — rolling stock specs, curved-route placement, spacing, end clamping and heading fallback")
    }
}
