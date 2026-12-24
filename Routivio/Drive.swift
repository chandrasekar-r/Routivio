import MapKit

// Route distances and interpolation share one map-point coordinate system.
struct Street {
    var nodes: [MKMapPoint] = []
    var chain: [Double] = []
    init(_ points: [Coordinate]) {
        for coordinate in points {
            let p = MKMapPoint(coordinate.clCoordinate)
            let d = nodes.last.map { hypot(p.x - $0.x, p.y - $0.y) } ?? 0
            if !nodes.isEmpty && d < 0.001 { continue }
            chain.append((chain.last ?? 0) + d)
            nodes.append(p)
        }
    }

    func match(_ p: MKMapPoint) -> Double? {
        guard nodes.count > 1 else { return nil }
        var best = MKMapPointsPerMeterAtLatitude(p.coordinate.latitude) * 50
        var result: Double?
        for i in 1..<nodes.count {
            let a = nodes[i-1], b = nodes[i]
            let dx = b.x-a.x, dy = b.y-a.y
            let f = min(1,max(0,((p.x-a.x)*dx + (p.y-a.y)*dy)/(dx*dx+dy*dy)))
            let error = hypot(p.x-a.x-dx*f,p.y-a.y-dy*f)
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
        let speed = abs(b-a)*velocity/duration
        let s = a+(b-a)*f
        let sign = b < a ? -1.0 : 1.0
        let front = street.point(s+wheelbase*sign)
        let back = street.point(s-wheelbase*sign)
        let hub = street.point(s)
        let rounded = hub.towards(front.towards(back,0.5),min(0.32,4*f,4*(1-f)))
        let origin = street.point(a)
        let weight = pow(max(0,1-t*4),2)
        let position = MKMapPoint(x:rounded.x+(initial.x-origin.x)*weight,
                                  y:rounded.y+(initial.y-origin.y)*weight)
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
        let difference = heading - bearing
        let delta = atan2(sin(difference),cos(difference))
        turn = reduced || abs(delta) <= 0.003 ? 0 : delta * (1-exp(-4*min(0.05,max(0,elapsed))))
    }
}
