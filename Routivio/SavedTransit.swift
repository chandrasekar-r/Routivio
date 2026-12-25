import Foundation

struct SavedTransit {
    enum Kind: String { case stops, lines }
    static let group = "group.in.rclabs.routivio"
    static var shared: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil else { return nil }
        return UserDefaults(suiteName: group)
    }
    let defaults: UserDefaults

    func read<T: Decodable>(_ type: T.Type, key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func write<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    static func toggled<Item: Identifiable>(_ item: Item, in items: [Item]) -> [Item] {
        items.contains { $0.id == item.id } ? items.filter { $0.id != item.id } : items + [item]
    }
}

struct DepartureSnapshot: Codable {
    let fetchedAt: Date
    let rows: [Departure]

    func upcoming(at date: Date) -> [Departure] {
        rows.filter { ($0.when ?? $0.plannedWhen ?? .distantPast) >= date }
    }

    static func key(_ stop: String) -> String { "departures:" + stop }
}

struct LiftOutage: Equatable {
    let stationID: String
    let description: String
}

final class LiftFeedParser: NSObject, XMLParserDelegate {
    private var item: [String: String]?
    private var field: String?
    private var sawChannel = false
    private var outages: [LiftOutage] = []

    static func parse(_ data: Data) throws -> [LiftOutage] {
        let delegate = LiftFeedParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.sawChannel else { throw URLError(.cannotParseResponse) }
        return delegate.outages
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "channel" { sawChannel = true }
        if name == "item" { item = [:] }
        field = item != nil && ["hafas-nr", "title"].contains(name) ? name : nil
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let field { item?[field, default: ""] += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        field = nil
        guard name == "item" else { return }
        if let id = item?["hafas-nr"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let title = item?["title"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !id.isEmpty, !title.isEmpty {
            outages.append(LiftOutage(stationID: id, description: title))
        }
        item = nil
    }
}

actor LiftStatus {
    private var cache: (date: Date, entries: [LiftOutage])?
    private var inFlight: Task<[LiftOutage], Error>?

    func outages(stationID: String) async throws -> [LiftOutage] {
        try await allOutages().filter { $0.stationID == stationID }
    }

    func allOutages() async throws -> [LiftOutage] {
        if let cache, Date().timeIntervalSince(cache.date) < 900 { return cache.entries }
        if let inFlight { return try await inFlight.value }
        let request = URLRequest(url: URL(string: "https://brokenlifts.org/rss")!, timeoutInterval: 8)
        let task = Task {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return try LiftFeedParser.parse(data)
        }
        inFlight = task
        defer { inFlight = nil }
        let entries = try await task.value
        cache = (Date(), entries)
        return entries
    }
}

extension String {
    var matchesVBBStationID: Bool {
        count == 9 && hasPrefix("900") && utf8.allSatisfy { (48...57).contains($0) }
    }
}

func transitShareURL(kind: String, id: String) -> URL {
    var url = URLComponents(string: "https://routivio.rclabs.in/")!
    url.queryItems = [URLQueryItem(name: "view", value: kind), URLQueryItem(name: "id", value: id)]
    return url.url!
}

enum RideProgress {
    static func stopsUntilExit(nextID: String?, exitID: String?, stopIDs: [String]) -> Int? {
        guard let nextID, let exitID,
              let next = stopIDs.firstIndex(of: nextID),
              let exit = stopIDs.firstIndex(of: exitID), exit >= next else { return nil }
        guard stopIDs.filter({ $0 == nextID }).count == 1,
              stopIDs.filter({ $0 == exitID }).count == 1 else { return nil }
        return exit - next + 1
    }
}
