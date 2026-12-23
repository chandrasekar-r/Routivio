import SwiftUI

extension Station {
    private func showArea(_ point: Coordinate) {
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
        if plan.isSearching { ProgressView() }
        else if let error = plan.searchError { Text(error).foregroundStyle(.orange) }
        else if plan.searchQuery.count < 2 {
            caption("Jump to a map · coverage varies by operator")
            destinations("Germany · 16 states", MapDestination.germany)
            destinations("Europe by country", MapDestination.europe)
            caption("Suggested searches")
            ForEach(["Alexanderplatz","Berlin Hauptbahnhof","Vienna, Austria","Paris, France","Prague, Czechia","London, UK","Madrid, Spain"],id:\.self) { place in
                Button { plan.searchQuery = place } label: { Label(place,systemImage:"arrow.up.left").row() }
            }
        } else if plan.searchResults.isEmpty { Text("No matching places") }
        ForEach(plan.searchResults) { place in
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
}

// Navigation shortcuts only. The feed accepts every local viewport independently.
private struct MapDestination: Identifiable {
    let region: String
    let city: String
    let point: Coordinate
    var id: String { region }
    init(_ region: String, _ city: String, _ latitude: Double, _ longitude: Double) {
        self.region = region
        self.city = city
        point = Coordinate(latitude:latitude,longitude:longitude)
    }

    static let germany: [Self] = [
        .init("Baden-Württemberg","Stuttgart",48.784,9.182),
        .init("Bavaria","Munich",48.14,11.56),
        .init("Berlin","Alexanderplatz",52.521,13.412),
        .init("Brandenburg","Potsdam",52.392,13.067),
        .init("Bremen","Bremen",53.083,8.813),
        .init("Hamburg","Hamburg",53.551,9.994),
        .init("Hesse","Frankfurt",50.107,8.664),
        .init("Lower Saxony","Hanover",52.377,9.742),
        .init("Mecklenburg-Western Pomerania","Rostock",54.078,12.131),
        .init("North Rhine-Westphalia","Cologne",50.942,6.958),
        .init("Rhineland-Palatinate","Mainz",50.001,8.259),
        .init("Saarland","Saarbrücken",49.241,6.991),
        .init("Saxony","Dresden",51.05,13.74),
        .init("Saxony-Anhalt","Magdeburg",52.131,11.626),
        .init("Schleswig-Holstein","Kiel",54.315,10.132),
        .init("Thuringia","Erfurt",50.972,11.038)
    ]
    static let europe: [Self] = [
        .init("Albania","Tirana",41.328,19.819),
        .init("Andorra","Andorra la Vella",42.506,1.523),
        .init("Armenia","Yerevan",40.178,44.513),
        .init("Austria","Vienna",48.206,16.349),
        .init("Azerbaijan","Baku",40.38,49.849),
        .init("Belarus","Minsk",53.891,27.551),
        .init("Belgium","Brussels",50.846,4.357),
        .init("Bosnia and Herzegovina","Sarajevo",43.855,18.407),
        .init("Bulgaria","Sofia",42.698,23.322),
        .init("Croatia","Zagreb",45.805,15.979),
        .init("Cyprus","Nicosia",35.169,33.36),
        .init("Czechia","Prague",50.084,14.427),
        .init("Denmark","Copenhagen",55.673,12.565),
        .init("Estonia","Tallinn",59.437,24.753),
        .init("Finland","Helsinki",60.171,24.941),
        .init("France","Paris",48.858,2.348),
        .init("Georgia","Tbilisi",41.695,44.801),
        .init("Germany","Berlin",52.521,13.412),
        .init("Greece","Athens",37.975,23.735),
        .init("Guernsey","St Peter Port",49.454,-2.536),
        .init("Hungary","Budapest",47.498,19.055),
        .init("Iceland","Reykjavík",64.144,-21.928),
        .init("Ireland","Dublin",53.348,-6.259),
        .init("Italy","Rome",41.901,12.501),
        .init("Kosovo","Pristina",42.662,21.164),
        .init("Latvia","Riga",56.947,24.12),
        .init("Liechtenstein","Vaduz",47.14,9.522),
        .init("Lithuania","Vilnius",54.671,25.284),
        .init("Luxembourg","Luxembourg",49.6,6.134),
        .init("Malta","Valletta",35.895,14.509),
        .init("Moldova","Chișinău",47.024,28.832),
        .init("Monaco","Monte Carlo",43.738,7.429),
        .init("Montenegro","Podgorica",42.433,19.267),
        .init("Netherlands","Amsterdam",52.378,4.9),
        .init("North Macedonia","Skopje",41.996,21.432),
        .init("Norway","Oslo",59.911,10.75),
        .init("Poland","Warsaw",52.23,21.004),
        .init("Portugal","Lisbon",38.714,-9.14),
        .init("Romania","Bucharest",44.436,26.102),
        .init("Russia","Moscow",55.757,37.616),
        .init("San Marino","San Marino",43.936,12.447),
        .init("Serbia","Belgrade",44.816,20.46),
        .init("Slovakia","Bratislava",48.148,17.108),
        .init("Slovenia","Ljubljana",46.058,14.51),
        .init("Spain","Madrid",40.417,-3.704),
        .init("Sweden","Stockholm",59.33,18.059),
        .init("Switzerland","Zürich",47.378,8.54),
        .init("Türkiye","Istanbul",41.022,28.974),
        .init("Ukraine","Kyiv",50.45,30.523),
        .init("United Kingdom","London",51.507,-0.125),
        .init("Vatican City","St Peter’s Square",41.902,12.457)
    ]
}
