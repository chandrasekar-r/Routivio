// Standalone MapKit test. See BUILD_ON_MAC.md for the source list.
import MapKit
@main struct BusMotion {
    static func main() {
        let lane = Street([Coordinate(latitude:52.52,longitude:13.41), Coordinate(latitude:52.52,longitude:13.412)])
        let end = lane.chain.last!
        for cadence in [5.0, 10.0, 15.0] {
            for ratio in [0.0, 0.6, 1.0, 2.0] {
                let drive = Drive(street:lane,a:0,b:end,began:0,duration:cadence+7.5,
                                  initial:lane.point(0),initialAngle:.pi/2,speedRatio:ratio,wheelbase:60,brakingDuration:7.5)
                let late = cadence+3.2+1.258592
                precondition(drive.pose(late).speed > 0)
                var last = drive.pose(0).point
                for frame in 1...Int(drive.duration*60) {
                    let p = drive.pose(Double(frame)/60).point
                    precondition(p.x > last.x && p.x <= lane.point(end).x)
                    last = p
                }
                let stopped = drive.pose(drive.duration+5)
                precondition(stopped.speed == 0 && stopped.point.distance(to:lane.point(end)) < 0.001)
            }
        }
        print("PASS — 12 delayed-fix cases, monotonic movement at 60 Hz and no overshoot")
    }
}
