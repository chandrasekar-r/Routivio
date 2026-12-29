import SwiftUI
import MapKit
import CoreLocation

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
        journeyFields(returnTo: .search, editingDestination: true)
        if plan.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
            searchHome
        } else {
            placeSearchResults(for: .destination)
        }
    }

    private var originSubtitle: String? {
        if plan.journeyOrigin == .currentLocation, gps.journeyCoordinate == nil {
            return "GPS unavailable"
        }
        return plan.journeyOrigin.subtitle
    }

    /// Keep both journey endpoints visible on destination search, alternatives
    /// and itinerary screens. The origin editor never changes the map viewport.
    private func journeyFields(returnTo: OriginSearchReturn, editingDestination: Bool = false) -> some View {
        VStack(spacing: 0) {
            Button { feed.activeSheet = .originSearch(returnTo: returnTo) } label: {
                HStack(spacing: 12) {
                    Image(systemName: plan.journeyOrigin == .currentLocation ? "location.fill" : "circle")
                        .foregroundStyle(Color.lime).frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        caption("From")
                        Text(plan.journeyOrigin.title).font(.headline)
                        if let subtitle = originSubtitle { caption(subtitle) }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 12).frame(minHeight: 54)
            }
            .accessibilityLabel("Starting point")
            .accessibilityValue(plan.journeyOrigin.title + (originSubtitle.map { ", " + $0 } ?? ""))
            .accessibilityHint("Search for a different starting point")
            Divider().padding(.leading, 34)
            if editingDestination {
                HStack(spacing: 12) {
                    Image(systemName: "mappin.circle.fill").foregroundStyle(Color.lime).frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        caption("To")
                        TextField("Search destination", text: $plan.searchQuery)
                            .accessibilityLabel("Destination")
                            .submitLabel(.search)
                            .onSubmit { reload() }
                            .onChange(of: plan.searchQuery) {
                                plan.searchPlaces(for: .destination, region: feed.visibleRegion)
                            }
                    }
                    if !plan.searchQuery.isEmpty {
                        Button { plan.searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("Clear destination")
                    }
                }.padding(.vertical, 8).frame(minHeight: 54)
            } else {
                Button { feed.activeSheet = .search } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(Color.lime).frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            caption("To")
                            Text(plan.selectedPlace?.name ?? "Choose destination").font(.headline)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 12).frame(minHeight: 54)
                }
                .accessibilityLabel("Destination")
                .accessibilityValue(plan.selectedPlace?.name ?? "Choose destination")
            }
        }.padding(.horizontal, 14).surfaceCard(radius: 16)
    }

    @ViewBuilder func originSearch(returnTo: OriginSearchReturn) -> some View {
        Button { feed.activeSheet = returnTo.page } label: {
            Label("Back", systemImage: "chevron.left").foregroundStyle(Color.lime).frame(minHeight: 44)
        }
        field("Search address or station", $plan.originSearchQuery)
            .accessibilityIdentifier("originSearchField")
            .onSubmit { reload() }
            .onChange(of: plan.originSearchQuery) {
                plan.searchPlaces(for: .origin, region: feed.visibleRegion)
            }
        Button { chooseOrigin(.currentLocation, returnTo: returnTo) } label: {
            HStack(spacing: 12) {
                Image(systemName: "location.fill").foregroundStyle(Color.lime)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Current location").bold()
                    caption(gps.journeyCoordinate == nil ? "GPS unavailable — enable location" : "GPS")
                }
                Spacer()
                if plan.journeyOrigin == .currentLocation {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.lime)
                }
            }.row(selected: plan.journeyOrigin == .currentLocation)
        }
        if gps.journeyCoordinate == nil &&
            (gps.authorizationStatus == .denied || gps.authorizationStatus == .restricted) {
            Button { gps.openSettings() } label: {
                Label("Open location settings", systemImage: "gear").foregroundStyle(Color.lime).frame(minHeight: 44)
            }
        }
        Button { chooseOrigin(.mapCenter(Coordinate(feed.visibleRegion.center)), returnTo: returnTo) } label: {
            Label("Use map center", systemImage: "map").row()
        }
        if plan.originSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
            if !plan.recentPlaces.isEmpty {
                caption("Recent")
                ForEach(plan.recentPlaces) { place in
                    placeRow(place, target: .origin)
                }
            }
        } else {
            placeSearchResults(for: .origin)
        }
    }

    private func chooseOrigin(_ origin: JourneyOrigin, returnTo: OriginSearchReturn) {
        let changed = plan.selectOrigin(origin)
        if origin == .currentLocation, gps.journeyCoordinate == nil { gps.start() }
        feed.activeSheet = changed && returnTo == .routeDetails ? .routes : returnTo.page
    }

    @ViewBuilder private func placeSearchResults(for target: RoutingViewModel.SearchTarget) -> some View {
        searchFeedback
        if !plan.searchSuggestions.isEmpty {
            caption("Suggestions")
            ForEach(plan.searchSuggestions) { suggestion in
                suggestionRow(suggestion, target: target)
            }
        }
        if !visibleSearchResults.isEmpty {
            if !plan.searchSuggestions.isEmpty { caption("Places") }
            ForEach(visibleSearchResults) { place in
                placeRow(place, target: target)
            }
        }
    }

    private func acceptPlace(_ place: PlaceResult, target: RoutingViewModel.SearchTarget) {
        guard feed.activeSheet == page else { return }
        if target == .origin, case .originSearch(let returnTo) = page {
            chooseOrigin(.place(place), returnTo: returnTo)
        } else if target == .destination, page == .search {
            plan.selectPlace(place)
            feed.activeSheet = .routes
        }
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
                    Button { acceptPlace(place, target: .destination) } label: {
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

    @ViewBuilder private func suggestionRow(_ suggestion: PlaceSuggestion, target: RoutingViewModel.SearchTarget) -> some View {
        HStack {
            Button {
                Task {
                    if let place = await plan.resolveSuggestion(suggestion) {
                        acceptPlace(place, target: target)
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
            if target == .destination {
                Button {
                    Task {
                        if let place = await plan.resolveSuggestion(suggestion), feed.activeSheet == page {
                            showArea(place.coordinate)
                        }
                    }
                } label: {
                    Image(systemName:"map.fill").frame(width:44,height:44).foregroundStyle(Color.lime)
                }.accessibilityLabel("Show \(suggestion.title) on map")
            }
        }
    }

    @ViewBuilder private func placeRow(_ place: PlaceResult, target: RoutingViewModel.SearchTarget) -> some View {
        HStack {
            Button { acceptPlace(place, target: target) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(Color.lime)
                        .frame(width: 38, height: 38).background(Color.deckRaised, in: .rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(place.name).bold()
                        caption(place.subtitle)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.muted)
                }.row()
            }
            if target == .destination {
                Button {
                    showArea(place.coordinate)
                } label: {
                    Image(systemName:"map.fill").frame(width:44,height:44).foregroundStyle(Color.lime)
                }.accessibilityLabel("Show \(place.name) on map")
            }
        }
    }
    @ViewBuilder var suggestions: some View {
        journeyFields(returnTo: .routes)
        HStack(spacing: 8) {
            ForEach(TravelMode.allCases) { mode in
                let selected = plan.selectedMode == mode
                Button {
                    if !selected { plan.selectedMode = mode; selectedSuggestionID = nil; reload() }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: mode.symbol).font(.headline)
                        Text(mode.title).font(.caption.bold())
                    }.foregroundStyle(selected ? Color.lime : Color.muted)
                        .frame(maxWidth: .infinity, minHeight: 56).surfaceCard(selected: selected, radius: 14)
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        if plan.selectedMode == .transit,
           let origin = plan.journeyOrigin.coordinate(currentLocation: gps.journeyCoordinate),
           origin.inBerlin, plan.selectedPlace?.coordinate.inBerlin == true {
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
            let fastest = plan.suggestions.min { $0.duration < $1.duration }
            let chosen = plan.suggestions.first { $0.id == selectedSuggestionID } ?? fastest
            Text("Available routes").font(.headline)
            ForEach(plan.suggestions) { path in
                let selected = chosen?.id == path.id
                Button { selectedSuggestionID = path.id } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center) {
                            Image(systemName: path.mode.symbol).foregroundStyle(Color.lime)
                            Text(DurationFormatter.string(path.duration)).font(.title2.bold().monospacedDigit())
                            Spacer(minLength: 0)
                            if fastest?.id == path.id && plan.suggestions.count > 1 {
                                Text("Fastest").font(.caption.bold()).foregroundStyle(Color.lime)
                            }
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? Color.lime : Color.muted)
                        }
                        if let start = path.departure, let end = path.arrival {
                            Text(start.formatted(date: .omitted, time: .shortened) + " – " + end.formatted(date: .omitted, time: .shortened))
                                .font(.subheadline.monospacedDigit())
                        }
                        let lines = path.legs.compactMap(\.line)
                        if !lines.isEmpty {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 6) {
                                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                        if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Color.muted) }
                                        Ticket(line: line)
                                    }
                                }
                                Text(lines.map(\.displayName).joined(separator: " → "))
                                    .font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
                            }
                        } else { caption(path.title) }
                        if path.mode == .transit {
                            caption((path.transfers == 0 ? "Direct" : "\(path.transfers) transfer" + (path.transfers == 1 ? "" : "s"))
                                    + (path.walkingDistance > 0 ? " · \(Int(path.walkingDistance)) m walking" : ""))
                        } else if let distance = path.distance {
                            caption(distance < 1000 ? "\(Int(distance)) m" : String(format: "%.1f km", distance / 1000))
                        }
                    }.row(selected: selected)
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    var selectedRouteSuggestion: RouteSuggestion? {
        plan.suggestions.first { $0.id == selectedSuggestionID }
            ?? plan.suggestions.min { $0.duration < $1.duration }
    }

    var showSelectedRoute: some View {
        Button {
            guard let path = selectedRouteSuggestion else { return }
            feed.followedVehicleID = nil
            plan.showOnMap(path)
            feed.activeSheet = nil
        } label: { Label("Show selected route", systemImage: "map.fill").primaryAction() }
        .disabled(selectedRouteSuggestion == nil || plan.isLoadingRoutes || plan.routeError != nil)
    }

    @ViewBuilder var itinerary: some View {
        if let path = plan.activeRoute {
            Text(path.summary).font(.title2.bold()).tracking(-0.5)
            journeyFields(returnTo: .routeDetails)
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
                        Label("Next to catch", systemImage: "tram.fill").font(.headline).foregroundStyle(Color.lime)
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
                    }.row(selected: true)
                }
            }
            Text("Journey").font(.headline)
            ForEach(path.legs) { leg in
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        if let line = leg.line { Ticket(line:line) }
                        else {
                            Image(systemName: leg.kind == .walking ? "figure.walk" : "car.fill")
                                .frame(width: 38, height: 38).foregroundStyle(Color.lime)
                                .background(Color.deckRaised, in: .rect(cornerRadius: 10))
                        }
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
            routeVehiclesList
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
