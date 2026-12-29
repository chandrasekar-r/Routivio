import MapKit


// Operator liveries. Body colours follow the real fleets: BVG yellow for U-Bahn
// and trams, S-Bahn Berlin red with an ochre band, DB Regio red for regional trains.
struct Livery {
    var body: UIColor
    var lower: UIColor
    var band: UIColor
    var roof: UIColor
    var roofDetail: UIColor

    static func of(_ product: TransitProduct, berlin: Bool) -> Livery {
        let yellow = UIColor(red: 0.97, green: 0.80, blue: 0.09, alpha: 1)
        switch product {
        case .suburban where berlin:
            // S-Bahn Berlin: bordeaux red body, ochre band.
            return Livery(body: UIColor(red: 0.55, green: 0.11, blue: 0.19, alpha: 1),
                          lower: UIColor(red: 0.40, green: 0.08, blue: 0.14, alpha: 1),
                          band: UIColor(red: 0.86, green: 0.66, blue: 0.25, alpha: 1),
                          roof: UIColor(white: 0.62, alpha: 1), roofDetail: UIColor(white: 0.5, alpha: 1))
        case .regional, .express:
            // DB Regio traffic red.
            return Livery(body: UIColor(red: 0.80, green: 0.07, blue: 0.12, alpha: 1),
                          lower: UIColor(white: 0.55, alpha: 1),
                          band: UIColor(white: 0.88, alpha: 1),
                          roof: UIColor(white: 0.72, alpha: 1), roofDetail: UIColor(white: 0.58, alpha: 1))
        default:
            return Livery(body: yellow, lower: UIColor(red: 0.70, green: 0.56, blue: 0.05, alpha: 1),
                          band: UIColor(white: 0.12, alpha: 1), roof: UIColor(red: 0.93, green: 0.80, blue: 0.30, alpha: 1),
                          roofDetail: UIColor(white: 0.55, alpha: 1))
        }
    }
}

// The five planes live in one Core Animation 3D transform. The compositor
// rotates the finished surfaces without redrawing a mesh for each tick.
final class Motor: UIControl {
    let body3D = CATransformLayer()
    let badge = UILabel()
    // Trailing cars of a train or tram, lead excluded. Empty for buses and ferries.
    private var trailers: [CATransformLayer] = []
    private var couplings: [CALayer] = []
    private var carAngles: [Double] = []
    private var carOffsets: [CGPoint] = []
    private var shownCars = 0
    let carCount: Int
    let product: TransitProduct
    let colors: VehicleColors
    private let legacyLivery: Livery
    private var builtLegacyBody = false
    private let lineLabel: String
    private let accessibilityTitle: String
    private var railSample: (point: MKMapPoint, heading: Double)?
    private(set) var railLevel: RailLevel = .unknown
    var showsSurfaceBody: Bool { railLevel != .tunnel && (product != .subway || railLevel == .surface) }
    var usesMetal = false {
        didSet {
            guard usesMetal != oldValue else { return }
            body3D.isHidden = usesMetal
            for car in trailers { car.isHidden = usesMetal }
            for joint in couplings { joint.isHidden = usesMetal }
            lastScale = .infinity
        }
    }
    // Real dimensions for this line's rolling stock; nil for buses and ferries.
    let stock: RollingStock?
    // False until the heading comes from the route, a feed bearing or movement.
    // Until then a consist is drawn as its lead car only, never pointing north by default.
    private(set) var headingKnown = false
    // Destination of the trip, used to orient a vehicle that has not moved yet.
    private var destination: Coordinate?
    // Screen points per model point actually drawn, including true-to-scale sizing.
    private var drawnScale = 1.0
    private var lastDrawnScale = Double.infinity
    // Last route the vehicle was matched to. A straight fallback lane between
    // two fixes is not a route, so the consist keeps following the real track.
    private var track: Street?
    var fix: Coordinate
    var route: [Coordinate]
    var road: Street
    var drive: Drive?
    private var nextDrive: Drive?
    var location: MKMapPoint
    var heading = 0.0
    var stamp: Double
    var cadence: Double?
    var lastRotation = Double.infinity
    var lastPitch = Double.infinity
    var lastScale = Double.infinity
    var active = false
    var orienting: (start: Double, angle: Double, turn: Double)?

    init(_ bus: Vehicle, now: Double) {
        fix = bus.coordinate
        location = MKMapPoint(bus.coordinate.clCoordinate)
        route = bus.movementPath
        road = Street(route)
        stamp = now
        product = bus.line.product
        legacyLivery = Livery.of(product, berlin: bus.coordinate.inBerlin)
        lineLabel = bus.line.displayName
        accessibilityTitle = bus.line.displayName + ", " + bus.direction
        if product == .ferry {
            colors = VehicleColors(Livery(body: .systemTeal, lower: .systemBlue, band: .white,
                                          roof: UIColor(white: 0.86, alpha: 1), roofDetail: .gray))
        } else {
            colors = VehicleColors(Livery.of(product, berlin: bus.coordinate.inBerlin))
        }
        stock = RollingStock.stock(for: product, line: bus.line.name, berlin: bus.coordinate.inBerlin)
        carCount = stock?.cars ?? 1
        super.init(frame:CGRect(x:0,y:0,width:44,height:48))
        destination = Self.destination(of: bus)
        if let s = road.match(location) {
            location = road.point(s)
            heading = Consist.tangent(road, at: s, towards: destination) ?? heading
            headingKnown = true
        } else if let bearing = bus.bearing {
            heading = bearing * .pi/180
            headingKnown = true
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = accessibilityTitle
        if road.nodes.count > 1 { track = road }
        badge.text = bus.line.displayName
        badge.layer.zPosition = 1000
        badge.font = .systemFont(ofSize:11,weight:.heavy)
        badge.textAlignment = .center
        badge.textColor = .white
        badge.backgroundColor = UIColor(white:0.06,alpha:0.95)
        badge.layer.borderColor = bus.line.paint.cgColor
        badge.layer.borderWidth = 2
        badge.layer.cornerRadius = 6
        badge.clipsToBounds = true
        let w = max(32,badge.intrinsicContentSize.width+12)
        badge.frame = CGRect(x:22-w/2,y:-19,width:w,height:19)
        addSubview(badge)
    }
    private func prepareLegacyBody() {
        guard !builtLegacyBody else { return }
        builtLegacyBody = true
        let line = badge.layer.borderColor.map { UIColor(cgColor: $0) } ?? .white
        body3D.position = CGPoint(x:22,y:24)
        layer.addSublayer(body3D)
        if let stock {
            // True proportions: model units are metres times `pointsPerMetre`, with
            // the reference width of the old model (12 pt) kept for a 2.4 m body.
            buildStock(stock, livery: legacyLivery, line: line)
        } else {
            let length: CGFloat = product == .bus ? 31 : product == .ferry ? 29 : 40
            let width: CGFloat = product == .ferry ? 17 : 12
            let paint: UIColor = product == .ferry ? .systemTeal : UIColor(red:1,green:0.76,blue:0.03,alpha:1)
            buildCar(into: body3D, length: length, width: width, height: 12, paint: paint,
                     windows: product == .bus ? 5 : 7, line: line, lead: true)
        }
    }

    required init?(coder: NSCoder) { nil }


    // Model points per metre for consists.
    static let pointsPerMetre: CGFloat = 5

    func updateRailLevel() {
        guard product == .subway || product == .suburban || product == .regional || product == .express else { return }
        if let sample = railSample, sample.point.distance(to: location) < 1.5,
           cos(sample.heading - heading) > 0.97 { return }
        railSample = (location, heading)
        let level = RailLevelMap.berlin.level(at: location, heading: headingKnown ? heading : nil, product: product)
        guard level != railLevel else { return }
        railLevel = level
        badge.text = level == .tunnel ? "↓ " + lineLabel : lineLabel
        accessibilityLabel = level == .tunnel ? "Underground, " + accessibilityTitle : accessibilityTitle
        let width = max(32, badge.intrinsicContentSize.width + 12)
        badge.frame = CGRect(x: 22-width/2, y: badge.frame.minY, width: width, height: badge.frame.height)
        lastScale = .infinity
    }

    private func buildStock(_ stock: RollingStock, livery: Livery, line: UIColor) {
        let ppm = Self.pointsPerMetre
        let width = CGFloat(stock.width)*ppm
        let height: CGFloat = 2.6*ppm
        let articulated = stock.joint == .articulation
        for k in 0..<stock.cars {
            let body: CATransformLayer
            if k == 0 {
                body = body3D
            } else {
                body = CATransformLayer()
                body.position = CGPoint(x:22,y:24)
                body.isHidden = true
                layer.insertSublayer(body, below: body3D)
                trailers.append(body)
                let coupling = CALayer()
                // Articulation bellows are dark and nearly as wide as the body;
                // couplings between separate cars are narrower bars.
                coupling.backgroundColor = UIColor(white: articulated ? 0.22 : 0.14, alpha: 1).cgColor
                let cw = articulated ? width*0.82 : width*0.3
                coupling.bounds = CGRect(x:0,y:0,width:cw,height:CGFloat(stock.gap)*ppm + (articulated ? 0.6 : 1.2))
                coupling.cornerRadius = articulated ? 0.5 : 1
                coupling.position = CGPoint(x:22,y:24)
                coupling.isHidden = true
                layer.insertSublayer(coupling, below: body)
                couplings.append(coupling)
            }
            let length = CGFloat(stock.length(of: k))*ppm
            let frontCab = k == 0
            let rearCab = k == stock.cars-1
            buildShapedCar(into: body, length: length, width: width, height: height, livery: livery,
                           frontCab: frontCab, rearCab: rearCab, line: line, doubleDeck: product == .regional || product == .express)
        }
    }

    // One car in model units, with tapered cab ends where the car leads or ends
    // the consist, side windows, doors and the livery bands.
    private func buildShapedCar(into body: CATransformLayer, length: CGFloat, width: CGFloat, height: CGFloat,
                                livery: Livery, frontCab: Bool, rearCab: Bool, line: UIColor, doubleDeck: Bool) {
        func mark(_ parent: CALayer, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: UIColor) {
            let part = CALayer()
            part.frame = CGRect(x:x,y:y,width:w,height:h)
            part.backgroundColor = color.cgColor
            parent.addSublayer(part)
        }
        // A single clockwise footprint defines both the roof and the vertical
        // faces. Each cab has two bevels that meet the long sides exactly.
        let w = width/2, l = length/2
        let bevel = min(length*0.16, width*0.28)
        let front = frontCab ? bevel : 0
        let rear = rearCab ? bevel : 0
        let footprint = [
            CGPoint(x:-w+front,y:-l), CGPoint(x:w-front,y:-l),
            CGPoint(x:w,y:-l+front), CGPoint(x:w,y:l-rear),
            CGPoint(x:w-rear,y:l), CGPoint(x:-w+rear,y:l),
            CGPoint(x:-w,y:l-rear), CGPoint(x:-w,y:-l+front)
        ]
        let glass = UIColor(red:0.06,green:0.11,blue:0.16,alpha:1)
        for i in footprint.indices {
            let a = footprint[i], b = footprint[(i+1) % footprint.count]
            let dx = b.x-a.x, dy = b.y-a.y
            let span = hypot(dx,dy)
            guard span > 0 else { continue }
            let wall = CALayer()
            wall.bounds = CGRect(x:0,y:0,width:span,height:height)
            wall.position = CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)
            wall.zPosition = height/2
            wall.backgroundColor = livery.body.cgColor
            wall.isDoubleSided = false
            // Local X follows the edge and local Y points up from the track.
            let along = CATransform3DMakeRotation(atan2(dy,dx),0,0,1)
            wall.transform = CATransform3DRotate(along,.pi/2,1,0,0)
            body.addSublayer(wall)
            mark(wall,0,0,span,height*0.24,livery.lower)
            mark(wall,0,height*0.24,span,height*0.08,livery.band)
            if dx == 0 {
                let bays = max(2,Int(span/(width*0.62)))
                let step = span/CGFloat(bays)
                for j in 0..<bays {
                    let x = step*(CGFloat(j)+0.1)
                    if doubleDeck {
                        mark(wall,x,height*0.32,step*0.8,height*0.22,glass)
                        mark(wall,x,height*0.65,step*0.8,height*0.22,glass)
                    } else {
                        mark(wall,x,height*0.42,step*0.8,height*0.42,glass)
                    }
                }
            } else if (i == 0 && frontCab) || (i == 4 && rearCab) {
                mark(wall,span*0.06,height*0.4,span*0.88,height*0.48,glass)
                for x in [span*0.08,span*0.74] {
                    mark(wall,x,height*0.15,span*0.18,height*0.1,i == 0 ? .white : .red)
                }
            }
        }
        let roof = CAShapeLayer()
        roof.bounds = CGRect(x:0,y:0,width:width,height:length)
        roof.position = .zero
        roof.zPosition = height
        let outline = CGMutablePath()
        outline.addLines(between:footprint,transform:CGAffineTransform(translationX:w,y:l))
        outline.closeSubpath()
        roof.path = outline
        roof.fillColor = livery.roof.cgColor
        body.addSublayer(roof)

        // Keep the roof details legible in the overhead map.
        let usable = length - width*0.9
        let windows = max(2, Int(usable/(width*0.62)))
        let step = usable/CGFloat(windows)
        for side: CGFloat in [-1, 1] {
            for i in 0..<windows {
                let y = length/2 - usable/2 + CGFloat(i)*step + step*0.18
                let x = side < 0 ? width*0.08 : width*0.78
                mark(roof, x, y, width*0.14, step*0.62, glass)
            }
        }
        if doubleDeck {
            for i in 0..<windows {
                let y = length/2 - usable/2 + CGFloat(i)*step + step*0.18
                mark(roof, width*0.3, y, width*0.4, step*0.62, glass.withAlphaComponent(0.8))
            }
        } else {
            mark(roof, width*0.32, length*0.42, width*0.36, length*0.16, livery.roofDetail)
        }
        if frontCab {
            // Windscreen at the leading cab.
            mark(roof, width*0.2, width*0.32, width*0.6, width*0.2, glass)
            mark(roof, width*0.12, length - width*0.3, width*0.76, width*0.16, line)
        }
        if rearCab && !frontCab {
            mark(roof, width*0.2, length - width*0.52, width*0.6, width*0.2, glass)
        }
    }

    // Builds one 3D box car (roof, sides, cabs) inside `body`, used for buses and ferries.
    private func buildCar(into body: CATransformLayer, length: CGFloat, width: CGFloat, height: CGFloat,
                          paint: UIColor, windows: Int, line: UIColor, lead: Bool) {
        func panel(_ w: CGFloat,_ h: CGFloat,_ x: CGFloat,_ y: CGFloat,_ z: CGFloat,
                   _ ax: CGFloat,_ ay: CGFloat,_ color: UIColor) -> CALayer {
            let face = CALayer()
            face.bounds = CGRect(x:0,y:0,width:w,height:h)
            face.position = CGPoint(x:x,y:y)
            face.zPosition = z
            face.transform = ax == 0 && ay == 0 ? CATransform3DIdentity : CATransform3DMakeRotation(.pi/2,ax,ay,0)
            face.backgroundColor = color.cgColor
            face.cornerRadius = 1
            body.addSublayer(face)
            return face
        }
        func mark(_ face: CALayer,_ x: CGFloat,_ y: CGFloat,_ w: CGFloat,_ h: CGFloat,_ color: UIColor) {
            let part = CALayer()
            part.frame = CGRect(x:x,y:y,width:w,height:h)
            part.backgroundColor = color.cgColor
            part.cornerRadius = 0.6
            face.addSublayer(part)
        }
        let glass = UIColor(red:0.05,green:0.12,blue:0.18,alpha:1)
        for sign: CGFloat in [-1,1] {
            let side = panel(height,length,sign*width/2,0,height/2,0,sign,paint)
            let step = (length-2)/CGFloat(windows)
            for i in 0..<windows {
                mark(side,sign == 1 ? 2 : 4,1+CGFloat(i)*step,6,step-0.8,glass)
            }
            let cab = panel(width,height,0,sign*length/2,height/2,-sign,0,paint)
            mark(cab,1,sign < 0 ? 1 : 5,width-2,6,glass)
            for x in [CGFloat(1),width-4] { mark(cab,x,sign < 0 ? 9 : 1,3,2,sign < 0 ? .white : .red) }
        }
        let top = panel(width,length,0,0,height,0,0,UIColor(white:0.91,alpha:1))
        top.transform = CATransform3DIdentity
        mark(top,0,0,width,5,paint)
        mark(top,2,1,width-4,2,glass)
        mark(top,2,9,width-4,length/3,.lightGray)
        for offset in [CGFloat(11),14,17] { mark(top,3,offset,width-6,1,.gray) }
        mark(top,1,length-4,width-2,3,line)
    }

    // A timetable segment has both endpoints and times on its first update.
    // Advance immediately, but never project beyond the stop or a missed poll.
    func schedule(_ v: Vehicle, now: Double) {
        guard let interval = v.segmentTime, interval.duration > 0 else { return }
        advance(now)
        let date = Date()
        let duration = min(8,interval.end.timeIntervalSince(date))
        guard duration > 0, let length = road.chain.last else { return }
        let fraction = max(0,date.timeIntervalSince(interval.start)/interval.duration)
        let start = length*fraction
        let end = min(length,start+length*duration/interval.duration)
        let unit = MKMapPointsPerMeterAtLatitude(v.coordinate.latitude)
        if location.distance(to:road.point(start)) > 100 { location = road.point(start) }
        orienting = nil
        fix = v.coordinate
        recovery = nil
        drive = Drive(street:road,a:start,b:end,began:now,duration:duration,initial:location,
                      initialAngle:heading,speedRatio:1,wheelbase:unit*(v.line.product == .bus ? 6 : 10),timed:true)
        nextDrive = nil
        if let next = v.continuation, interval.end.timeIntervalSince(date) <= 8 {
            let street = Street(next.path)
            guard let total = street.chain.last, total > 0, next.duration > 0 else { return }
            let bridge = min(2, next.duration)
            nextDrive = Drive(street:street,a:0,b:total*bridge/next.duration,began:now+duration,
                              duration:bridge,initial:road.point(end),initialAngle:heading,speedRatio:1,
                              wheelbase:unit*(v.line.product == .bus ? 6 : 10),timed:true)
        }
    }

    func receive(_ v: Vehicle, now: Double, reduce: Bool) {
        if v.movementPath != route {
            route = v.movementPath
            road = Street(route)
            if road.nodes.count > 1 { track = road }
            destination = Self.destination(of: v) ?? destination
            if !headingKnown, drive == nil, let s = road.match(location) {
                // The route arrived after the first fix: take the heading from the track.
                if let t = Consist.tangent(road, at: s, towards: destination) {
                    heading = t
                    headingKnown = true
                    orienting = nil
                }
            } else if drive == nil, let s = road.match(location) {
                let a = road.point(s-60), b = road.point(s+60)
                let delta = atan2(b.x-a.x,a.y-b.y)-heading
                orienting = (now,heading,atan2(sin(delta),cos(delta)))
                if reduce { advance(now+1) }
            }
        }
        if v.segmentTime != nil && !reduce {
            schedule(v, now:now)
            return
        }
        nextDrive = nil
        guard v.coordinate != fix else { return }
        advance(now)
        let elapsed = now-stamp
        stamp = now
        fix = v.coordinate
        let raw = MKMapPoint(fix.clCoordinate)
        let unit = MKMapPointsPerMeterAtLatitude(fix.latitude)
        let gap = hypot(location.x-raw.x,location.y-raw.y)
        let current = drive?.pose(now).speed ?? 0
        var lane = road
        var a = lane.match(location), b = lane.match(raw)
        if a == nil || b == nil || abs((a ?? 0)-(b ?? 0)) > gap*3+unit*25 {
            lane = Street([Coordinate(location.coordinate),fix])
            a = 0
            b = lane.chain.last
        }
        guard let start = a, let finish = b, abs(start-finish) > unit*0.45, gap < unit*900 else {
            drive = nil
            location = raw
            return
        }
        // Only distinct fixes count. Adapt quickly to sparse reports but
        // shrink the buffer gradually so a single fast poll cannot drain it.
        if elapsed >= 2 {
            let sample = min(15,max(5,elapsed))
            cadence = max(sample, (cadence ?? sample)*0.72 + sample*0.28)
        }
        // Keep enough distance for a missed 5 s poll plus network jitter.
        // Begin braking at the expected fix, rather than stopping 3.2 s later.
        // An early replacement inherits the current speed. With no replacement
        // the bus eases to rest at the last confirmed point, never beyond it.
        let braking = v.line.product == .bus ? 7.5 : nil
        let length = (cadence ?? 5) + (braking ?? 3.2)
        #if DEBUG
        if LocationManager.gpsBusTest && v.line.product == .bus {
            print("BusFix",v.line.name,"elapsed",elapsed,"previousSpeed",current/unit,"window",length)
        }
        #endif
        orienting = nil
        recovery = nil
        drive = Drive(street:lane,a:start,b:finish,began:now,duration:length,initial:location,
                      initialAngle:heading,speedRatio:min(2,current*length/abs(finish-start)),
                      wheelbase:unit*(v.line.product == .bus ? 6 : 10),brakingDuration:braking)
        advance(reduce ? now+length : now)
    }

    // Keep both scheduled legs intact. Resume one frame beyond the last
    // rendered pose and repay the missing time at up to 1.75x normal speed.
    private var recovery: (start: Double, lag: Double)?

    func recover(after gap: Double, at time: Double) {
        guard let path = drive, path.began <= time-gap+0.02 else { return }
        if gap >= 6 {
            // After a long display pause, rejoin from the last visible pose.
            // Replaying the entire pause would keep the marker behind the feed.
            guard let start = path.street.match(location),
                  abs(path.b - start) > 0.01 else { return }
            let distance = location.distance(to: path.street.point(path.b))
            drive = Drive(street: path.street, a: start, b: path.b, began: time,
                          duration: min(8, max(2.5, distance / 9)), initial: location,
                          initialAngle: heading, speedRatio: 0, wheelbase: path.wheelbase)
            nextDrive = nil
            recovery = nil
            return
        }
        recovery = (time, gap - 1.0/60)
    }

    func advance(_ timestamp: Double) {
        var time = timestamp
        if let recovery {
            let lag = max(0, recovery.lag - max(0,timestamp-recovery.start)*0.75)
            time -= lag
            if lag == 0 { self.recovery = nil }
        }
        if let rotation = orienting {
            let t = min(1,max(0,(time-rotation.start)/0.55))
            heading = rotation.angle + rotation.turn*t*t*(3-2*t)
            if t >= 1 { orienting = nil }
        }
        guard let path = drive else { return }
        let state = path.pose(time)
        location = state.point
        heading = state.angle
        headingKnown = true
        if time >= path.began+path.duration {
            drive = nil
            if var next = nextDrive, time < next.began+next.duration {
                next.initialAngle = heading
                drive = next
                let pose = next.pose(time)
                location = pose.point
                heading = pose.angle
            }
            nextDrive = nil
        }
    }


    // Last stopover with a coordinate: the destination, which lies ahead.
    private static func destination(of v: Vehicle) -> Coordinate? {
        v.nextStopovers.last(where: { $0.coordinate != nil })?.coordinate
    }

    // The route used to lay out trailing cars, if the lead is still on it.
    var consistStreet: Street? {
        guard carCount > 1 else { return nil }
        if road.nodes.count > 1, road.match(location) != nil { return road }
        if let track, track.match(location) != nil { return track }
        return nil
    }

    // Model points to screen points at the current camera distance.
    private(set) var modelScale = 1.0

    // `unitScale` is screen points per model point for a true-to-scale consist.
    func place(_ point: CGPoint, camera: MKMapCamera, selected: Bool, cars: [CarPose] = [],
               offsets: [CGPoint] = [], axes: [CGPoint] = [], unitScale: Double = 1) {
        center = point
        // No route, bearing or movement yet: show only the compact line badge.
        let unknown = stock != nil && !headingKnown
        let hideBody = unknown || usesMetal || !showsSurfaceBody
        if !hideBody { prepareLegacyBody() }
        if body3D.isHidden != hideBody { body3D.isHidden = hideBody }
        if unknown {
            for car in trailers where !car.isHidden { car.isHidden = true }
            for joint in couplings where !joint.isHidden { joint.isHidden = true }
        }
        center = point
        let angle = heading - camera.heading * .pi/180
        let pitch = camera.pitch * .pi/180
        var scale = (selected ? 1.45 : 1.0)*min(1.15,max(0.6,1300/camera.centerCoordinateDistance))
        if stock != nil { scale = unitScale }
        modelScale = scale
        drawnScale = scale
        if active != selected || layer.zPosition != (selected ? 4 : 3) {
            active = selected
            layer.zPosition = selected ? 4 : 3
            badge.layer.borderWidth = selected ? 3 : 2
        }
        if usesMetal {
            badge.frame.origin.y = -3 - 22 * scale
            carOffsets = offsets
            shownCars = 1
            for index in cars.indices.dropFirst() {
                if cars[index].clamped && cars[index].point.distance(to: cars[index - 1].point) < 1e-6 { break }
                shownCars += 1
            }
            return
        }
        let moved = carCount > 1 && (offsets != carOffsets || cars.map(\.angle) != carAngles)
        guard moved || abs(lastRotation-angle)>0.001 || lastPitch != pitch || lastScale != scale
                || abs(lastDrawnScale-scale) > 0.001 else { return }
        lastDrawnScale = scale
        lastRotation = angle
        lastPitch = pitch
        lastScale = scale
        let tilt = CATransform3DMakeRotation(pitch,1,0,0)
        let depthPerPoint = tan(pitch)
        func bodyTransform(_ index: Int, _ rotation: Double) -> CATransform3D {
            let yaw = CATransform3DRotate(tilt,rotation,0,0,1)
            var transform = CATransform3DScale(yaw,scale,scale,scale)
            // Model +Y runs from the front to the rear. Preserve width and
            // height while matching the projected track along this axis.
            if axes.indices.contains(index), axes[index].x.isFinite, axes[index].y.isFinite {
                transform.m21 = axes[index].x
                transform.m22 = axes[index].y
                transform.m23 = axes[index].y * depthPerPoint
            }
            return transform
        }
        body3D.transform = bodyTransform(0, angle)
        badge.frame.origin.y = -3 - 22*scale
        guard carCount > 1 else { return }
        carOffsets = offsets
        carAngles = cars.map(\.angle)
        shownCars = 1
        for i in trailers.indices {
            let k = i+1
            let car = trailers[i], coupling = couplings[i]
            // Hide cars that were clamped onto the route end on top of another car.
            var show = k < cars.count && k < offsets.count
            if show && cars[k].clamped && cars[k].point.distance(to: cars[k-1].point) < 1e-6 { show = false }
            let hideCar = !show || usesMetal || !showsSurfaceBody
            if car.isHidden != hideCar { car.isHidden = hideCar }
            if coupling.isHidden != hideCar { coupling.isHidden = hideCar }
            guard show else { continue }
            shownCars += 1
            let offset = offsets[k]
            let carAngle = cars[k].angle - camera.heading * .pi/180
            car.position = CGPoint(x: 22 + offset.x, y: 24 + offset.y)
            // Cars lower on the tilted map are closer to the viewer. Draw them
            // over distant cab ends, even when the tail curves past the lead.
            car.zPosition = offset.y * depthPerPoint
            car.transform = bodyTransform(k, carAngle)
            let previous = k == 1 ? CGPoint.zero : offsets[k-1]
            coupling.zPosition = (previous.y + offset.y)/2 * depthPerPoint
            coupling.position = CGPoint(x: 22 + (previous.x + offset.x)/2, y: 24 + (previous.y + offset.y)/2)
            let joint = atan2(offset.x - previous.x, previous.y - offset.y)
            coupling.setAffineTransform(CGAffineTransform(rotationAngle: joint).scaledBy(x: scale, y: scale))
        }
    }

    // The line label and trailing cars extend beyond the control's bounds.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if super.point(inside: point, with: event) { return true }
        if !badge.isHidden && badge.frame.contains(point) { return true }
        guard carCount > 1 else { return false }
        let reach = CGFloat((stock?.carLength ?? 3) * Double(Self.pointsPerMetre) * modelScale) * 0.5 + 6
        for (i, offset) in carOffsets.enumerated() where i > 0 && i < shownCars {
            let c = CGPoint(x: 22 + offset.x, y: 24 + offset.y)
            if hypot(point.x - c.x, point.y - c.y) <= reach { return true }
        }
        return false
    }
}
