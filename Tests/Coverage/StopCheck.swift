import Foundation
@main struct StopCheck {
    static func main() throws {
        let a = CommandLine.arguments
        let point = Coordinate(latitude:Double(a[1])!,longitude:Double(a[2])!)
        let directory = URL(fileURLWithPath:"Routivio/Directory/Stops",isDirectory:true)
        let time = a.count>5 ? ISO8601DateFormatter().date(from:a[5])! : Date()
        let stops = try MappedStops.nearby(point,directory:directory,now:time)
        if a.count>4 && !a[4].isEmpty {
            precondition(stops.allSatisfy { $0.id.contains(a[4]) })
            if a.count>6 { precondition(stops[0].mappedLines!.contains(a[6])) }
        }
        precondition((stops.isEmpty ? "empty":"found") == a[3])
        precondition(stops.allSatisfy { ($0.id.hasPrefix("osm:") || $0.id.hasPrefix("local:")) && $0.mappedLines != nil && !$0.name.isEmpty && $0.distance! <= 2000 })
        precondition(Set(stops.map(\.id)).count == stops.count)
        precondition(stops.map(\.distance) == stops.map(\.distance).sorted { $0! < $1! })
        print(stops.count)
    }
}
