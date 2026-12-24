import Foundation
import MapKit

// The fixture is a local response. No requests reach the public service.
private final class Fixture: URLProtocol, @unchecked Sendable {
    static let data = try! Data(contentsOf:URL(fileURLWithPath:"Build/coverage/replay.json"))
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let response = HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Self.data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct Replay {
    static func area(_ y:Double,_ x:Double) -> RadarViewport {
        RadarViewport(corners:[(-1.0,-1.0),(-1,1),(1,1),(1,-1)].map {
            Coordinate(latitude:y+$0.0*0.02,longitude:x+$0.1*0.03)
        })
    }
    static func main() async throws {
        let places = try String(contentsOfFile:"Routivio/Directory/places.tsv",encoding:.utf8)
        for row in places.split(separator:"\n") {
            let fields = row.split(separator:"\t")
            precondition(area(Double(fields[4])!,Double(fields[5])!).intersectsServiceArea)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let api = TransitService(session:URLSession(configuration:config))
        _ = try await api.europeanRadar(area(50,8))
        let window = await api.europeCache!
        let rows = try JSONSerialization.jsonObject(with:Fixture.data) as! [[String:Any]]
        precondition(rows.count == 32)
        let time = ISO8601DateFormatter().date(from:"2026-01-01T10:00:30Z")!
        for row in rows {
            let stop = row["from"] as! [String:Any]
            let viewport = area(stop["lat"] as! Double,stop["lon"] as! Double)
            let start = window.update(at:time,in:viewport).vehicles
            let end = window.update(at:time.addingTimeInterval(5),in:viewport).vehicles
            let id = "eu:" + (row["trips"] as! [[String:String]])[0]["tripId"]!
            let first = start.first { $0.id == id }!
            let last = end.first { $0.id == id }!
            for frame in 0..<300 {
                let t = time.addingTimeInterval(Double(frame)/60)
                let vehicle = window.update(at:t,in:viewport).vehicles.first { $0.id == id }!
                let point = MKMapPoint(vehicle.coordinate.clCoordinate)
                let pose = FollowPose(position:point, heading:0.01, bearing:2*Double.pi-0.01,
                                      elapsed:1.0/60, bounds:CGRect(x:0,y:0,width:390,height:844),reduced:false)
                precondition(pose.anchor == CGPoint(x:195,y:422))
                precondition(pose.target.x == point.x && pose.target.y == point.y)
                precondition(pose.turn > 0 && pose.turn < 0.02)
            }
            precondition(first.coordinate != last.coordinate && start.allSatisfy { viewport.contains($0.coordinate) })
        }
        print("PASS iOS • 32 scheduled bus segments, 9600 centered follow frames and directory viewports")
    }
}
