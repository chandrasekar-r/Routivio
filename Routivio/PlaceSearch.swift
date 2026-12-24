import CoreLocation
import Foundation
import MapKit

// MARK: - Text matching

enum PlaceSearchText {
    /// Case- and diacritic-insensitive tokens used to compare places and queries.
    static func tokens(_ value: String) -> [String] {
        normalized(value).split(separator: " ").map(String.init)
    }

    static func normalized(_ value: String) -> String {
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// True when every query token is a prefix of a token in the text.
    /// Typing more letters narrows an already visible list instead of replacing it.
    static func matches(_ text: String, query: String) -> Bool {
        let wanted = tokens(query)
        guard !wanted.isEmpty else { return false }
        let haystack = tokens(text)
        return wanted.allSatisfy { token in haystack.contains { $0.hasPrefix(token) } }
    }
}

// MARK: - Autocomplete suggestions

/// A completion returned by `MKLocalSearchCompleter`. Completions stream in
/// while the user types and carry no coordinate; resolving one with
/// `MKLocalSearch.Request(completion:)` is cheap and only happens on tap.
struct PlaceSuggestion: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let completion: MKLocalSearchCompletion

    init(_ completion: MKLocalSearchCompletion) {
        self.completion = completion
        self.title = completion.title
        self.subtitle = completion.subtitle
        self.id = Self.identifier(title: completion.title, subtitle: completion.subtitle)
    }

    static func identifier(title: String, subtitle: String) -> String {
        PlaceSearchText.normalized(title) + "|" + PlaceSearchText.normalized(subtitle)
    }

    static func == (lhs: PlaceSuggestion, rhs: PlaceSuggestion) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - Bundled destination directory

/// Instant, offline city matches from the bundled destination directory.
/// This keeps common city searches useful before the first network reply.
struct PlaceDirectory {
    struct Entry {
        let code: String
        let region: String
        let city: String
        let coordinate: Coordinate
    }

    private let entries: [Entry]

    static let shared = PlaceDirectory.bundled()

    init(tables: [String]) {
        var parsed: [Entry] = []
        for table in tables {
            for row in table.split(whereSeparator: \.isNewline) {
                let values = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard values.count == 6,
                      let latitude = Double(values[4]),
                      let longitude = Double(values[5]),
                      !values[3].isEmpty else { continue }
                parsed.append(Entry(code: values[1], region: values[2], city: values[3],
                                    coordinate: Coordinate(latitude: latitude, longitude: longitude)))
            }
        }
        entries = parsed
    }

    private static func bundled() -> PlaceDirectory {
        var tables: [String] = []
        if let url = Bundle.main.url(forResource: "places", withExtension: "tsv"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            tables.append(text)
        }
        if let url = Bundle.main.resourceURL?.appendingPathComponent("Stops/links.tsv"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            tables.append(text)
        }
        return PlaceDirectory(tables: tables)
    }

    func matches(_ query: String, limit: Int = 4) -> [PlaceResult] {
        let wanted = PlaceSearchText.normalized(query)
        let tokens = wanted.split(separator: " ").map(String.init)
        guard wanted.count >= 2, !tokens.isEmpty else { return [] }

        var ranked: [(score: Int, index: Int, entry: Entry)] = []
        for (index, entry) in entries.enumerated() {
            guard let score = Self.score(entry, query: wanted, tokens: tokens) else { continue }
            ranked.append((score, index, entry))
        }
        ranked.sort { $0.score == $1.score ? $0.index < $1.index : $0.score < $1.score }

        var seen = Set<String>()
        var results: [PlaceResult] = []
        for item in ranked {
            guard seen.insert(PlaceSearchText.normalized(item.entry.city)).inserted else { continue }
            results.append(item.entry.result)
            if results.count == limit { break }
        }
        return results
    }

    private static func score(_ entry: Entry, query: String, tokens: [String]) -> Int? {
        let city = PlaceSearchText.normalized(entry.city)
        let region = PlaceSearchText.normalized(entry.region)
        let code = PlaceSearchText.normalized(entry.code)
        if city == query { return 0 }
        if city.hasPrefix(query) { return 1 }
        if city.split(separator: " ").contains(where: { $0.hasPrefix(query) }) { return 2 }
        if city.contains(query) { return 3 }
        if region == query { return 4 }
        if region.hasPrefix(query) { return 5 }
        if region.contains(query) || code == query { return 6 }
        if tokens.allSatisfy({ city.contains($0) || region.contains($0) }) { return 7 }
        if tokens.allSatisfy({ city.contains($0) || region.contains($0) || code.contains($0) }) { return 8 }
        return nil
    }
}

extension PlaceDirectory.Entry {
    var result: PlaceResult {
        PlaceResult(
            id: "local|\(code)|\(PlaceSearchText.normalized(city))",
            name: city,
            subtitle: region.isEmpty ? code : "\(region) · \(code)",
            coordinate: coordinate
        )
    }
}

// MARK: - Result cache

struct PlaceSearchKey: Hashable {
    let query: String
    let latitudeBucket: Int
    let longitudeBucket: Int

    init(query: String, region: MKCoordinateRegion) {
        self.query = PlaceSearchText.normalized(query)
        // A ~5 km bucket keeps viewport-biased results relevant without
        // throwing the cache away on every tiny camera move.
        self.latitudeBucket = Int((region.center.latitude * 20).rounded())
        self.longitudeBucket = Int((region.center.longitude * 20).rounded())
    }
}

/// Small in-memory LRU cache with a time limit. Retyping a query or
/// navigating back to the search sheet is then instant.
final class PlaceSearchCache {
    private struct Entry {
        let results: [PlaceResult]
        let storedAt: Date
    }

    private var entries: [PlaceSearchKey: Entry] = [:]
    private var recency: [PlaceSearchKey] = []
    private let limit: Int
    private let lifetime: TimeInterval

    init(limit: Int = 48, lifetime: TimeInterval = 600) {
        self.limit = limit
        self.lifetime = lifetime
    }

    func results(for key: PlaceSearchKey, now: Date = Date()) -> [PlaceResult]? {
        guard let entry = entries[key] else { return nil }
        guard now.timeIntervalSince(entry.storedAt) < lifetime else {
            entries.removeValue(forKey: key)
            recency.removeAll { $0 == key }
            return nil
        }
        touch(key)
        return entry.results
    }

    func store(_ results: [PlaceResult], for key: PlaceSearchKey, now: Date = Date()) {
        entries[key] = Entry(results: results, storedAt: now)
        touch(key)
        while recency.count > limit {
            let oldest = recency.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }

    func removeAll() {
        entries.removeAll()
        recency.removeAll()
    }

    private func touch(_ key: PlaceSearchKey) {
        recency.removeAll { $0 == key }
        recency.append(key)
    }
}

// MARK: - Apple search service

/// Cancellation-aware wrappers around `MKLocalSearch`. `Task.cancel()` alone
/// does not stop the underlying network request, so the search object is
/// cancelled explicitly and stale results are rejected by the view model.
final class PlaceSearchService {
    private let cache: PlaceSearchCache
    private let directory: PlaceDirectory

    init(cache: PlaceSearchCache = PlaceSearchCache(), directory: PlaceDirectory = .shared) {
        self.cache = cache
        self.directory = directory
    }

    func cachedResults(query: String, region: MKCoordinateRegion) -> [PlaceResult]? {
        cache.results(for: PlaceSearchKey(query: query, region: region))
    }

    func directoryMatches(query: String, limit: Int = 4) -> [PlaceResult] {
        directory.matches(query, limit: limit)
    }

    func search(query: String, region: MKCoordinateRegion) async throws -> [PlaceResult] {
        let key = PlaceSearchKey(query: query, region: region)
        if let cached = cache.results(for: key) { return cached }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = region
        request.resultTypes = [.address, .pointOfInterest]
        let response = try await Self.response(for: MKLocalSearch(request: request))
        let results = Self.placeResults(from: response.mapItems)
        cache.store(results, for: key)
        return results
    }

    func resolve(_ suggestion: PlaceSuggestion) async throws -> PlaceResult? {
        let request = MKLocalSearch.Request(completion: suggestion.completion)
        let response = try await Self.response(for: MKLocalSearch(request: request))
        return Self.placeResults(from: response.mapItems).first
    }

    /// Local results lead (they are curated destinations), then fresh MapKit
    /// results, without repeating a city both lists already contain.
    static func merge(local: [PlaceResult], network: [PlaceResult]) -> [PlaceResult] {
        guard !local.isEmpty else { return network }
        var seen = Set(local.map { PlaceSearchText.normalized($0.name) })
        var merged = local
        for result in network where seen.insert(PlaceSearchText.normalized(result.name)).inserted {
            merged.append(result)
        }
        return merged
    }

    private static func response(for search: MKLocalSearch) async throws -> MKLocalSearch.Response {
        try Task.checkCancellation()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    search.start { response, error in
                        if let response {
                            continuation.resume(returning: response)
                        } else if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume(throwing: CancellationError())
                        }
                    }
                }
            } onCancel: {
                search.cancel()
            }
        } catch {
            // Cancelling makes MapKit report an error; surface it as
            // cancellation so callers never show a failure for a superseded query.
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    private static func placeResults(from items: [MKMapItem]) -> [PlaceResult] {
        var seen = Set<String>()
        return items.compactMap { item in
            guard let name = item.name, !name.isEmpty else { return nil }
            let coordinate = item.placemark.coordinate
            guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            let point = Coordinate(coordinate)
            let result = PlaceResult(
                id: PlaceResult.stableID(name: name, coordinate: point),
                name: name,
                subtitle: item.placemark.title ?? "",
                coordinate: point
            )
            guard seen.insert(result.id).inserted else { return nil }
            return result
        }
    }
}

extension PlaceResult {
    /// Stable identity so SwiftUI can reuse rows between refreshes.
    static func stableID(name: String, coordinate: Coordinate) -> String {
        String(format: "%@|%.5f|%.5f", PlaceSearchText.normalized(name),
               coordinate.latitude, coordinate.longitude)
    }
}
