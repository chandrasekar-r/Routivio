import SwiftUI
import MapKit

@MainActor
final class Lens: ObservableObject {
    weak var map: MKMapView?
    var zoomWhileFollowing: ((Double) -> Bool)?
    func go(_ point: CLLocationCoordinate2D, range: Double = 1250) {
        map?.setCamera(MKMapCamera(lookingAtCenter: point, fromDistance: range,
                                   pitch: map?.isPitchEnabled == false ? 0 : 48, heading: 0),
                       animated: !UIAccessibility.isReduceMotionEnabled)
    }
    func zoom(_ factor: Double) {
        if zoomWhileFollowing?(factor) == true { return }
        guard let map else { return }
        let camera = map.camera.copy() as! MKMapCamera
        camera.centerCoordinateDistance = min(150000, max(120, camera.centerCoordinateDistance * factor))
        map.setCamera(camera, animated: !UIAccessibility.isReduceMotionEnabled)
    }
    /// Cinematic move to a place: glide, tilt into 3D and keep the rider's heading.
    func fly(_ point: CLLocationCoordinate2D, range: Double = 900, pitch: CGFloat = 58) {
        guard let map else { return }
        let camera = MKMapCamera(lookingAtCenter: point, fromDistance: range,
                                 pitch: map.isPitchEnabled ? pitch : 0, heading: map.camera.heading)
        guard !UIAccessibility.isReduceMotionEnabled else { map.setCamera(camera, animated: false); return }
        UIView.animate(withDuration: 1.25, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            map.camera = camera
        }
    }
    /// Frames a whole selected line (its live vehicles and loaded route geometry).
    func frame(_ rect: MKMapRect) {
        map?.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 110, left: 44, bottom: 200, right: 44),
                               animated: !UIAccessibility.isReduceMotionEnabled)
    }
    func fit(_ route: RouteSuggestion) {
        let rect = (route.coordinates + [route.origin, route.destination]).reduce(MKMapRect.null) {
            $0.union(MKMapRect(origin: MKMapPoint($1.clCoordinate), size: MKMapSize(width: 1, height: 1)))
        }
        map?.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 102,left: 40,bottom: 190,right: 40),
                               animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

struct Atlas: View {
    @StateObject private var feed = AppViewModel()
    @StateObject private var plan = RoutingViewModel()
    @StateObject private var gps = LocationManager()
    @StateObject private var lens = Lens()
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var height
    @AppStorage("animateVehiclesWithReducedMotion") private var animateWithReducedMotion = false
    @State private var showWeather = false
    @State private var surfaceReady = false
    @State private var modes = false
    @State private var firstFix = true
    var body: some View {
        ZStack {
            Color.night.ignoresSafeArea()
            if surfaceReady {
                GeometryReader { layout in
                    if layout.size.width > 0 && layout.size.height > 0 {
                        CitySurface(feed: feed, plan: plan, lens: lens, reduced: reduced,
                                    reduceVehicles: reduced && !animateWithReducedMotion,
                                    start: feed.isFollowingUser ? gps.coordinate : nil,
                                    initialSize: layout.size)
                    }
                }.ignoresSafeArea()
            }
            VStack(spacing: 8) {
                header
                if feed.europeanMap {
                    HStack {
                        Link("Transitous sources", destination: URL(string:"https://transitous.org/sources/")!)
                        Text("·")
                        Link("© OpenStreetMap contributors", destination: URL(string:"https://www.openstreetmap.org/copyright")!)
                    }.font(.caption2).tint(.white).padding(7).panel(12)
                }
                if let text = gps.errorMessage {
                    Button { gps.openSettings() } label: { Label(text, systemImage: "location.slash").font(.caption).padding(10).panel(14) }
                }
                if let text = feed.errorMessage {
                    Button { Task { await feed.refreshAll() } } label: {
                        Label(text + "  Retry", systemImage: "arrow.clockwise").font(.caption).padding(10).panel(14)
                    }
                }
                Spacer(minLength: 0)
                controls
                if height != .compact { recovery }
                dock
            }
            .padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: 620)
        }
        .onOpenURL { url in
            guard url.scheme == "routivio", url.host == "stop",
                  let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value
            else { return }
            feed.openSavedStop(id: id)
        }
        .preferredColorScheme(.dark).tint(.lime).foregroundStyle(.white)
        .buttonStyle(Keycap())
        .sheet(item: $feed.activeSheet) { page in
            Station(page: page, feed: feed, plan: plan, gps: gps, lens: lens)
                .presentationBackground { SheetGlass() }.presentationCornerRadius(30)
                .presentationDetents(sheetDetents(page)).presentationDragIndicator(.visible)
                .preferredColorScheme(.dark).tint(.lime).buttonStyle(Keycap())
        }
        .sheet(isPresented: $modes) {
            modePicker
                .presentationBackground { SheetGlass() }.presentationCornerRadius(30)
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                .preferredColorScheme(.dark).tint(.lime).buttonStyle(Keycap())
        }
        .task {
            // Present the controls before constructing the Metal-backed map.
            await Task.yield()
            #if DEBUG
            if LocationManager.previewCity && ProcessInfo.processInfo.arguments.contains("-FollowFlatCheck") {
                feed.mapAppearance = .flat
            }
            #endif
            #if DEBUG
            if let screen = DesignSmoke.screen {
                feed.seedDesignSmoke(screen)
                plan.seedDesignSmoke(screen)
                modes = screen == "modes"
            }
            #endif
            surfaceReady = true
        }
        #if DEBUG
        .task(id: phase) {
            if !LocationManager.previewCity {
                if phase == .active && !LocationManager.previewCity {
                    // Verify centering without recording coordinates or place names.
                    for _ in 0..<12 {
                        do { try await Task.sleep(for:.seconds(1)) } catch { return }
                        if let fix = gps.coordinate, let map = lens.map, feed.isFollowingUser,
                           map.bounds.insetBy(dx:map.bounds.width*0.2,dy:map.bounds.height*0.2)
                            .contains(map.convert(fix,toPointTo:map)) {
                            print("GPS location verified in central map area")
                            return
                        }
                    }
                    print("GPS centering unconfirmed",gps.isTracking, gps.coordinate != nil, feed.isFollowingUser)
                }
                return
            }
        }
        .task(id: phase) {
            guard LocationManager.measureBuses || ProcessInfo.processInfo.arguments.contains("-FollowZoomSweep")
                    || ProcessInfo.processInfo.arguments.contains("-FollowFlatCheck") else { return }
            print("TransitScene", phase, CACurrentMediaTime())
            guard phase == .active else { return }
            // Keep only the short foreground test from triggering auto-lock.
            let prior = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = prior }
            try? await Task.sleep(for:.seconds(100))
        }
        #endif
        .onChange(of: phase, initial: true) {
            if DesignSmoke.screen != nil { return }
            if phase == .active {
                if firstFix { feed.isFollowingUser = true }
                feed.start(location: gps)
                if feed.isFollowingUser, let fix = gps.coordinate { feed.loadGPSStops(at: fix) }
            } else if phase == .background { feed.stop() }
        }
        .task(id: surfaceReady) {
            guard surfaceReady else { return }
            // A first fix can arrive before MapKit has applied its layout margins.
            // Reconcile once after layout, unless the rider already moved the map.
            for _ in 0..<12 {
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
                guard firstFix || feed.isFollowingUser else { return }
                guard feed.isFollowingUser, let fix = gps.coordinate,
                      let map = lens.map, map.window != nil, !map.bounds.isEmpty else { continue }
                if !map.bounds.insetBy(dx:map.bounds.width*0.2,dy:map.bounds.height*0.2)
                    .contains(map.convert(fix,toPointTo:map)) {
                    map.setCamera(MKMapCamera(lookingAtCenter:fix,fromDistance:LocationManager.initialRange,
                                              pitch:map.isPitchEnabled ? 48 : 0,heading:0), animated:false)
                }
                break
            }
        }
        .onReceive(gps.$coordinate) { fix in
            guard let fix, feed.isFollowingUser else { return }
            feed.loadGPSStops(at: fix)
            if firstFix {
                firstFix = false
                if let map = lens.map {
                    map.setCamera(MKMapCamera(lookingAtCenter:fix, fromDistance:LocationManager.initialRange,
                                              pitch:feed.mapAppearance == .flat ? 0 : 48, heading:0), animated:false)
                }
            } else {
                lens.go(fix, range: LocationManager.initialRange)
            }
        }
        .onChange(of: feed.showsNearbyStops) {
            if feed.isFollowingUser, let fix = gps.coordinate { feed.loadGPSStops(at: fix) }
        }
        .onChange(of: feed.focusCoordinate) {
            if let point = feed.focusCoordinate {
                releaseCamera()
                lens.go(point.clCoordinate, range: feed.selectedVehicleID == nil ? 3700 : 1250)
                feed.focusCoordinate = nil
            }
        }
        .onChange(of: feed.selectedLineID) {
            // Line isolation: frame every live vehicle of the line and its loaded route.
            guard let id = feed.selectedLineID,
                  let rect = LineFocus.rect(LineFocus.coordinates(line: id, vehicles: feed.displayedVehicles)) else { return }
            releaseCamera()
            lens.frame(rect)
        }
        .onChange(of: feed.selectedStopID) {
            if DesignSmoke.screen != nil { return }
            guard let stop = feed.selectedStop, stop.coordinate.validTransitPoint else { return }
            releaseCamera()
            lens.fly(stop.coordinate.clCoordinate)
        }
        .onChange(of: plan.activeRoute) {
            if DesignSmoke.screen != nil { return }
            feed.filterToRoute(plan.activeRoute)
            if let path = plan.activeRoute { releaseCamera(); lens.fit(path) }
        }
    }

    private func sheetDetents(_ page: AppSheet) -> Set<PresentationDetent> {
        switch page {
        case .search, .originSearch, .routes, .routeDetails, .lines, .stop: return [.large]
        default: return [.medium, .large]
        }
    }

    private func releaseCamera() {
        firstFix = false
        feed.followedVehicleID = nil
        feed.isFollowingUser = false
    }

    private var radarStatus: some View {
        HStack(spacing: 4) {
            Circle().fill(feed.feedState == .live ? Color.lime : .orange).frame(width: 6, height: 6)
            Text(feed.radarLabel)
        }
    }

    private var vehicleCount: some View {
        Text("\(feed.displayedVehicles.count) vehicles")
            .bold()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { Task { await feed.refreshAll() } } label: {
                HStack(spacing: 10) {
                    RoutivioMark(size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feed.mapCity).font(.headline.weight(.black)).tracking(-0.5)
                            .lineLimit(1).minimumScaleFactor(0.75).truncationMode(.tail)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 4) {
                                radarStatus
                                vehicleCount
                                if !feed.europeanMap, let time = feed.lastUpdated {
                                    Text(time, style: .time).foregroundStyle(.secondary)
                                }
                            }.fixedSize(horizontal: true, vertical: false)
                            HStack(spacing: 4) {
                                radarStatus
                                vehicleCount
                            }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 2) {
                                radarStatus
                                vehicleCount.fixedSize(horizontal: true, vertical: false)
                            }
                        }.font(.caption2.monospacedDigit())
                    }
                }.padding(.horizontal,14).frame(minHeight: 60).panel(20)
            }.accessibilityHint("Refresh live positions")
            Spacer(minLength: 0)
            if let w = feed.weather {
                Button { showWeather = true } label: {
                    Label("\(Int(w.temperature.rounded()))°C", systemImage: w.symbol)
                        .font(.subheadline.bold()).padding(.horizontal,10).frame(height:44).panel()
                }
                .accessibilityLabel("\(w.summary), \(Int(w.temperature.rounded())) degrees Celsius")
                .popover(isPresented:$showWeather) {
                    VStack(alignment:.leading, spacing:8) {
                        Text("Weather at map center").font(.headline)
                        Text("\(w.temperature, specifier: "%.1f") °C · \(w.summary)")
                        Text("Feels like \(w.apparentTemperature, specifier: "%.1f") °C")
                        if let time = w.observedAt {
                            Text("Open-Meteo · \(time, style:.time)").font(.caption)
                        }
                    }.padding().presentationCompactAdaptation(.popover)
                }
            }
            Menu {
                Picker("Map", selection: $feed.mapAppearance) {
                    ForEach(MapAppearance.allCases) { Label($0.title,systemImage: $0.symbol).tag($0) }
                }
                if reduced {
                    Toggle("Animate vehicles", isOn: $animateWithReducedMotion)
                }
                Toggle("Road paths", isOn: $feed.showsMovementPaths)
                Toggle("Nearby stops", isOn: $feed.showsNearbyStops)
                Button("Berlin overview") { releaseCamera(); lens.go(.linkedBerlinView,range: 4846) }
                Button("About & privacy") { feed.activeSheet = .about }
            } label: { glyph("square.3.layers.3d").panel() }.accessibilityLabel("Map settings")
        }
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 18, weight: .semibold))
            .frame(width: 46,height: 46).contentShape(Rectangle())
    }

    private var controls: some View {
        HStack(alignment: .bottom) {
            if let id = feed.selectedLineID {
                Button { feed.selectLine(nil) } label: {
                    Label(feed.activeLines.first(where: { $0.id == id })?.displayName ?? "Clear line",systemImage:"xmark.circle.fill")
                        .padding(12).panel()
                }
            }
            Spacer()
            if height != .compact {
                VStack(spacing: 0) {
                    Button { lens.zoom(0.55) } label: { glyph("plus") }.accessibilityLabel("Zoom in")
                    Divider().frame(width: 22)
                    Button { lens.zoom(1.8) } label: { glyph("minus") }.accessibilityLabel("Zoom out")
                }.panel()
            }
            Button {
                releaseCamera()
                gps.start()
                feed.isFollowingUser = true
                if let fix = gps.coordinate {
                    lens.go(fix, range: LocationManager.initialRange)
                    feed.loadGPSStops(at: fix)
                }
            } label: {
                glyph(feed.isFollowingUser ? "location.fill" : "location")
                    .foregroundStyle(feed.isFollowingUser ? Color.lime : .white).panel()
            }.accessibilityLabel("My location")
        }
    }


    private var dock: some View {
        VStack(spacing: 10) {
            if let vehicle = feed.selectedVehicle, feed.followedVehicleID != nil {
                HStack {
                    Ticket(line: vehicle.line)
                    VStack(alignment: .leading) {
                        Label("Following", systemImage: "location.north.circle.fill").font(.caption.bold()).foregroundStyle(Color.lime)
                        Text(vehicle.direction).font(.headline).lineLimit(1)
                        Text(feed.followIsLastKnown ? "Last known position" :
                             feed.followedRailLevel == .tunnel ? "Underground" :
                             vehicle.nextStop.map { "Next · " + $0.name } ?? "Following vehicle")
                            .font(.caption).foregroundStyle(Color.muted)
                        Timing(seconds: vehicle.delay)
                    }
                    Spacer()
                    Button {
                        feed.streetFollowCamera.toggle()
                    } label: {
                        Image(systemName: feed.streetFollowCamera ? "video.fill" : "video")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .foregroundStyle(feed.streetFollowCamera ? Color.lime : .white)
                    .disabled(feed.followedRailLevel == .tunnel)
                    .accessibilityLabel(feed.followedRailLevel == .tunnel ? "Street camera available above ground" :
                                        feed.streetFollowCamera ? "Switch to centered camera" : "Switch to street camera")
                    Button("End") { feed.followedVehicleID = nil }.font(.subheadline.bold()).foregroundStyle(Color.lime).frame(minWidth: 44, minHeight: 44).surfaceCard(radius: 12)
                }.padding(8)
            } else {
                if let path = plan.activeRoute {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        if let ride = path.incomingRide(at: context.date, vehicles: feed.mapVehicles) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ride.leg.line?.displayName ?? ride.leg.title).font(.subheadline.bold())
                                    Text("Board at \(ride.leg.originName) · Est. \(ride.boarding.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption).lineLimit(1)
                                }
                                Spacer()
                                if let vehicle = ride.vehicle {
                                    Button {
                                        releaseCamera()
                                        feed.selectedVehicleID = vehicle.id
                                        lens.go(vehicle.coordinate.clCoordinate, range: 950)
                                    } label: {
                                        Label("Locate", systemImage: "location.fill")
                                    }
                                    .accessibilityLabel("Show incoming vehicle location")
                                } else {
                                    Text("Location unavailable").font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(12).surfaceCard(selected: true, radius: 16)
                        }
                    }
                    HStack {
                        Button { feed.activeSheet = .routeDetails } label: {
                            VStack(alignment:.leading) {
                                Text(plan.selectedPlace?.name ?? path.title).bold().lineLimit(1)
                                Text(path.summary).font(.caption)
                            }.frame(maxWidth:.infinity, alignment:.leading)
                        }
                        Button { plan.clearRoute() } label: { glyph("xmark.circle.fill") }.accessibilityLabel("Clear route")
                    }.padding(.leading,10)
                } else {
                    Button { feed.activeSheet = .search } label: {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text("Where to?").font(.title3.bold())
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.headline)
                        }.padding(.horizontal,18).primaryAction()
                    }
                }
                HStack {
                    tab("Nearby","mappin.and.ellipse") { feed.activeSheet = .nearby }
                    tab("Lines","point.3.connected.trianglepath.dotted") { feed.activeSheet = .lines }
                    tab("Modes","slider.horizontal.3") { modes = true }
                }
            }
        }.padding(10).panel(26)
    }


    @ViewBuilder private var recovery: some View {
        if plan.activeRoute == nil, feed.followedVehicleID == nil, feed.displayedVehicles.isEmpty,
           (feed.radarLabel == "Zoom in for transit" || feed.feedState == .live) {
            VStack(alignment: .leading, spacing: 10) {
                Label(feed.radarLabel == "Zoom in for transit" ? "Zoom in to see vehicles" : "No vehicles in this view",
                      systemImage: "map").font(.subheadline.bold())
                Text("Try a closer view, another area or different transport modes.")
                    .font(.caption).foregroundStyle(Color.muted)
                HStack {
                    Button { lens.zoom(0.35) } label: { Label("Zoom in", systemImage: "plus.magnifyingglass").secondaryAction() }
                    Button { modes = true } label: { Label("Modes", systemImage: "slider.horizontal.3").secondaryAction() }
                }
            }.padding(12).panel(20)
        }
    }

    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Transport modes").font(.title.bold()).tracking(-0.7)
                Spacer()
                Button { modes = false } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).background(Color.deck, in: Circle())
                }.accessibilityLabel("Close")
            }
            Text("Choose which vehicles appear on the map.").font(.subheadline).foregroundStyle(Color.muted)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                    ForEach(TransitProduct.allCases.filter { $0 != .unknown }) { item in
                        let on = feed.enabledProducts.contains(item)
                        Button { feed.toggleProduct(item) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.symbol).foregroundStyle(on ? Color.lime : Color.muted)
                                Text(item.title).font(.subheadline.bold())
                                Spacer(minLength: 0)
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? Color.lime : Color.muted)
                            }.padding(12).frame(minHeight: 56).surfaceCard(selected: on, radius: 14)
                        }.accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            Button { modes = false } label: { Text("Done").primaryAction() }
        }.padding(20).foregroundStyle(.white)
    }

    private func tab(_ name: String,_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold)).foregroundStyle(Color.lime)
                Text(name).font(.caption.bold())
            }.frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
        }
    }
}


enum DesignSmoke {
    static var screen: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-DesignSmoke"), args.indices.contains(index + 1) {
            return args[index + 1]
        }
        #endif
        return nil
    }
}
