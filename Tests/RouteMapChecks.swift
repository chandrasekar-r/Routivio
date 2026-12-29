import Foundation

@main
struct RouteMapChecks {
    static func main() throws {
        let json = #"""
        {"legs":[
          {"origin":{"id":"off-route","name":"Walk start","latitude":52.51,"longitude":13.4},
           "destination":{"id":"board","name":"Board","latitude":52.52,"longitude":13.4},
           "departure":"2026-12-29T12:00:00Z","arrival":"2026-12-29T12:02:00Z","walking":true},
          {"origin":{"id":"board","name":"Board","latitude":52.52,"longitude":13.4},
           "destination":{"id":"exit","name":"Exit","latitude":52.53,"longitude":13.42},
           "departure":"2026-12-29T12:05:00Z","arrival":"2026-12-29T12:20:00Z","tripId":"ride",
           "line":{"id":"bus","name":"M46","product":"bus"},
           "stopovers":[
             {"stop":{"id":"board","name":"Board","location":{"latitude":52.52,"longitude":13.4}}},
             {"stop":{"id":"middle","name":"Middle","location":{"latitude":52.522,"longitude":13.41}}},
             {"stop":{"id":"closed","name":"Closed","location":{"latitude":52.524,"longitude":13.41}},"cancelled":true}
           ]}
        ]}
        """#
        let dto = try JSONDecoder().decode(JourneyDTO.self, from: Data(json.utf8))
        let point = Coordinate(latitude: 52.52, longitude: 13.4)
        let route = dto.model(origin: point, destination: point)!
        precondition(route.mapStops.map(\.id) == ["board", "middle", "exit"])
        let now = DateParser.date("2026-12-29T12:03:00Z")!
        let departure = DateParser.date("2026-12-29T12:08:00Z")!
        let stop = Stopover(id: "stop", stopID: "board", name: "Board", coordinate: point, arrival: nil,
                            plannedArrival: nil, departure: departure, plannedDeparture: nil, arrivalDelay: nil,
                            departureDelay: nil, platform: nil)
        let line = route.legs[1].line!
        let wrong = Vehicle(id: "unrelated", line: line, direction: "Exit", coordinate: point,
                            nextStopovers: [stop], movementPath: [])
        let matching = Vehicle(id: "bvg:ride", line: line, direction: "Exit", coordinate: point,
                               nextStopovers: [stop], movementPath: [])
        precondition(route.incomingRide(at: now, vehicles: [wrong])?.vehicle == nil)
        precondition(route.incomingRide(at: now, vehicles: [wrong])?.boarding == route.legs[1].departure)
        precondition(route.incomingRide(at: now, vehicles: [wrong, matching])?.vehicle?.id == matching.id)
        precondition(route.incomingRide(at: now, vehicles: [matching])?.boarding == departure)
        precondition(route.incomingRide(at: departure.addingTimeInterval(1), vehicles: [matching]) == nil)
        print("PASS — route-only stops, exact incoming trip, and updated boarding estimate")
    }
}
