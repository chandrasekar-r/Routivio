// Standalone regression test. See BUILD_ON_MAC.md for the source list.
import Foundation

private final class FeedStub: URLProtocol, @unchecked Sendable {
    enum Reply {
        case timeout, httpError, cancelled, empty, badJSON, stale, ok
    }
    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var calls: [String] = []
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let reply = Self.lock.withLock {
            Self.calls.append(url.host!)
            return Self.replies.removeFirst()
        }
        if reply == .timeout || reply == .cancelled {
            client?.urlProtocol(self, didFailWithError: URLError(reply == .timeout ? .timedOut : .cancelled))
            return
        }
        let body: String
        switch reply {
        case .badJSON: body = "invalid"
        case .stale: body = #"{"movements":[],"realtimeDataUpdatedAt":1}"#
        case .ok: body = #"{"movements":[{"tripId":"1|2","line":{"id":"a","name":"M44","product":"bus"},"location":{"latitude":52.52,"longitude":13.41}}]}"#
        default: body = "[]"
        }
        let response = HTTPURLResponse(url:url,statusCode:reply == .httpError ? 503 : 200,
                                       httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct RadarFailover {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FeedStub.self]
        let session = URLSession(configuration:config)
        let area = RadarViewport(corners:[[52.53,13.40],[52.53,13.42],[52.51,13.42],[52.51,13.40]].map {
            Coordinate(latitude:$0[0],longitude:$0[1])
        })
        let v = "v6.vbb.transport.rest", b = "v6.bvg.transport.rest"
        for failure in [FeedStub.Reply.timeout, .httpError, .badJSON, .stale] {
            let service = TransitService(session:session)
            FeedStub.replies = [failure,.ok,.ok,.httpError,.ok]
            let first = try await service.radar(in:area)
            precondition(first.source == .vbb && first.vehicles.first?.id == "1|2")
            let second = try await service.radar(in:area)
            precondition(second.source == .vbb)
            let third = try await service.radar(in:area)
            precondition(third.source == .bvg && third.vehicles.first?.id == "bvg:1|2")
            precondition(FeedStub.calls == [b,v,v,v,b])
            FeedStub.calls = []
        }
        let service = TransitService(session:session,cooldown:.zero)
        FeedStub.replies = [.empty,.cancelled,.httpError,.ok,.ok,.ok,.timeout,.timeout]
        let empty = try await service.radar(in:area)
        precondition(empty.vehicles.isEmpty && empty.source == .bvg)
        do { _ = try await service.radar(in:area); fatalError() } catch is CancellationError {}
        _ = try await service.radar(in:area)
        _ = try await service.radar(in:area,followingBackup:true)
        _ = try await service.radar(in:area)
        do { _ = try await service.radar(in:area); fatalError() } catch let error as URLError {
            precondition(error.code == .timedOut)
        }
        precondition(FeedStub.calls == [b,b,b,v,v,b,b,v] && FeedStub.replies.isEmpty)
        print("PASS: timeout, 503, decoding, stale feed, cooldown, recovery, empty viewport, cancellation, active follow, dual outage")
    }
}
