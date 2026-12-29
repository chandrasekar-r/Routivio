// Standalone track-level regression test. Run with the bundled Berlin extract.
import MapKit

@main struct RailLevels {
    static func main() throws {
        let route = try String(contentsOfFile: "Routivio/Directory/Rail/berlin-rail-levels.tsv", encoding: .utf8)
        let berlin = RailLevelMap(tsv: route)
        func point(_ latitude: Double, _ longitude: Double) -> MKMapPoint {
            MKMapPoint(.init(latitude: latitude, longitude: longitude))
        }

        precondition(berlin.level(at: point(52.521933, 13.413953), heading: nil, product: .subway) == .tunnel,
                     "mapped U-Bahn under Alexanderplatz")
        precondition(berlin.level(at: point(52.542, 13.4122), heading: nil, product: .subway) == .surface,
                     "elevated U-Bahn at Eberswalder Straße")
        precondition(berlin.level(at: point(52.520624, 13.386647), heading: nil, product: .suburban) == .tunnel,
                     "the central S-Bahn tunnel")
        precondition(berlin.level(at: point(52.523532, 13.3705331), heading: nil, product: .regional) == .tunnel,
                     "the mainline North–South tunnel")
        precondition(berlin.level(at: point(52.521933, 13.413953), heading: nil, product: .bus) == .unknown,
                     "a bus above a tunnel remains a surface vehicle")
        precondition(berlin.level(at: point(48.208, 16.373), heading: nil, product: .subway) == .unknown,
                     "unmapped tracks never guess a level")

        let crossing = RailLevelMap(tsv: """
        metro\ttunnel\t1\t52.52,13.399;52.52,13.401
        metro\tsurface\t2\t52.519,13.4;52.521,13.4
        """)
        let junction = point(52.52, 13.4)
        precondition(crossing.level(at: junction, heading: .pi / 2, product: .subway) == .tunnel)
        precondition(crossing.level(at: junction, heading: 0, product: .subway) == .surface)
        precondition(crossing.level(at: junction, heading: nil, product: .subway) == .unknown)

        let portal = RailLevelMap(tsv: """
        metro\ttunnel\t1\t52.52,13.399;52.52,13.4
        metro\tsurface\t2\t52.52,13.4;52.52,13.401
        """)
        let spans = portal.split([point(52.52, 13.3992), point(52.52, 13.4008)], product: .subway)
        precondition(spans.first?.0 == .tunnel && spans.last?.0 == .surface)
        print("PASS — Berlin tunnel and surface tracks, heading at crossings, and tunnel portal transitions")
    }
}
