import Foundation

@main
struct DepartureInformation {
    static func main() throws {
        let data = Data(#"""
        {"departures":[
          {"tripId":"cancel","line":{"id":"m4","name":"M4","product":"tram"},
           "when":null,"plannedWhen":"2026-01-01T10:00:00+01:00","cancelled":true},
          {"tripId":"vbb","line":{"id":"s5"},"platform":"4","plannedPlatform":"2",
           "remarks":[{"type":"warning","summary":"Diversion"},
                      {"type":"hint","code":"text.occup.loc.max.12","text":"medium occupancy expected"},
                      {"type":"hint","code":"FB","text":"Bicycle conveyance"},
                      {"type":"hint","code":"FB","text":"Bicycle conveyance"},
                      {"type":"hint","code":"OPERATOR","text":"BVG"}]},
          {"tripId":"bvg","line":{"id":"u5"},"occupancy":"high"},
          {"tripId":"unknown","line":{"id":"m44"},"occupancy":"unknown","remarks":null}
        ]}
        """#.utf8)
        let decoder = JSONDecoder()
        let rows = try decoder.decode(DeparturesResponseDTO.self, from: data).departures.map { $0.model() }
        precondition(rows[0].isCancelled && rows[0].plannedWhen != nil && !rows[0].isLive)
        precondition(rows[1].platformChanged && rows[1].service.occupancy == .medium)
        precondition(rows[1].service.notices == ["Diversion", "Bicycle conveyance"])
        precondition(rows[2].service.occupancy == .high && !rows[2].platformChanged)
        precondition(rows[3].service.occupancy == nil && rows[3].service.notices.isEmpty)

        let tripData = Data(#"""
        {"trip":{"id":"t","line":{"id":"u5"},"remarks":[{"type":"hint","text":"Wheelchair space"}],
                 "stopovers":[{"stop":{"id":"a","name":"Alexanderplatz"},"cancelled":true,
                              "departurePlatform":"3","plannedDeparturePlatform":"1"}]}}
        """#.utf8)
        let trip = try decoder.decode(TripResponseDTO.self, from: tripData).trip.model()
        precondition(trip.service.notices == ["Wheelchair space"])
        precondition(trip.stopovers[0].isCancelled && trip.stopovers[0].platformChanged)

        for path in CommandLine.arguments.dropFirst() {
            let response = try decoder.decode(DeparturesResponseDTO.self, from: Data(contentsOf: URL(fileURLWithPath:path)))
            let rows = response.departures.map { $0.model() }
            precondition(!rows.isEmpty)
            print("Decoded \(rows.count) live rows with \(rows.filter { $0.service.occupancy != nil }.count) occupancy estimates")
        }
        print("PASS — cancellations, platform changes, notices, missing fields and both occupancy formats")
    }
}
