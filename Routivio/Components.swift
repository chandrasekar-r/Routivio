import MapKit

// The five planes live in one Core Animation 3D transform. The compositor
// rotates the finished surfaces without redrawing a mesh for each tick.
final class Motor: UIControl {
    let body3D = CATransformLayer()
    let badge = UILabel()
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
        super.init(frame:CGRect(x:0,y:0,width:44,height:48))
        if let s = road.match(location) {
            let p = road.point(s-55), q = road.point(s+55)
            heading = atan2(q.x-p.x,p.y-q.y)
            location = road.point(s)
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = bus.line.displayName + ", " + bus.direction
        let product = bus.line.product
        let length: CGFloat = product == .bus ? 31 : product == .ferry ? 29 : 40
        let width: CGFloat = product == .ferry ? 17 : 12
        let height: CGFloat = 12
        let paint: UIColor
        switch product {
        case .suburban: paint = .systemRed
        case .ferry: paint = .systemTeal
        case .express,.regional: paint = .systemGray5
        default: paint = UIColor(red:1,green:0.76,blue:0.03,alpha:1)
        }
        body3D.position = CGPoint(x:22,y:24)
        layer.addSublayer(body3D)
        func panel(_ w: CGFloat,_ h: CGFloat,_ x: CGFloat,_ y: CGFloat,_ z: CGFloat,
                   _ ax: CGFloat,_ ay: CGFloat,_ color: UIColor) -> CALayer {
            let face = CALayer()
            face.bounds = CGRect(x:0,y:0,width:w,height:h)
            face.position = CGPoint(x:x,y:y)
            face.zPosition = z
            face.transform = ax == 0 && ay == 0 ? CATransform3DIdentity : CATransform3DMakeRotation(.pi/2,ax,ay,0)
            face.backgroundColor = color.cgColor
            face.cornerRadius = 1
            body3D.addSublayer(face)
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
            let count = product == .bus ? 5 : 7
            let step = (length-2)/CGFloat(count)
            for i in 0..<count {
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
        mark(top,1,length-4,width-2,3,bus.line.paint)
        badge.text = bus.line.displayName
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
    required init?(coder: NSCoder) { nil }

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
            if drive == nil, let s = road.match(location) {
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

    func place(_ point: CGPoint, camera: MKMapCamera, selected: Bool) {
        center = point
        let angle = heading - camera.heading * .pi/180
        let pitch = camera.pitch * .pi/180
        let scale = (selected ? 1.45 : 1.0)*min(1.15,max(0.6,1300/camera.centerCoordinateDistance))
        if active != selected {
            active = selected
            layer.zPosition = selected ? 3 : 0
            badge.layer.borderWidth = selected ? 3 : 2
        }
        guard abs(lastRotation-angle)>0.001 || lastPitch != pitch || lastScale != scale else { return }
        lastRotation = angle
        lastPitch = pitch
        lastScale = scale
        let tilt = CATransform3DMakeRotation(pitch,1,0,0)
        let yaw = CATransform3DRotate(tilt,angle,0,0,1)
        body3D.transform = CATransform3DScale(yaw,scale,scale,scale)
        badge.frame.origin.y = -3 - 22*scale
    }
}
