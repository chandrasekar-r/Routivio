import Foundation
import CoreLocation

extension Coordinate {
    var inBerlin: Bool { (52.330...52.687).contains(latitude) && (13.080...13.780).contains(longitude) }
    var validTransitPoint: Bool { CLLocationCoordinate2DIsValid(clCoordinate) && abs(latitude) <= 85 }
    var queryPoint: String { "\(latitude),\(longitude)" }
    var location: CLLocation { CLLocation(latitude:latitude, longitude:longitude) }
}

private func product(_ mode: String) -> TransitProduct {
    switch mode {
    case "BUS", "COACH", "TROLLEYBUS": .bus
    case "SUBWAY", "METRO": .subway
    case "TRAM", "LIGHT_RAIL", "FUNICULAR", "CABLE_CAR", "AERIAL_LIFT": .tram
    case "FERRY", "SHIP": .ferry
    case "SUBURBAN", "SUBURBAN_RAIL": .suburban
    case "EXPRESS", "HIGHSPEED_RAIL", "LONG_DISTANCE", "NIGHT_RAIL": .express
    case "REGIONAL", "REGIONAL_RAIL", "REGIONAL_FAST_RAIL", "RAIL": .regional
    default: .unknown
    }
}

// MOTIS map shapes use five decimal places, itinerary geometry uses six.
private func shape(_ encoded: String?, scale: Double) -> [Coordinate] {
    guard let encoded else { return [] }
    var bytes = encoded.utf8.makeIterator()
    func delta() -> Int? {
        var value = 0
        for shift in stride(from:0, through:30, by:5) {
            guard let byte = bytes.next(), (63...126).contains(byte) else { return nil }
            let n = Int(byte)-63
            value |= (n & 31) << shift
            if n < 32 { return value & 1 == 0 ? value >> 1 : ~(value >> 1) }
        }
        return nil
    }
    var path: [Coordinate] = []
    var x = 0, y = 0
    while let dx = delta(), let dy = delta() {
        x += dx
        y += dy
        let point = Coordinate(latitude:Double(x)/scale, longitude:Double(y)/scale)
        guard CLLocationCoordinate2DIsValid(point.clCoordinate) else { return [] }
        path.append(point)
    }
    return path
}

private struct Place: Decodable {
    let name: String
    let lat, lon: Double
    let stopId, track: String?
    let modes: [String]?
    let arrival, departure, scheduledArrival, scheduledDeparture: Date?
    let cancelled: Bool?
    var coordinate: Coordinate { Coordinate(latitude:lat, longitude:lon) }
    func stop(_ index: Int, live: Bool) -> Stopover {
        let id = "eu:" + (stopId ?? name)
        return Stopover(id:"\(id)-\(index)", stopID:id, name:name, coordinate:coordinate,
                        arrival:arrival, plannedArrival:scheduledArrival, departure:departure,
                        plannedDeparture:scheduledDeparture, arrivalDelay:live ? delay(arrival,scheduledArrival) : nil,
                        departureDelay:live ? delay(departure,scheduledDeparture) : nil, platform:track)
    }
}

private func delay(_ actual: Date?, _ scheduled: Date?) -> Int? {
    guard let actual, let scheduled else { return nil }
    return Int(actual.timeIntervalSince(scheduled))
}

private func line(_ mode: String, _ name: String, _ agency: String? = nil, _ color: String? = nil) -> TransitLine {
    TransitLine(id:"eu:\(mode):\(name)", name:name, product:product(mode), operatorName:agency, colorHex:color)
}

private struct Segment: Decodable {
    struct Trip: Decodable { let tripId, displayName: String }
    let trips: [Trip]
    let mode: String
    let from, to: Place
    let departure, arrival: Date
    let scheduledArrival: Date?
    let realTime: Bool
    let polyline: String?
}

struct EuropeWindow {
    let area: RadarViewport
    let fetched: Date
    private let segments: [Track]

    private struct Track {
        let segment: Segment
        let path: [Coordinate]
        let lengths: [Double]
        init?(_ segment: Segment) {
            guard product(segment.mode) != .unknown, segment.arrival > segment.departure else { return nil }
            self.segment = segment
            let points = shape(segment.polyline, scale:1e5)
            path = points.count >= 2 ? points : [segment.from.coordinate, segment.to.coordinate]
            var distance = [0.0]
            for (a,b) in zip(path,path.dropFirst()) {
                let dx = (b.longitude-a.longitude)*cos(a.latitude * .pi / 180)
                distance.append(distance.last! + hypot(dx,b.latitude-a.latitude))
            }
            lengths = distance
        }

        func position(at time: Date) -> Coordinate {
            let progress = time.timeIntervalSince(segment.departure)/segment.arrival.timeIntervalSince(segment.departure)
            let target = progress * lengths.last!
            guard let i = lengths.firstIndex(where: { $0 > target }), i > 0 else { return path.last! }
            let f = (target-lengths[i-1])/(lengths[i]-lengths[i-1])
            let a = path[i-1], b = path[i]
            return Coordinate(latitude:a.latitude+(b.latitude-a.latitude)*f,
                              longitude:a.longitude+(b.longitude-a.longitude)*f)
        }
    }

    fileprivate init(_ segments: [Segment], area: RadarViewport, fetched: Date) {
        self.area = area
        self.fetched = fetched
        self.segments = segments.compactMap(Track.init)
    }

    func update(at time: Date, in viewport: RadarViewport) -> RadarUpdate {
        var vehicles = [Vehicle]()
        var seen = Set<String>()
        // Prepare just the next few seconds of uninterrupted service. A real
        // dwell or a missing leg must still bring the vehicle to a halt.
        var upcoming = [String:Track]()
        for track in segments where track.segment.departure > time && track.segment.departure.timeIntervalSince(time) <= 8 {
            for trip in track.segment.trips {
                if let old = upcoming[trip.tripId], old.segment.departure <= track.segment.departure { continue }
                upcoming[trip.tripId] = track
            }
        }
        for track in segments {
            let s = track.segment
            guard s.departure <= time, time < s.arrival else { continue }
            let point = track.position(at:time)
            guard viewport.contains(point) else { continue }
            let next = Stopover(id:s.to.stopId ?? s.to.name, stopID:"eu:"+(s.to.stopId ?? ""), name:s.to.name,
                                coordinate:s.to.coordinate, arrival:s.arrival, plannedArrival:s.scheduledArrival,
                                departure:nil, plannedDeparture:nil, arrivalDelay:s.realTime ? delay(s.arrival,s.scheduledArrival) : nil,
                                departureDelay:nil, platform:s.to.track)
            for trip in s.trips where seen.insert(trip.tripId).inserted {
                var continuation: TimedContinuation?
                if let following = upcoming[trip.tripId], following.segment.departure == s.arrival,
                   let last = track.path.last, let first = following.path.first,
                   last.location.distance(from:first.location) < 10 {
                    continuation = TimedContinuation(path:following.path, duration:following.segment.arrival.timeIntervalSince(s.arrival))
                }
                vehicles.append(Vehicle(id:"eu:"+trip.tripId, line:line(s.mode,trip.displayName),
                                        direction:"Next · "+s.to.name, coordinate:point, nextStopovers:[next], movementPath:track.path,
                                        segmentTime:DateInterval(start:s.departure,end:s.arrival), continuation:continuation))
            }
        }
        return RadarUpdate(vehicles:vehicles, realtimeUpdatedAt:nil, source:.europe)
    }
}

private struct Leg: Decodable {
    struct Geometry: Decodable { let points: String }
    let mode: String
    let tripId: String?
    let from, to: Place
    let startTime, endTime: Date
    let scheduledStartTime: Date?
    let realTime, cancelled: Bool?
    let distance: Double?
    let displayName, headsign, agencyName, routeColor: String?
    let intermediateStops: [Place]?
    let legGeometry: Geometry?
    var service: TransitLine { line(mode, displayName ?? mode, agencyName, routeColor) }
    var path: [Coordinate] {
        let points = shape(legGeometry?.points, scale:1e6)
        return points.count > 1 ? points : [from.coordinate,to.coordinate]
    }
    func route(_ index: Int) -> RouteLeg {
        let walk = mode == "WALK"
        return RouteLeg(id:String(index), kind:walk ? .walking : .transit, title:walk ? "Walk" : service.displayName,
                        originName:from.name, destinationName:to.name, line:walk ? nil : service,
                        departure:startTime, arrival:endTime, distance:distance, coordinates:path, instructions:[],
                        stopoverCount:intermediateStops?.count ?? 0, delay:realTime == true ? delay(startTime,scheduledStartTime) : nil,
                        tripID:tripId.map { "eu:" + $0 },
                        stops:walk ? [] : ([from] + (intermediateStops ?? []) + [to]).compactMap { place in
                            guard place.cancelled != true, let id = place.stopId, !id.isEmpty else { return nil }
                            return NearbyStop(id: "eu:" + id, name: place.name, coordinate: place.coordinate,
                                              distance: nil, products: [service.product])
                        },
                        boardingStopID:walk ? nil : from.stopId.map { "eu:" + $0 })
    }
}

private struct Itinerary: Decodable {
    let legs: [Leg]
    let startTime, endTime: Date
    let transfers: Int
}
private struct Plan: Decodable { let itineraries: [Itinerary] }
private struct Board: Decodable {
    struct Event: Decodable {
        let place: Place
        let mode, tripId, displayName: String
        let headsign, agencyName, routeColor: String?
        let realTime, cancelled, tripCancelled: Bool?
    }
    let stopTimes: [Event]
}

extension TransitService {
    private func motis<T: Decodable>(_ path: String, _ query: [String:String]) async throws -> T {
        var url = URLComponents(url:RadarSource.europe.endpoint.appendingPathComponent(path), resolvingAgainstBaseURL:false)!
        url.queryItems = query.map { URLQueryItem(name:$0.key,value:$0.value) }
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let endpoint = url.url else { throw ServiceError.invalidURL }
        var request = URLRequest(url:endpoint,timeoutInterval:15)
        request.setValue("Routivio/1.0 (https://github.com/chandrasekar-r/Routivio)",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await session.data(for:request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw ServiceError.emptyResponse }
        guard http.statusCode == 200 else { throw ServiceError.httpStatus(http.statusCode) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self,from:data)
    }

    func europeanRadar(_ area: RadarViewport) async throws -> RadarUpdate {
        let now = Date()
        let lifetime: TimeInterval = 75
        if let cache = europeCache, now.timeIntervalSince(cache.fetched) < lifetime,
           cache.area == area || (now.timeIntervalSince(cache.fetched) < 12 && cache.area.contains(area.center)) {
            return cache.update(at:now,in:area)
        }
        // The API excludes departures in the end minute. Round up past
        // cache expiry plus the animation lookahead and a refresh margin.
        let horizon = now.timeIntervalSince1970 + lifetime + 15
        let end = Date(timeIntervalSince1970: (horizon / 60).rounded(.up) * 60)
        let segments: [Segment] = try await motis("map/trips", [
            "min":"\(area.south),\(area.west)", "max":"\(area.north),\(area.east)",
            "zoom":area.north-area.south > 0.06 ? "13" : "16", "precision":"5",
            "startTime":now.ISO8601Format(), "endTime":end.ISO8601Format()
        ])
        let window = EuropeWindow(segments,area:area,fetched:now)
        try Task.checkCancellation()
        europeCache = window
        return window.update(at:Date(),in:area)
    }

    func europeanStops(_ point: Coordinate) async throws -> [NearbyStop] {
        guard point.validTransitPoint else { throw ServiceError.emptyResponse }
        let dx = 0.018 / cos(point.latitude * .pi / 180)
        let places: [Place] = try await motis("map/stops",[
            "min":"\(point.latitude-0.018),\(point.longitude-dx)",
            "max":"\(point.latitude+0.018),\(point.longitude+dx)", "grouped":"true"])
        var seen = Set<String>()
        let stops = places.compactMap { place -> NearbyStop? in
            let meters = Int(point.location.distance(from:place.coordinate.location))
            guard meters <= 2000, let id = place.stopId, seen.insert(id).inserted else { return nil }
            return NearbyStop(id:"eu:"+id,name:place.name,coordinate:place.coordinate,distance:meters,
                              products:Set((place.modes ?? []).map(product)).subtracting([.unknown]))
        }
        return Array(stops.sorted { ($0.distance ?? 0) < ($1.distance ?? 0) }.prefix(40))
    }

    func europeanDepartures(_ id: String) async throws -> [Departure] {
        let board: Board = try await motis("stoptimes",["stopId":id,"n":"25"])
        return board.stopTimes.compactMap { e in
            let cancelled = e.cancelled == true || e.tripCancelled == true || e.place.cancelled == true
            guard let date = e.place.departure ?? e.place.scheduledDeparture else { return nil }
            let live = e.realTime == true
            return Departure(id:e.tripId+date.description,tripID:"eu:"+e.tripId,
                             line:line(e.mode,e.displayName,e.agencyName,e.routeColor),direction:e.headsign ?? "",
                             when:live && !cancelled ? e.place.departure : nil,plannedWhen:e.place.scheduledDeparture ?? date,
                             delay:live ? delay(date,e.place.scheduledDeparture) : nil,platform:e.place.track,
                             isCancelled:cancelled)
        }
    }

    func europeanTrip(_ id: String) async throws -> TripDetails {
        let trip: Itinerary = try await motis("trip",["tripId":id])
        guard let first = trip.legs.first else { throw ServiceError.emptyResponse }
        let stops = trip.legs.flatMap { leg in
            ([leg.from] + (leg.intermediateStops ?? []) + [leg.to]).filter { $0.cancelled != true }
        }
        return TripDetails(id:"eu:"+id,line:first.service,direction:first.headsign ?? first.to.name,
                           stopovers:stops.enumerated().map { $1.stop($0,live:first.realTime == true) },
                           path:RouteGeometry.join(trip.legs.map(\.path)),currentLocation:nil)
    }

    func europeanRoutes(_ origin: Coordinate, _ destination: Coordinate) async throws -> [RouteSuggestion] {
        guard origin.validTransitPoint, destination.validTransitPoint else { throw ServiceError.emptyResponse }
        let plan: Plan = try await motis("plan",["fromPlace":origin.queryPoint,"toPlace":destination.queryPoint])
        return plan.itineraries.compactMap { trip in
            guard !trip.legs.contains(where: { $0.cancelled == true }) else { return nil }
            let legs = trip.legs.enumerated().map { $1.route($0) }
            return RouteSuggestion(id:UUID().uuidString,mode:.transit,title:legs.compactMap { $0.line?.displayName }.joined(separator:" · "),
                                   origin:origin,destination:destination,departure:trip.startTime,arrival:trip.endTime,
                                   duration:trip.endTime.timeIntervalSince(trip.startTime),distance:nil,
                                   walkingDistance:legs.filter { $0.kind == .walking }.compactMap(\.distance).reduce(0,+),
                                   transfers:trip.transfers,legs:legs,coordinates:RouteGeometry.join(legs.map(\.coordinates)))
        }
    }
}
