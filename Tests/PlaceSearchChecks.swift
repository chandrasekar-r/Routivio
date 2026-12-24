// Standalone search pipeline test. See BUILD_ON_MAC.md for the source list.
import Foundation
import MapKit

@main
struct PlaceSearchChecks {
    static func main() {
        let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 52.52, longitude: 13.405),
                                        span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.16))

        // Text handling is case-, accent- and punctuation-insensitive.
        precondition(PlaceSearchText.normalized("  Alexander-Platz  ") == "alexander platz")
        precondition(PlaceSearchText.normalized("São Paulo") == "sao paulo")
        precondition(PlaceSearchText.matches("Alexanderplatz Berlin", query: "alex"))
        precondition(PlaceSearchText.matches("Alexanderplatz Berlin", query: "alexander berlin"))
        precondition(!PlaceSearchText.matches("Alexanderplatz Berlin", query: "vienna"))

        // Bundled directory matches are ranked and deduplicated.
        let table = [
            "Europe\tAT\tAustria\tVienna\t48.206\t16.349",
            "Europe\tDE\tGermany\tBerlin\t52.521\t13.412",
            "German state capitals\tDE-BE\tBerlin\tBerlin\t52.521\t13.412",
            "German state capitals\tDE-BY\tBavaria\tMunich\t48.137\t11.575",
            "South America\tBR\tBrazil\tSão Paulo\t-23.55\t-46.633",
            "broken row"
        ].joined(separator: "\n")
        let directory = PlaceDirectory(tables: [table])

        let vienna = directory.matches("vien")
        precondition(vienna.count == 1 && vienna[0].name == "Vienna" && vienna[0].subtitle == "Austria · AT")
        precondition(vienna[0].coordinate == Coordinate(latitude: 48.206, longitude: 16.349))
        precondition(directory.matches("SÃO PAULO").first?.name == "São Paulo")
        precondition(directory.matches("sao paulo").first?.name == "São Paulo")
        precondition(directory.matches("munich").first?.name == "Munich")
        precondition(directory.matches("austria").first?.name == "Vienna")
        precondition(directory.matches("berlin").filter { $0.name == "Berlin" }.count == 1)
        precondition(directory.matches("x").isEmpty)
        precondition(directory.matches("zzzz").isEmpty)
        precondition(directory.matches("berlin", limit: 1).count == 1)

        // Cache: normalized keys, TTL and LRU eviction.
        let cache = PlaceSearchCache(limit: 2, lifetime: 60)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let berlin = directory.matches("berlin").first!
        let viennaResult = vienna[0]
        cache.store([berlin], for: PlaceSearchKey(query: "Berlin", region: region), now: t0)
        precondition(cache.results(for: PlaceSearchKey(query: "  berlin  ", region: region),
                                   now: t0.addingTimeInterval(30)) == [berlin])
        cache.store([viennaResult], for: PlaceSearchKey(query: "Vienna", region: region), now: t0)
        precondition(cache.results(for: PlaceSearchKey(query: "Berlin", region: region), now: t0) == [berlin])
        cache.store([berlin], for: PlaceSearchKey(query: "Munich", region: region), now: t0)
        precondition(cache.results(for: PlaceSearchKey(query: "Vienna", region: region), now: t0) == nil)
        precondition(cache.results(for: PlaceSearchKey(query: "Berlin", region: region), now: t0) == [berlin])
        precondition(cache.results(for: PlaceSearchKey(query: "Berlin", region: region),
                                   now: t0.addingTimeInterval(61)) == nil)

        // A different viewport bucket does not reuse another area's bias.
        let far = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 48.2, longitude: 16.37), span: region.span)
        precondition(cache.results(for: PlaceSearchKey(query: "Berlin", region: far), now: t0) == nil)

        // Local cities lead a merged list without duplicating MapKit's copy.
        let network = [
            berlin,
            PlaceResult(id: "net|tiergarten", name: "Tiergarten", subtitle: "Berlin, Germany",
                        coordinate: Coordinate(latitude: 52.514, longitude: 13.35))
        ]
        let merged = PlaceSearchService.merge(local: [viennaResult], network: network)
        precondition(merged.map(\.name) == ["Vienna", "Berlin", "Tiergarten"])

        // MapKit rows get stable IDs instead of fresh UUIDs on every response.
        let a = PlaceResult.stableID(name: "Berlin", coordinate: Coordinate(latitude: 52.521, longitude: 13.412))
        let b = PlaceResult.stableID(name: "berlin", coordinate: Coordinate(latitude: 52.5210001, longitude: 13.4120001))
        let c = PlaceResult.stableID(name: "Berlin", coordinate: Coordinate(latitude: 52.6, longitude: 13.412))
        precondition(a == b && a != c)

        // A route leg from Transitous matches the same line reported by VBB radar
        // (different provider IDs, same public name and mode).
        let transitousLine = TransitLine(id: "eu:SUBURBAN:S3", name: "S3", product: .suburban,
                                         operatorName: nil, colorHex: nil)
        let radarLine = TransitLine(id: "de-vbb-11000000-s-bahn-s3", name: "S3", product: .suburban,
                                    operatorName: nil, colorHex: nil)
        let otherLine = TransitLine(id: "de-vbb-11000000-s-bahn-s7", name: "S7", product: .suburban,
                                    operatorName: nil, colorHex: nil)
        let busNamedS3 = TransitLine(id: "eu:BUS:S3", name: "S3", product: .bus,
                                     operatorName: nil, colorHex: nil)
        let routeKeys = RouteLineMatcher.keys(for: [transitousLine])
        precondition(RouteLineMatcher.matches(line: transitousLine, ids: [transitousLine.id], keys: routeKeys))
        precondition(RouteLineMatcher.matches(line: radarLine, ids: [], keys: routeKeys))
        precondition(!RouteLineMatcher.matches(line: otherLine, ids: [transitousLine.id], keys: routeKeys))
        precondition(!RouteLineMatcher.matches(line: busNamedS3, ids: [transitousLine.id], keys: routeKeys))

        // The chosen route's own footprint is a valid radar viewport even when
        // the fitted 3D map's corner footprint is too wide to poll.
        let route = RouteSuggestion(
            id: "route", mode: .transit, title: "S3",
            origin: Coordinate(latitude: 52.521, longitude: 13.412),
            destination: Coordinate(latitude: 52.5005, longitude: 13.3117),
            departure: nil, arrival: nil, duration: 600, distance: nil, walkingDistance: 300,
            transfers: 0, legs: [],
            coordinates: [Coordinate(latitude: 52.5253, longitude: 13.412),
                          Coordinate(latitude: 52.5006, longitude: 13.3117)]
        )
        let routeArea = RadarViewport.aroundRoute(route)
        precondition(routeArea != nil && routeArea!.intersectsServiceArea)
        precondition(route.coordinates.allSatisfy(routeArea!.contains))
        precondition(!routeArea!.tooWide)

        // Routes spanning too much of the city still fall back to asking the rider to zoom in.
        let wideRoute = RouteSuggestion(
            id: "wide", mode: .transit, title: "wide",
            origin: Coordinate(latitude: 52.40, longitude: 13.15),
            destination: Coordinate(latitude: 52.60, longitude: 13.55),
            departure: nil, arrival: nil, duration: 1800, distance: nil, walkingDistance: 0,
            transfers: 0, legs: [], coordinates: []
        )
        precondition(RadarViewport.aroundRoute(wideRoute) == nil)

        print("PASS — text matching, directory ranking, cache TTL/LRU, merge, stable IDs and route matching")
    }
}
