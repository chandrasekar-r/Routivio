import Foundation
import CoreLocation

private final class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var response = "[]"
    nonisolated(unsafe) static var calls = 0
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.calls += 1
        if Self.response == "timeout" {
            client?.urlProtocol(self,didFailWithError:URLError(.timedOut))
            return
        }
        let http = HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:http,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(Self.response.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
@main struct StopFallback {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let service = TransitService(session:URLSession(configuration:config))
        let point = CLLocationCoordinate2D(latitude:35.895,longitude:14.509)
        for response in ["[]","timeout"] {
            Stub.response = response
            let stop = try await service.nearbyStops(at:point).first!
            precondition(stop.id.hasPrefix("osm:") && stop.mappedLines != nil)
            let calls = Stub.calls
            let departures = try await service.departures(stopID:stop.id)
            precondition(departures.isEmpty && Stub.calls == calls)
        }
        Stub.response = #"[{"stopId":"provider","name":"Board","lat":35.895,"lon":14.509}]"#
        let preferred = try await service.nearbyStops(at:point)
        precondition(preferred.count == 1 && preferred.first?.id == "eu:provider")
        Stub.response = "timeout"
        do {
            _ = try await service.nearbyStops(at:CLLocationCoordinate2D(latitude:0,longitude:0))
            fatalError("A timeout without local data must surface")
        } catch let error as URLError { precondition(error.code == .timedOut) }
        print("PASS Swift stop fallback, provider priority, local ID isolation and outage")
    }
}
