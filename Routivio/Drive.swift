import MapKit
#if canImport(RoutivioRadar)
import RoutivioRadar
#endif

// Route distances and interpolation share one map-point coordinate system.
struct Street {
    var nodes: [MKMapPoint] = []
    var chain: [Double] = []
    init(_ points: [Coordinate]) {
        var raw: [MKMapPoint] = []
        for coordinate in points {
            let p = MKMapPoint(coordinate.clCoordinate)
            if let last = raw.last, hypot(p.x - last.x, p.y - last.y) < 0.001 { continue }
            raw.append(p)
        }
        guard let start = raw.first else { return }
        append(start)
        for index in raw.indices.dropFirst().dropLast() {
            let previous = raw[index - 1], corner = raw[index], next = raw[index + 1]
            let incoming = hypot(corner.x - previous.x, corner.y - previous.y)
            let outgoing = hypot(next.x - corner.x, next.y - corner.y)
            let dot = ((corner.x - previous.x) / incoming) * ((next.x - corner.x) / outgoing)
                + ((corner.y - previous.y) / incoming) * ((next.y - corner.y) / outgoing)
            let unit = MKMapPointsPerMeterAtLatitude(corner.coordinate.latitude)
            // Neighboring corners can't overlap, and a simplified right angle
            // stays within a few metres of the surveyed street or rail line.
            let trim = min(incoming * 0.4, outgoing * 0.4, unit * 8)
            guard dot < 0.999, dot > -0.985, trim > unit * 0.5 else {
                append(corner)
                continue
            }
            let entry = corner.towards(previous, trim / incoming)
            let exit = corner.towards(next, trim / outgoing)
            append(entry)
            let steps = max(6, Int(ceil(acos(max(-1, min(1, dot))) / (.pi / 24))))
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                append(entry.towards(corner, t).towards(corner.towards(exit, t), t))
            }
        }
        if raw.count > 1, let end = raw.last { append(end) }
    }

    private mutating func append(_ point: MKMapPoint) {
        if let last = nodes.last {
            let distance = hypot(point.x - last.x, point.y - last.y)
            guard distance >= 0.001 else { return }
            chain.append((chain.last ?? 0) + distance)
        } else {
            chain.append(0)
        }
        nodes.append(point)
    }

    func match(_ p: MKMapPoint) -> Double? {
        guard nodes.count > 1 else { return nil }
        let maximumError = MKMapPointsPerMeterAtLatitude(p.coordinate.latitude) * 50
        var best = maximumError * maximumError
        var result: Double?
        for i in 1..<nodes.count {
            let a = nodes[i-1], b = nodes[i]
            let dx = b.x-a.x, dy = b.y-a.y
            let f = min(1,max(0,((p.x-a.x)*dx + (p.y-a.y)*dy)/(dx*dx+dy*dy)))
            let x = p.x-a.x-dx*f, y = p.y-a.y-dy*f
            let error = x*x + y*y
            if error < best {
                best = error
                result = chain[i-1] + (chain[i]-chain[i-1])*f
            }
        }
        return result
    }

    func point(_ s: Double) -> MKMapPoint {
        guard let last = chain.last, nodes.count > 1 else { return nodes.first ?? MKMapPoint() }
        let d = min(last,max(0,s))
        var lo = 0, hi = chain.count-1
        while hi-lo > 1 {
            let mid = (hi+lo)/2
            if chain[mid] < d { lo = mid } else { hi = mid }
        }
        return nodes[lo].towards(nodes[hi], (d-chain[lo])/(chain[hi]-chain[lo]))
    }
}

extension MKMapPoint {
    func towards(_ b: Self,_ t: Double) -> Self {
        Self(x:x+(b.x-x)*t, y:y+(b.y-y)*t)
    }
}

struct Drive {
    var street: Street
    var a: Double
    var b: Double
    var began: Double
    var duration: Double
    var initial: MKMapPoint
    var initialAngle: Double
    var speedRatio: Double
    var wheelbase: Double
    var timed = false
    var brakingDuration: Double? = nil

    func pose(_ now: Double) -> (point: MKMapPoint, angle: Double, speed: Double) {
        #if canImport(RoutivioRadar)
        let sample = sampleDrive(elapsed: now - began, duration: duration, speedRatio: speedRatio,
                                 braking: brakingDuration != nil, brakingDuration: brakingDuration ?? 0,
                                 timed: timed)
        let t = sample.time
        let f = sample.progress
        let velocity = sample.velocity
        #else
        // Standalone macOS check programs can run without the iOS library.
        let t = min(1,max(0,(now-began)/duration))
        // Integrate a short velocity transition, a constant cruise, then a
        // braking ramp. The area is exactly one, so we never pass a fix.
        let entry = min(0.22, 1.8/duration)
        let exit = brakingDuration.map { $0/duration } ?? min(0.25, 2.2/duration)
        let cruise = (1 - speedRatio*entry/2) / (1 - (entry+exit)/2)
        let progress: Double
        let velocity: Double
        if timed {
            velocity = 1
            progress = t
        } else if t < entry {
            let u = t/entry
            velocity = speedRatio + (cruise-speedRatio)*u
            progress = t*(speedRatio+velocity)/2
        } else if t > 1-exit {
            velocity = cruise*(1-t)/exit
            progress = 1 - velocity*(1-t)/2
        } else {
            velocity = cruise
            progress = cruise*t + (speedRatio-cruise)*entry/2
        }
        let f = min(1,max(0,progress))
        #endif
        let speed = abs(b-a)*velocity/duration
        let s = a+(b-a)*f
        let sign = b < a ? -1.0 : 1.0
        let front = street.point(s+wheelbase*sign)
        let back = street.point(s-wheelbase*sign)
        let hub = street.point(s)
        let origin = street.point(a)
        let weight = pow(max(0,1-t*4),2)
        let position = MKMapPoint(x:hub.x+(initial.x-origin.x)*weight,
                                  y:hub.y+(initial.y-origin.y)*weight)
        let heading = atan2(front.x-back.x,back.y-front.y)
        let delta = heading-initialAngle
        let turn = atan2(sin(delta),cos(delta))
        let u = min(1,t*6)
        return (position,initialAngle + turn*u*u*(3-2*u),speed)
    }
}

// The motor has already interpolated the position. Filter only the camera's
// yaw, taking the short arc across north, and pin the motor's ground anchor.
struct FollowPose {
    let target: MKMapPoint
    let anchor: CGPoint
    let turn: Double

    init(position: MKMapPoint, heading: Double, bearing: Double, elapsed: Double,
         bounds: CGRect, reduced: Bool) {
        target = position
        anchor = CGPoint(x:bounds.midX,y:bounds.midY)
        #if canImport(RoutivioRadar)
        turn = followTurn(heading: heading, bearing: bearing, elapsed: elapsed, reduced: reduced)
        #else
        let difference = heading - bearing
        let delta = atan2(sin(difference),cos(difference))
        turn = reduced || abs(delta) <= 0.003 ? 0 : delta * (1-exp(-4*min(0.05,max(0,elapsed))))
        #endif
    }
}

// Multi-car consists are drawn car by car, each at its own arc distance behind
// the lead car, so a train or tram bends with the track instead of staying rigid.

// Real rolling-stock dimensions in metres. Sources are noted per entry; where a
// city or mode has no verified spec, a clearly named generic default is used.
struct RollingStock {
    enum Joint { case coupling, articulation }

    var name: String
    // Length of one car (or articulated section) and body width, in metres.
    var carLength: Double
    var width: Double
    // Visual gap between coupled cars, or the short bellows between tram sections.
    var gap: Double
    var cars: Int
    var joint: Joint
    // Per-section lengths, lead first. Empty means every car has `carLength`.
    var sections: [Double] = []

    static func stock(for product: TransitProduct, line: String, berlin: Bool) -> RollingStock? {
        switch product {
        case .bus, .ferry, .unknown: return nil
        case .tram:
            guard berlin else { return .genericTram }
            // Bombardier Flexity Berlin, strassenbahn-online.de "Technische Daten:
            // Bombardier - FLEXITY Berlin": 5-part F6E/F6Z length (car body) 30,800 mm,
            // 7-part F8E/F8Z 40,000 mm, width 2,400 mm. MetroTram lines (M1-M17) mostly
            // run the 7-part cars; other lines the 5-part cars. Section lengths are not
            // published there, so the body is split into equal sections.
            let metro = line.uppercased().hasPrefix("M")
            let n = metro ? 7 : 5
            let total = metro ? 40.0 : 30.8
            return RollingStock(name: metro ? "Flexity Berlin 7-part" : "Flexity Berlin 5-part",
                                carLength: total/Double(n), width: 2.4, gap: 0.5, cars: n, joint: .articulation,
                                sections: Array(repeating: total/Double(n), count: n))
        case .subway:
            guard berlin else { return .genericMetro }
            // Small profile (Kleinprofil, U1-U4): BVG Class HK, Wikipedia "BVG Class HK":
            // width 2.3 m, car length 12.63 m (13.165 m end cars), 4 cars per set.
            // Large profile (Grossprofil, U5-U9): BVG Class H, Wikipedia "BVG Class H":
            // width 2.65 m, car length 16.45 m (16.47 m end cars), 6 cars per set.
            // Two sets are commonly coupled, so small-profile trains are drawn with 8 cars.
            let digits = line.uppercased().drop { $0 != "U" }.dropFirst().prefix { $0.isNumber }
            if ["1", "2", "3", "4"].contains(String(digits)) {
                return RollingStock(name: "U-Bahn Kleinprofil (HK)", carLength: 12.63, width: 2.3, gap: 0.6,
                                    cars: 8, joint: .coupling)
            }
            return RollingStock(name: "U-Bahn Grossprofil (H)", carLength: 16.46, width: 2.65, gap: 0.6,
                                cars: 6, joint: .coupling)
        case .suburban:
            guard berlin else { return .genericSuburban }
            // Berlin S-Bahn DB Class 481/482, Wikipedia "DBAG Class 481": quarter train
            // (2 cars) 36.8 m, width 3,000 mm (outer frame); two half-trains form an
            // 8-car Vollzug. Class 483/484: 2-car unit 36.8 m, 4-car unit 73.6 m.
            return RollingStock(name: "S-Bahn BR 481/483/484", carLength: 18.4, width: 3.0, gap: 0.8,
                                cars: 8, joint: .coupling)
        case .regional, .express:
            guard berlin else { return .genericRegional }
            // Regional double-deck coaches: Bombardier double-deck coach, CFL fleet data
            // "Doppelstockwagen": overall length 26.80 m, width 2.784 m.
            return RollingStock(name: "Regional double-deck coach", carLength: 26.8, width: 2.784, gap: 0.9,
                                cars: 5, joint: .coupling)
        }
    }

    // Generic defaults for Transitous cities without a verified spec. These are
    // placeholders named as such, not measurements of any specific fleet.
    static let genericTram = RollingStock(name: "Generic tram (default)", carLength: 6.6, width: 2.4, gap: 0.5,
                                          cars: 5, joint: .articulation, sections: Array(repeating: 6.6, count: 5))
    static let genericMetro = RollingStock(name: "Generic metro (default)", carLength: 16.0, width: 2.65, gap: 0.6,
                                           cars: 6, joint: .coupling)
    static let genericSuburban = RollingStock(name: "Generic suburban train (default)", carLength: 20.0, width: 3.0,
                                              gap: 0.8, cars: 6, joint: .coupling)
    static let genericRegional = RollingStock(name: "Generic regional train (default)", carLength: 26.4, width: 2.8,
                                              gap: 0.9, cars: 5, joint: .coupling)

    func length(of car: Int) -> Double {
        sections.indices.contains(car) ? sections[car] : carLength
    }

    // Distance from the centre of the lead car to the centre of car k, metres.
    func offset(of car: Int) -> Double {
        guard car > 0 else { return 0 }
        var d = 0.0
        for k in 1...car { d += (length(of: k-1) + length(of: k))/2 + gap }
        return d
    }

    var totalLength: Double {
        (0..<cars).reduce(0) { $0 + length(of: $1) } + Double(cars-1)*gap
    }
}

struct CarPose {
    var point: MKMapPoint
    var angle: Double
    // True when the car's arc distance fell before the start of the known route
    // and was clamped to the route start.
    var clamped = false
}

enum Consist {
    static func cars(for product: TransitProduct) -> Int {
        RollingStock.stock(for: product, line: "", berlin: false)?.cars ?? 1
    }

    // Minimum drawn car length in screen points. Below it the whole consist is
    // enlarged uniformly, so proportions between modes stay true.
    static let minimumCarPoints = 16.0
    // Minimum drawn body width, so narrow cars stay legible at city zooms.
    static let minimumWidthPoints = 5.5

    // One factor for length and width, so real proportions and gaps are kept.
    static func magnification(carPoints: Double, widthPoints: Double) -> Double {
        max(1, minimumCarPoints/max(carPoints, 0.01), minimumWidthPoints/max(widthPoints, 0.01))
    }

    // Pose of every car, lead first. `offsets` are distances behind the lead in
    // map points. With a route, each car is sampled on the polyline and clamped
    // at its ends; without one (radar fix only) cars line up behind the heading.
    static func poses(lead: MKMapPoint, heading: Double, street: Street?, forward: Double,
                      offsets: [Double]) -> [CarPose] {
        var result = [CarPose(point: lead, angle: heading)]
        guard offsets.count > 1 else { return result }
        let length = street?.chain.last ?? 0
        if let street, street.nodes.count > 1, length > 0, let s = street.match(lead) {
            let sign = forward < 0 ? -1.0 : 1.0
            // Keep the rendered lead where it is drawn (it may be eased off the
            // line) and carry the same offset to the trailing cars.
            let anchor = street.point(s)
            let dx = lead.x - anchor.x, dy = lead.y - anchor.y
            for k in 1..<offsets.count {
                let spacing = offsets[k] - offsets[k-1]
                let raw = s - sign*offsets[k]
                let at = min(length, max(0, raw))
                let p = street.point(at)
                let back = street.point(at - sign*spacing*0.4)
                let front = street.point(at + sign*spacing*0.4)
                var angle = heading
                if hypot(front.x - back.x, front.y - back.y) > 1e-6 {
                    angle = atan2(front.x - back.x, back.y - front.y)
                }
                result.append(CarPose(point: MKMapPoint(x: p.x + dx, y: p.y + dy), angle: angle, clamped: raw != at))
            }
        } else {
            for k in 1..<offsets.count {
                let d = offsets[k]
                result.append(CarPose(point: MKMapPoint(x: lead.x - sin(heading)*d, y: lead.y + cos(heading)*d),
                                      angle: heading))
            }
        }
        return result
    }

    // +1 when travel follows increasing arc distance, -1 otherwise.
    static func forward(on street: Street, at p: MKMapPoint, heading: Double) -> Double {
        guard let s = street.match(p) else { return 1 }
        let reach = max(1, (street.chain.last ?? 0) * 0.001)
        let a = street.point(s - reach), b = street.point(s + reach)
        guard hypot(b.x - a.x, b.y - a.y) > 1e-9 else { return 1 }
        let tangent = atan2(b.x - a.x, a.y - b.y)
        return cos(heading - tangent) >= 0 ? 1 : -1
    }

    // Track tangent at arc position s, pointing towards the destination when known.
    static func tangent(_ street: Street, at s: Double, towards destination: Coordinate?) -> Double? {
        let a = street.point(s-55), b = street.point(s+55)
        guard hypot(b.x-a.x, b.y-a.y) > 1e-6 else { return nil }
        var sign = 1.0
        if let destination, let d = street.match(MKMapPoint(destination.clCoordinate)), abs(d-s) > 1 {
            sign = d > s ? 1 : -1
        }
        return atan2(sign*(b.x-a.x), sign*(a.y-b.y))
    }
}
