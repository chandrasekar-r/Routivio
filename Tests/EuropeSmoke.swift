// Opt-in integration test. Uses current public transit data and makes network requests.
import Foundation
import CoreLocation

@main
struct EuropeSmoke {
    static func main() async throws {
        let api = TransitService()
        for (city,y,x) in [("Hamburg",53.551,9.994),("Cologne",50.942,6.958),("Munich",48.14,11.56),("Dresden",51.05,13.74),("Vienna",48.205,16.372),("Paris",48.858,2.348),("Prague",50.084,14.427),("London",51.507,-0.125)] {
            let area = RadarViewport(corners:[(-1.0,-1.0),(-1,1),(1,1),(1,-1)].map {
                Coordinate(latitude:y+$0.0*0.01,longitude:x+$0.1*0.015)
            })
            let response = try await api.radar(in:area)
            precondition(response.source == .europe && response.vehicles.allSatisfy { area.contains($0.coordinate) })
            let later = await api.europeCache!.update(at:Date().addingTimeInterval(5),in:area)
            let moved = later.vehicles.filter { v in response.vehicles.contains { $0.id == v.id && $0.coordinate != v.coordinate } }
            print(city,response.vehicles.count,"vehicles,",moved.count,"moved in 5s forecast")
            if city == "Vienna" {
                if let vehicle = response.vehicles.first {
                    let trip = try await api.trip(id:vehicle.id)
                    print(trip.line.name,trip.stopovers.count,"stops",trip.path.count,"points")
                    precondition(trip.path.first!.location.distance(from:trip.stopovers.first!.coordinate!.location) < 500)
                }
                let stops = try await api.nearbyStops(at:area.center.clCoordinate)
                let departures = try await api.departures(stopID:stops.first!.id)
                print(stops.count,"nearby",departures.count,"departures")
                let routes = try await api.journeys(from:area.center.clCoordinate,to:PlaceResult(id:"x",name:"Vienna",subtitle:"",coordinate:Coordinate(latitude:48.23,longitude:16.40)))
                print(routes.count,"routes")
            }
        }
    }
}
