import SwiftUI

extension Station {
    func showArea(_ point: Coordinate) {
        plan.clearRoute()
        feed.filterToRoute(nil)
        feed.selectedLineID = nil
        feed.activeSheet = nil
        feed.focusCoordinate = point
    }

    private func destinations(_ title: String, _ items: [MapDestination]) -> some View {
        DisclosureGroup(title) {
            ForEach(items) { item in
                Button { showArea(item.point) } label: {
                    HStack {
                        VStack(alignment:.leading) {
                            Text(item.region).font(.headline)
                            if item.city != item.region { caption(item.city) }
                        }
                        Spacer()
                        Image(systemName:"map").foregroundStyle(Color.lime)
                    }.row()
                }
            }
        }.padding(.vertical,6)
    }

    @ViewBuilder var search: some View {
        field("Address, station or landmark",$plan.searchQuery)
            .onSubmit { reload() }
            .onChange(of:plan.searchQuery) { plan.searchPlaces(region:feed.visibleRegion) }
        if trimmedSearch.count < 2 {
            searchHome
        } else {
            searchFeedback
            if !plan.searchSuggestions.isEmpty {
                caption("Suggestions")
                ForEach(plan.searchSuggestions) { suggestion in
                    suggestionRow(suggestion)
                }
            }
            if !visibleSearchResults.isEmpty {
                if !plan.searchSuggestions.isEmpty { caption("Places") }
                ForEach(visibleSearchResults) { place in
                    placeRow(place)
                }
            }
        }
    }

    private var trimmedSearch: String {
        plan.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// MapKit can suggest the same name that the full search returns; keep the
    /// fast completion row and drop the duplicate below it.
    private var visibleSearchResults: [PlaceResult] {
        let suggested = Set(plan.searchSuggestions.map { PlaceSearchText.normalized($0.title) })
        return plan.searchResults.filter { !suggested.contains(PlaceSearchText.normalized($0.name)) }
    }

    @ViewBuilder private var searchFeedback: some View {
        if plan.isSearching && plan.searchSuggestions.isEmpty && plan.searchResults.isEmpty {
            HStack(spacing:8) { ProgressView(); caption("Searching…") }
        } else if plan.isSearching {
            HStack(spacing:8) { ProgressView().controlSize(.small); caption("Searching more places…") }
        }
        if let error = plan.searchError { Text(error).foregroundStyle(.orange) }
        if !plan.isSearching && plan.searchError == nil
            && plan.searchSuggestions.isEmpty && plan.searchResults.isEmpty {
            Text("No matching places")
        }
    }

    @ViewBuilder private var searchHome: some View {
        if !plan.recentPlaces.isEmpty {
            caption("Recent")
            ForEach(plan.recentPlaces) { place in
                HStack {
                    Button { plan.selectPlace(place); feed.activeSheet = .routes } label: {
                        VStack(alignment:.leading) {
                            Text(place.name).bold()
                            caption(place.subtitle)
                        }.row()
                    }
                    Button { showArea(place.coordinate) } label: {
                        Image(systemName:"map.fill").frame(width:44,height:44).foregroundStyle(Color.lime)
                    }.accessibilityLabel("Show \(place.name) on map")
                }
            }
        }
        caption("Choose an area, then open Nearby for stops and service details.")
        ForEach(MapDestination.groups, id: \.self) { group in
            destinations(group, MapDestination.all.filter { $0.group == group }.sorted { $0.region < $1.region })
        }
        caption("Suggested searches")
        ForEach(["Alexanderplatz","Berlin Hauptbahnhof","Vienna, Austria","Paris, France","Prague, Czechia","London, UK","Madrid, Spain"],id:\.self) { place in
            Button { plan.searchQuery = place } label: { Label(place,systemImage:"arrow.up.left").row() }
        }
    }

    @ViewBuilder private func suggestionRow(_ suggestion: PlaceSuggestion) -> some View {
        HStack {
            Button {
                Task {
                    if let place = await plan.resolveSuggestion(suggestion) {
                        plan.selectPlace(place)
                        feed.activeSheet = .routes
                    }
                }
            } label: {
                HStack(alignment:.center, spacing:10) {
                    Image(systemName:"magnifyingglass").foregroundStyle(Color.lime)
                    VStack(alignment:.leading) {
                        Text(suggestion.title).bold()
                        caption(suggestion.subtitle)
                    }
                    Spacer()
                    if plan.resolvingSuggestionID == suggestion.id { ProgressView() }
                    else { Image(systemName:"chevron.right").font(.caption) }
                }.row()
            }
            Button {
                Task {
                    if let place = await plan.resolveSuggestion(suggestion) {
                        showArea(place.coordinate)
                    }
                }
            } label: {
                Image(systemName:"map.fill").frame(width:44,height:44).foregroundStyle(Color.lime)
            }.accessibilityLabel("Show \(suggestion.title) on map")
        }
    }

    @ViewBuilder private func placeRow(_ place: PlaceResult) -> some View {
        HStack {
            Button { plan.selectPlace(place); feed.activeSheet = .routes } label: {
                VStack(alignment:.leading) {
                    Text(place.name).bold()
                    caption(place.subtitle)
                }.row()
            }
            Button {
                showArea(place.coordinate)
            } label: {
                Image(systemName:"map.fill").frame(width:44,height:44).foregroundStyle(Color.lime)
            }.accessibilityLabel("Show \(place.name) on map")
        }
    }
    @ViewBuilder var suggestions: some View {
        Button { feed.activeSheet = .search } label: {
            Label(plan.selectedPlace?.name ?? "Change destination",systemImage:"chevron.left")
                .foregroundStyle(Color.lime).frame(minHeight:40)
        }
        caption(useMapCenter ? "From map center" : "From your location")
        Picker("Travel mode",selection:$plan.selectedMode) {
            ForEach(TravelMode.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).onChange(of:plan.selectedMode) { reload() }
        if plan.selectedMode == .transit, Coordinate(origin).inBerlin, plan.selectedPlace?.coordinate.inBerlin == true {
            Toggle("Step-free · avoid reported lift outages", isOn: $plan.avoidsLiftOutages)
                .onChange(of: plan.avoidsLiftOutages) { reload() }
            if plan.avoidsLiftOutages {
                caption("Uses VBB accessibility and reported station outages. Check conditions before travelling.")
            }
        }
        if plan.isLoadingRoutes { ProgressView("Finding routes") }
        else if let error = plan.routeError { Text(error).foregroundStyle(.orange) }
        else if plan.suggestions.isEmpty { Text("No routes found. Try a different mode.") }
        else {
            ForEach(plan.suggestions) { path in
                Button {
                    feed.followedVehicleID = nil
                    plan.showOnMap(path)
                    feed.activeSheet = nil
                } label: {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Image(systemName:path.mode.symbol).foregroundStyle(Color.lime)
                            Text(path.summary).font(.headline)
                            Spacer()
                            Image(systemName:"arrow.up.right")
                        }
                        if let start = path.departure, let end = path.arrival {
                            Text(start.formatted(date:.omitted,time:.shortened)+" – "+end.formatted(date:.omitted,time:.shortened))
                        }
                        caption(path.lineNames.isEmpty ? path.title : path.lineNames.joined(separator:"  →  "))
                    }.row()
                }
            }
        }
    }
    @ViewBuilder var itinerary: some View {
        if let path = plan.activeRoute {
            Text(path.summary).font(.headline)
            Button {
                feed.followedVehicleID = nil
                feed.isFollowingUser = false
                lens.fit(path)
                feed.activeSheet = nil
            } label: { Label("Show route",systemImage:"map.fill").primaryAction() }
            HStack {
                Button("Alternatives") { feed.activeSheet = .routes }
                Spacer()
                Button("Clear route") { plan.clearRoute(); feed.activeSheet = nil }.foregroundStyle(.orange)
            }.frame(minHeight:44)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let ride = path.nextRide(at: context.date), let departure = ride.departure {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Next to catch", systemImage: "tram.fill").font(.headline)
                        Text(ride.title)
                        Text("Board at " + ride.originName)
                        Text(departure, style: .relative).font(.caption.monospacedDigit())
                        if let transfer = path.transferTime(before: ride) {
                            caption("\(Int(transfer / 60)) min between arrival and departure")
                        }
                        if let id = ride.tripID, let vehicle = routeVehicles.first(where: { $0.id == id }) {
                            Button("Highlight vehicle on map") {
                                feed.isFollowingUser = false
                                feed.selectedVehicleID = vehicle.id
                                feed.focusCoordinate = vehicle.coordinate
                                feed.activeSheet = nil
                            }.buttonStyle(.bordered)
                        }
                    }.row()
                }
            }
            routeVehiclesList
            ForEach(path.legs) { leg in
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        if let line = leg.line { Ticket(line:line) }
                        Text(leg.title).font(.headline)
                    }
                    Text(leg.originName + " → " + leg.destinationName)
                    HStack {
                        if let date = leg.departure { Text(date,style:.time) }
                        if let duration = leg.duration { Text(DurationFormatter.string(duration)) }
                        if leg.stopoverCount > 0 { Text("\(leg.stopoverCount) stops") }
                        if let distance = leg.distance { Text("\(Int(distance)) m") }
                        Timing(seconds:leg.delay)
                    }.font(.caption)
                    ForEach(Array(leg.instructions.enumerated()),id:\.offset) { _, text in
                        Label(text,systemImage:"arrow.turn.up.right").font(.subheadline)
                    }
                }.row()
            }
        }
    }

    /// Live vehicles on the chosen route. `displayedVehicles` is already
    /// narrowed to the active route's lines whenever one is selected.
    private var routeVehicles: [Vehicle] { feed.displayedVehicles }

    @ViewBuilder private var routeVehiclesList: some View {
        if !routeVehicles.isEmpty {
            caption("Active on this route · \(routeVehicles.count)")
            ForEach(routeVehicles) { vehicle in
                Button { feed.openVehicle(id: vehicle.id) } label: {
                    HStack {
                        Ticket(line: vehicle.line)
                        VStack(alignment:.leading) {
                            Text(vehicle.direction).bold()
                            if let stop = vehicle.nextStop { caption("Next · " + stop.name) }
                        }
                        Spacer()
                        if let delay = vehicle.delay { Timing(seconds: delay) }
                        Image(systemName:"chevron.right").font(.caption)
                    }.row()
                }
            }
        }
    }
}

// Navigation shortcuts only. The feed accepts every local viewport independently.
private struct MapDestination: Identifiable {
    let region: String
    let city: String
    let point: Coordinate
    var id: String { region }
    let group: String
    static let all: [Self] = {
        guard let url = Bundle.main.url(forResource:"places",withExtension:"tsv"),
              let text = try? String(contentsOf:url,encoding:.utf8) else { return [] }
        let additional = Bundle.main.resourceURL.flatMap {
            try? String(contentsOf:$0.appendingPathComponent("Stops/links.tsv"),encoding:.utf8)
        } ?? ""
        return (text+"\n"+additional).split(whereSeparator: \.isNewline).compactMap { row in
            let values = row.split(separator:"\t")
            guard values.count == 6, let lat = Double(values[4]), let lon = Double(values[5]) else { return nil }
            return Self(region:String(values[2]),city:String(values[3]),
                        point:Coordinate(latitude:lat,longitude:lon),group:String(values[0]))
        }
    }()
    static let groups = all.reduce(into:[String]()) { groups, item in
        if !groups.contains(item.group) { groups.append(item.group) }
    }
}
