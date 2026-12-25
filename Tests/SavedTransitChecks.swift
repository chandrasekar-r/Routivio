import Foundation

@main
struct SavedTransitChecks {
    static func main() throws {
        let suite = "RoutivioChecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SavedTransit(defaults: defaults)
        let point = Coordinate(latitude: 52.52, longitude: 13.41)
        let stop = NearbyStop(id: "900100003", name: "Alexanderplatz", coordinate: point, distance: nil, products: [.tram])
        let line = TransitLine(id: "M4", name: "M4", product: .tram, operatorName: "BVG", colorHex: nil)
        let stops = SavedTransit.toggled(stop, in: [])
        store.write(stops, key: "stops")
        store.write(SavedTransit.toggled(line, in: []), key: "lines")
        let reopened = SavedTransit(defaults: UserDefaults(suiteName: suite)!)
        precondition(reopened.read([NearbyStop].self, key: "stops") == stops)
        precondition(reopened.read([TransitLine].self, key: "lines") == [line])
        precondition(SavedTransit.toggled(stop, in: stops).isEmpty)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = [-60.0, 60.0, 120.0].map { offset in
            Departure(id: String(offset), tripID: "trip", line: line, direction: "Berlin",
                      when: nil, plannedWhen: now.addingTimeInterval(offset), delay: nil,
                      platform: nil, isCancelled: offset == 120)
        }
        let board = DepartureSnapshot(fetchedAt: now, rows: rows)
        store.write(board, key: DepartureSnapshot.key(stop.id))
        let upcoming = reopened.read(DepartureSnapshot.self, key: DepartureSnapshot.key(stop.id))!.upcoming(at: now)
        precondition(upcoming == Array(rows.dropFirst()) && upcoming.last?.isCancelled == true)
        precondition(board.upcoming(at: now.addingTimeInterval(121)).isEmpty)

        let xml = "<rss><channel><item><hafas-nr>900100003</hafas-nr><title>Lift &amp; platform</title></item>" +
                  "<item><hafas-nr>900171001</hafas-nr><title>Station entrance</title></item></channel></rss>"
        let outages = try LiftFeedParser.parse(Data(xml.utf8))
        precondition(outages.filter { $0.stationID == stop.id }.first?.description == "Lift & platform")
        let empty = try LiftFeedParser.parse(Data("<rss><channel/></rss>".utf8))
        precondition(empty.isEmpty)
        precondition((try? LiftFeedParser.parse(Data("<html/>".utf8))) == nil)
        let journeyData = Data(#"""
        {"legs":[{"walking":true,"origin":{},"destination":{}},
                 {"tripId":"t","line":{"id":"m4"},"origin":{"id":"900100003"},"destination":{"id":"900100004"}}]}
        """#.utf8)
        let journey = try JSONDecoder().decode(JourneyDTO.self, from: journeyData)
        precondition(journey.avoidsLiftOutages(["900171001"]))
        precondition(!journey.avoidsLiftOutages(["900100003"]))
        precondition(journey.legs[1].model(index: 1).tripID == "t")
        let transferData = Data(#"""
        {"legs":[{"tripId":"t1","line":{"id":"m4"},"origin":{"id":"900100001"},"destination":{"id":"900100002"},
                  "departure":"2026-01-01T10:00:00Z","arrival":"2026-01-01T10:10:00Z"},
                 {"tripId":"t2","line":{"id":"s5"},"origin":{"id":"900100002"},"destination":{"id":"900100003"},
                  "departure":"2026-01-01T10:16:00Z","arrival":"2026-01-01T10:25:00Z"}]}
        """#.utf8)
        let transferJourney = try JSONDecoder().decode(JourneyDTO.self, from: transferData)
        let suggestion = transferJourney.model(origin: point, destination: point)!
        let next = suggestion.nextRide(at: DateParser.date("2026-01-01T10:12:00Z")!)!
        precondition(next.tripID == "t2" && suggestion.transferTime(before: next) == 360)

        precondition(RideProgress.stopsUntilExit(nextID: "a", exitID: "b", stopIDs: ["a", "b", "c"]) == 2)
        precondition(RideProgress.stopsUntilExit(nextID: "b", exitID: "b", stopIDs: ["a", "b", "c"]) == 1)
        precondition(RideProgress.stopsUntilExit(nextID: "c", exitID: "b", stopIDs: ["a", "b", "c"]) == nil)
        let shared = transitShareURL(kind: "trip", id: "eu:a/b&c")
        precondition(URLComponents(url: shared, resolvingAgainstBaseURL: false)?.queryItems?.last?.value == "eu:a/b&c")
        if let file = CommandLine.arguments.dropFirst().first {
            let response = try LiftFeedParser.parse(Data(contentsOf: URL(fileURLWithPath: file)))
            print("Decoded \(response.count) outage reports from the live BrokenLifts RSS feed")
        }
        print("PASS — saved stops and lines, offline/widget departure snapshots and lift RSS")
    }
}
