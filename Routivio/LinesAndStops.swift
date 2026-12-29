import SwiftUI
import MapKit

struct Station: View {
    let page: AppSheet
    @ObservedObject var feed: AppViewModel
    @ObservedObject var plan: RoutingViewModel
    @ObservedObject var gps: LocationManager
    let lens: Lens
    @State var query = ""
    @State var selectedSuggestionID: String?
    @State private var showsAlertSettings = false
    @EnvironmentObject private var alerts: SavedLineAlerts
    @State private var liftResult: Result<[LiftOutage], Error>?
    var useMapCenter: Bool {
        guard let gps = gps.coordinate else { return true }
        let center = feed.visibleRegion.center
        return abs(gps.latitude-center.latitude) > 0.025 || abs(gps.longitude-center.longitude) > 0.04
    }
    // Nearby browsing still uses the viewport when the rider has panned away.
    // Journey routing instead uses plan.journeyOrigin, which defaults to GPS.
    var nearbyOrigin: CLLocationCoordinate2D { useMapCenter ? feed.visibleRegion.center : (gps.coordinate ?? feed.visibleRegion.center) }

    private var title: String {
        switch page {
        case .lines: "Active lines"
        case .nearby: "Nearby stops"
        case .stop: "Departures"
        case .vehicle: "Trip tracker"
        case .search: "Where to?"
        case .originSearch: "Starting point"
        case .routes: "Choose a route"
        case .routeDetails: plan.selectedPlace?.name ?? "Directions"
        case .about: "Routivio"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.title.bold()).tracking(-0.7).lineLimit(2)
                Spacer()
                Button { reload() } label: { Image(systemName:"arrow.clockwise").frame(width:44,height:44) }
                    .accessibilityLabel("Refresh")
                Button { feed.closeSheet() } label: {
                    Image(systemName:"xmark").font(.headline).frame(width:44,height:44).background(Color.deck,in:Circle())
                }.accessibilityLabel("Close")
            }.padding(.horizontal,20).padding(.top,20).padding(.bottom,12)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    if let error = feed.errorMessage { Text(error).foregroundStyle(.orange).font(.subheadline) }
                    switch page {
                    case .lines: lines
                    case .nearby: nearby
                    case .stop: departures
                    case .vehicle: trip
                    case .about: about
                    case .search: search
                    case .originSearch(let returnTo): originSearch(returnTo: returnTo)
                    case .routes: suggestions
                    case .routeDetails: itinerary
                    }
                }.padding(.horizontal,20).padding(.bottom,30)
            }.scrollDismissesKeyboard(.interactively)
            .refreshable { reload() }
            if page == .routes, selectedRouteSuggestion != nil, !plan.isLoadingRoutes, plan.routeError == nil {
                showSelectedRoute.padding(.horizontal, 20).padding(.vertical, 10)
                    .background(Color.night)
            }
        }.foregroundStyle(.white)
        .task(id:page) {
            if DesignSmoke.screen != nil { return }
            switch page {
            case .search:
                plan.beginPlaceSearch(.destination, region: feed.visibleRegion)
            case .originSearch:
                plan.beginPlaceSearch(.origin, region: feed.visibleRegion)
            case .nearby,.stop,.routes: reload()
            default: break
            }
        }
        .onChange(of: gps.journeyCoordinate != nil) {
            // Retry once a first GPS fix arrives (or permission is revoked),
            // not on every movement update, and never for a manual origin.
            if page == .routes, plan.journeyOrigin == .currentLocation { reload() }
        }
    }

    func reload() {
        if DesignSmoke.screen != nil { return }
        switch page {
        case .nearby: Task { await feed.loadNearby(at:nearbyOrigin) }
        case .stop(let id): Task { await feed.loadDepartures(stopID:id) }
        case .vehicle(let id): feed.loadTrip(id:id)
        case .search: plan.searchPlaces(for:.destination, region:feed.visibleRegion,immediate:true)
        case .originSearch: plan.searchPlaces(for:.origin, region:feed.visibleRegion,immediate:true)
        case .routes: plan.loadRoutes(currentLocation:gps.journeyCoordinate)
        default: Task { await feed.refreshAll() }
        }
    }

    func caption(_ value:String) -> some View {
        Text(value).font(.footnote.weight(.medium)).foregroundStyle(Color.muted)
    }
    func field(_ hint:String,_ binding:Binding<String>) -> some View {
        HStack {
            Image(systemName:"magnifyingglass").foregroundStyle(Color.lime)
            TextField(hint,text:binding).submitLabel(.search)
            if !binding.wrappedValue.isEmpty {
                Button { binding.wrappedValue = "" } label: { Image(systemName:"xmark.circle.fill").frame(width:44,height:44) }
                    .accessibilityLabel("Clear")
            }
        }.padding(.horizontal,14).frame(minHeight:54).surfaceCard(radius:16)
    }

    @ViewBuilder var lines: some View {
        field("Line or operator",$query)
        Button { showsAlertSettings = true } label: {
            Label("Saved-line alerts", systemImage: "bell").row()
        }.sheet(isPresented: $showsAlertSettings) {
            SavedLineAlertSettings(stops: feed.savedStops, lines: feed.savedLines)
                .environmentObject(alerts)
        }
        Button { feed.selectLine(nil); feed.activeSheet = nil } label: {
            Label("Show all visible lines",systemImage:"square.stack.3d.up").primaryAction()
        }
        if !feed.savedLines.isEmpty {
            Text("Saved lines").font(.headline)
            ForEach(feed.savedLines) { line in
                HStack {
                    Button { feed.selectLine(line); feed.activeSheet = nil } label: { Ticket(line: line) }
                    Spacer()
                    saveLineButton(line)
                }.row()
            }
        }
        let matches = feed.activeLines.filter {
            query.isEmpty || ($0.displayName+" "+($0.operatorName ?? "")).localizedCaseInsensitiveContains(query)
        }
        Text("In this view").font(.headline)
        caption("\(matches.count) lines · Adjust the map or modes to see more.")
        ForEach(matches) { line in
            HStack {
            Button { feed.selectLine(line); feed.activeSheet = nil } label: {
                HStack {
                    Ticket(line:line)
                    VStack(alignment:.leading) {
                        Text(line.product.title).bold()
                        if let name = line.operatorName { caption(name) }
                        let notices = Set(feed.displayedVehicles.filter { $0.line.id == line.id }.flatMap { $0.service.notices }
                                          + feed.departures.filter { $0.line.id == line.id }.flatMap { $0.service.notices })
                        ForEach(notices.sorted(), id: \.self) { caption($0) }
                    }
                    Spacer()
                    Text("\(feed.vehicleCount(for:line))").monospacedDigit()
                    Image(systemName:feed.selectedLineID == line.id ? "checkmark.circle.fill" : "chevron.right").foregroundStyle(Color.lime)
                }.row()
            }
            saveLineButton(line)
            }
        }
    }

    private func saveLineButton(_ line: TransitLine) -> some View {
        let saved = feed.savedLines.contains { $0.id == line.id }
        return Button { feed.toggleSavedLine(line) } label: {
            Image(systemName: saved ? "star.fill" : "star").foregroundStyle(Color.lime).frame(width: 44, height: 44)
        }.accessibilityLabel(saved ? "Remove saved \(line.displayName)" : "Save \(line.displayName)")
    }

    @ViewBuilder var nearby: some View {
        HStack {
            Label(useMapCenter ? "Near map center" : "Near your location",
                  systemImage: useMapCenter ? "map" : "location.fill")
                .font(.subheadline.bold()).foregroundStyle(Color.lime)
            Spacer()
            Button {
                feed.showsNearbyStops = true
                feed.activeSheet = nil
            } label: { Text("Map").font(.subheadline.bold()).padding(.horizontal, 12).frame(minHeight: 44).surfaceCard(radius: 12) }
            .accessibilityLabel("Show nearby stops on map")
        }
        if !feed.savedStops.isEmpty {
            Text("Saved stops").font(.headline)
            ForEach(feed.savedStops) { stop in
                Button { feed.openStop(stop) } label: {
                    Label(stop.name, systemImage: "star.fill").row()
                }
            }
        }
        caption(useMapCenter ? "Within 2 km of map center" : "Within 2 km of you")
        if feed.isLoadingNearby { ProgressView() }
        else if feed.nearbyStops.isEmpty { Text("No stops nearby. Move the map and try again.") }
        if let stop = feed.nearbyStops.first, stop.mappedLines != nil {
            caption(stop.frequencyBoard ? "Estimated service intervals · local time" : "Mapped locations · departure times unavailable")
            sourceLink(stop)
        }
        if !feed.nearbyStops.isEmpty { Text("Stops in this area").font(.headline) }
        ForEach(feed.nearbyStops) { stop in
            Button { feed.openStop(stop) } label: {
                HStack {
                    Image(systemName: stop.products.sorted { $0.rawValue < $1.rawValue }.first?.symbol ?? "mappin.circle.fill")
                        .foregroundStyle(Color.lime).font(.title3).frame(width:44,height:44).background(Color.deckRaised,in:.rect(cornerRadius:12))
                    VStack(alignment:.leading,spacing:5) {
                        Text(stop.name).bold()
                        caption(stop.isAirport ? "Airport" : stop.products.map(\.title).sorted().joined(separator:" · "))
                    }
                    Spacer()
                    if let distance = stop.distance { caption("\(distance) m") }
                    Image(systemName:"chevron.right").font(.caption)
                }.row()
            }
        }
    }

    @ViewBuilder private func sourceLink(_ stop: NearbyStop) -> some View {
        if stop.id.hasPrefix("local:freqGT") {
            Link("AhíViene · Municipalidad de Guatemala (DMU / DIGM)",destination:URL(string:"https://ahiviene.vercel.app/datos")!)
        } else if stop.id.hasPrefix("local:freqEC") {
            Link("Morlaco · Cuenca en Datos · noncommercial",destination:URL(string:"https://github.com/NezuSas/morlaco#licencia-de-los-datos")!)
        } else if stop.isAirport {
            Link("OurAirports",destination:URL(string:"https://ourairports.com/data/")!)
        } else {
            Link("© OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
            HStack {
                Link("OpenFreeMap",destination:URL(string:"https://openfreemap.org/")!)
                Link("© OpenMapTiles",destination:URL(string:"https://openmaptiles.org/")!)
            }
        }
    }

    @ViewBuilder var departures: some View {
        if let stop = feed.selectedStop {
            let saved = feed.savedStops.contains { $0.id == stop.id }
            Button { feed.activeSheet = .nearby } label: {
                Label("Nearby stops", systemImage: "chevron.left").foregroundStyle(Color.lime).frame(minHeight: 44)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(stop.name).font(.title2.bold()).tracking(-0.5)
                caption(stop.products.map(\.title).sorted().joined(separator: " · "))
                HStack {
                    Button { feed.toggleSavedStop(stop) } label: {
                        Label(saved ? "Saved" : "Save", systemImage: saved ? "star.fill" : "star").secondaryAction()
                    }.accessibilityLabel(saved ? "Remove saved stop" : "Save stop")
                    if stop.id.matchesVBBStationID || stop.id.hasPrefix("eu:") {
                        ShareLink(item: transitShareURL(kind: "stop", id: stop.id)) {
                            Label("Share", systemImage: "square.and.arrow.up").secondaryAction()
                        }
                    }
                    Button {
                        feed.focusCoordinate = stop.coordinate
                        feed.activeSheet = nil
                    } label: { Label("Map", systemImage: "map").secondaryAction() }
                    .accessibilityLabel("Show station on map")
                }
            }.row()
            if stop.id.matchesVBBStationID {
                VStack(alignment: .leading, spacing: 6) {
                    switch liftResult {
                    case .success(let outages):
                        if outages.isEmpty { caption("No lift outages reported for this stop") }
                        ForEach(outages.indices, id: \.self) { index in
                            Label(outages[index].description, systemImage: "exclamationmark.triangle")
                                .font(.subheadline).foregroundStyle(.orange)
                        }
                    case .failure: caption("Lift status unavailable")
                    case nil: caption("Checking lift outages…")
                    }
                    Link("BrokenLifts · VBB and Sozialhelden", destination: URL(string: "https://brokenlifts.org/")!)
                        .font(.caption)
                }.task(id: stop.id) {
                    liftResult = nil
                    do { liftResult = .success(try await feed.liftStatus.outages(stationID: stop.id)) }
                    catch { if !Task.isCancelled { liftResult = .failure(error) } }
                }
            }
        }
        if let cached = feed.cachedDeparturesAt {
            Label { Text("Last updated at ") + Text(cached, style: .time) } icon: { Image(systemName: "wifi.slash") }
                .font(.caption).foregroundStyle(.orange)
        }
        if let stop = feed.selectedStop, let lines = stop.mappedLines {
            if !lines.isEmpty {
                Text(stop.frequencyBoard ? "Today's service · local time" : (stop.isAirport ? "Airport code" : "Mapped lines")).bold()
                Text(lines)
            }
            caption(stop.frequencyBoard ? "Service windows and intervals are estimates. Exact departures and live positions are unavailable." : "Mapped location only. Departure times and live positions are unavailable.")
            Button { showArea(stop.coordinate) } label: { Label("Show on map",systemImage:"map").row() }
            if stop.id.hasPrefix("osm:MT:") {
                Link("Malta Public Transport timetables",destination:URL(string:"https://www.publictransport.com.mt/routes-timetables-view-all-routes/")!)
            } else if stop.id.hasPrefix("osm:SM:") {
                Link("AASS bus timetables",destination:URL(string:"https://www.aass.sm/site/home/trasporti/servizio-autobus/servizio-autobus-di-linea-e-scolastico/orari.html")!)
            } else if stop.id.hasPrefix("osm:KZ:") {
                Link("Astana CTS route information",destination:URL(string:"https://cts.gov.kz/ru/")!)
            }
            sourceLink(stop)
        } else if feed.isLoadingDepartures { ProgressView() }
        else if feed.departures.isEmpty { Text("No departures in the next hour.") }
        if feed.selectedStop?.mappedLines == nil, !feed.departures.isEmpty { Text("Upcoming departures").font(.headline) }
        ForEach(feed.selectedStop?.mappedLines == nil ? feed.departures : []) { d in
            let content = VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Ticket(line:d.line)
                    VStack(alignment:.leading) {
                        Text(d.direction).bold()
                        if d.platformChanged, let track = d.platform, let planned = d.plannedPlatform {
                            Text("Platform changed from \(planned) to \(track)").font(.caption).foregroundStyle(.orange)
                        } else if let track = d.platform ?? d.plannedPlatform {
                            caption("Platform " + track)
                        }
                    }
                    Spacer()
                    VStack(alignment:.trailing) {
                        if let date = d.isCancelled ? (d.plannedWhen ?? d.when) : (d.when ?? d.plannedWhen) {
                            Text(date,style:.time).font(.headline.monospacedDigit()).strikethrough(d.isCancelled)
                            if !d.isCancelled {
                                TimelineView(.periodic(from: .now, by: 15)) { context in
                                    let minutes = Int(ceil(date.timeIntervalSince(context.date) / 60))
                                    Text(minutes < 0 ? "Departed" : minutes == 0 ? "Due" : "\(minutes) min")
                                        .font(.caption.bold().monospacedDigit()).foregroundStyle(Color.lime)
                                }
                                if !d.isLive { caption("Scheduled") }
                            }
                        }
                        if d.isCancelled {
                            Label("Cancelled", systemImage: "xmark.circle").font(.caption.bold()).foregroundStyle(.orange)
                        } else {
                            Timing(seconds:d.delay)
                        }
                    }
                }
                ServiceNotes(info: d.service, showOccupancy: !d.isCancelled)
            }.row()
            if d.isCancelled { content }
            else { Button { feed.openVehicle(id:d.tripID) } label: { content } }
        }
    }
}

extension View {
    func row(selected: Bool = false) -> some View {
        multilineTextAlignment(.leading).padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .surfaceCard(selected: selected).contentShape(Rectangle())
    }
}

struct ServiceNotes: View {
    let info: ServiceInformation
    var showOccupancy = true

    var body: some View {
        if showOccupancy, let occupancy = info.occupancy {
            Label(occupancy.label, systemImage: "person.2")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(info.notices, id: \.self) { notice in
            Label(notice, systemImage: "info.circle").font(.caption)
        }
    }
}
