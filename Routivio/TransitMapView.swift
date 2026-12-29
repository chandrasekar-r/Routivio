import MapKit
import RoutivioVehicles
import SwiftUI

struct CitySurface: UIViewRepresentable {
    @ObservedObject var feed: AppViewModel
    @ObservedObject var plan: RoutingViewModel
    let lens: Lens
    let reduced: Bool
    let reduceVehicles: Bool
    let start: CLLocationCoordinate2D?
    let initialSize: CGSize

    func makeCoordinator() -> Director { Director(feed) }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame:CGRect(origin:.zero,size:initialSize))
        map.showsUserLocation = !LocationManager.previewCity
        map.showsCompass = false
        map.showsScale = true
        map.layoutMargins = Director.browsingMargins
        map.isRotateEnabled = true
        map.setCamera(MKMapCamera(lookingAtCenter:start ?? .linkedBerlinView,fromDistance:start == nil ? 4200 : LocationManager.initialRange,pitch:feed.mapAppearance == .flat ? 0 : 48,heading:0),animated:false)
        lens.map = map
        let director = context.coordinator
        lens.zoomWhileFollowing = { [weak director] factor in
            director?.zoomFollowing(by: factor) ?? false
        }
        context.coordinator.mount(map)
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.sync(plan:plan, reduced:reduced, reduceVehicles:reduceVehicles)
    }
    static func dismantleUIView(_ view: MKMapView, coordinator: Director) {
        coordinator.clock?.invalidate()
        coordinator.vehicleScene?.shutdown()
        view.delegate = nil
    }
}

private final class Pin: MKPointAnnotation {
    var stop: NearbyStop?
    var boardingPoint = false
}

/// Floating line tags above a selected station, built from its real departures.
private final class StationTag: MKPointAnnotation {
    var lines: [TransitLine] = []
}

private final class StationTagView: MKAnnotationView {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let rows = UIStackView()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        zPriority = .max
        collisionMode = .rectangle
        blur.layer.cornerRadius = 12
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderWidth = 1
        blur.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        rows.axis = .vertical
        rows.spacing = 4
        rows.alignment = .center
        addSubview(blur)
        blur.contentView.addSubview(rows)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ lines: [TransitLine]) {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for start in stride(from: 0, to: lines.count, by: 4) {
            let row = UIStackView(arrangedSubviews: lines[start..<min(lines.count, start + 4)].map(Self.pill))
            row.axis = .horizontal
            row.spacing = 4
            rows.addArrangedSubview(row)
        }
        let size = rows.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        rows.frame = CGRect(x: 6, y: 6, width: size.width, height: size.height)
        blur.frame = CGRect(x: 0, y: 0, width: size.width + 12, height: size.height + 12)
        frame.size = blur.frame.size
        // Float above the station marker's pin head.
        centerOffset = CGPoint(x: 0, y: -(blur.frame.height / 2 + 52))
        accessibilityLabel = "Lines " + lines.map(\.displayName).joined(separator: ", ")
    }

    private static func pill(_ line: TransitLine) -> UIView {
        let label = UILabel()
        label.text = line.displayName
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .heavy)
        label.textColor = .white
        label.textAlignment = .center
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        line.paint.getRed(&r, green: &g, blue: &b, alpha: &a)
        // Same darkening as the SwiftUI Ticket so white text stays legible.
        label.backgroundColor = UIColor(red: r * 0.72, green: g * 0.72, blue: b * 0.72, alpha: 1)
        label.layer.cornerRadius = 7
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        let width = max(30, (line.displayName as NSString).size(withAttributes: [.font: label.font!]).width + 12)
        label.widthAnchor.constraint(equalToConstant: ceil(width)).isActive = true
        label.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return label
    }
}

@MainActor
final class Director: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
    static let browsingMargins = UIEdgeInsets(top:80,left:14,bottom:212,right:14)

    func setFollowMargins(_ following: Bool, on map: MKMapView) {
        // MapKit centers its camera inside the layout margins. In Follow, that
        // center must coincide with the fixed vehicle anchor in the view.
        map.insetsLayoutMarginsFromSafeArea = !following
        map.layoutMargins = following ? UIEdgeInsets(top:100,left:14,bottom:100,right:14) : Self.browsingMargins
    }
    let feed: AppViewModel
    weak var map: MKMapView?
    var vehicleScene: VehicleScene?
    private var metalWasPresented = false
    private var streetBlend = 0.0
    private var streetBaseRange = 560.0
    private var appliedStreetRange: Double?
    private var followZoomTarget: Double?
    #if DEBUG
    private var didStartFollowPreview = false
    private var previewOfferedAt: Double?
    private var previewStartedAt: Double?
    private var previewWindowAt = 0.0
    private var previewZoomPhase = 0
    private var previewPoint: MKMapPoint?
    private var previewHeading: Double?
    private var previewLastFrame = 0.0
    private var previewIntervals: [Double] = []
    private var previewDistance = 0.0
    private var previewTurn = 0.0
    private var previewPeakTurn = 0.0
    private var previewMetalFrames = 0
    private let runsZoomSweep = ProcessInfo.processInfo.arguments.contains("-FollowZoomSweep")
    private let checksFlatFollow = LocationManager.previewCity && ProcessInfo.processInfo.arguments.contains("-FollowFlatCheck")
    #endif
    var clock: CADisplayLink?
    var motors: [String:Motor] = [:]
    var drawOrder: [String] = []
    var labelPriority: String?
    var reduced = false
    var reduceVehicles = false
    var focus: String?
    var style: MapAppearance?
    var currentRoute: RouteSuggestion?
    private var currentPaths: [String: VehiclePath] = [:]
    private enum OverlayGroup: Hashable { case vehicle(String), trip, route }
    private var overlayGroups: [OverlayGroup: [MKPolyline]] = [:]
    private var stopPins: [NearbyStop: [Pin]] = [:]
    private var endpointPins: [Pin] = []
    var trip: TripDetails?
    var stops: [NearbyStop] = []
    var destination: PlaceResult?
    var dirty = true
    var lastFrame = 0.0
    private var wasAnimating = false
    var lastBounds = 0.0
    var previous: [Vehicle] = []
    var fittingUntil = 0.0
    var lineStyles: [ObjectIdentifier:(UIColor,CGFloat,Bool)] = [:]
    /// Line isolation: the selected line's paths glow above a dimmed base map.
    private var isolatedLine: String?
    private var dimOverlay: MKPolygon?
    private var stationTag: StationTag?
    private var stationTagKey: String?

    init(_ feed: AppViewModel) { self.feed = feed }
    func mount(_ map: MKMapView) {
        self.map = map
        map.delegate = self
        let vehicles = VehicleScene(frame: map.bounds, displayScale: map.traitCollection.displayScale)
        vehicles.onFirstPresentation = { [weak self] in self?.wake() }
        vehicleScene = vehicles
        map.addSubview(vehicles)
        let link = CADisplayLink(target:self, selector:#selector(render))
        link.preferredFrameRateRange = CAFrameRateRange(minimum:30,maximum:120,preferred:60)
        link.add(to:.main,forMode:.common)
        clock = link
        let drag = UIPanGestureRecognizer(target:self,action:#selector(touched(_:)))
        drag.maximumNumberOfTouches = 1
        drag.delegate = self
        drag.cancelsTouchesInView = false
        map.addGestureRecognizer(drag)
        let compass = MKCompassButton(mapView:map)
        compass.compassVisibility = .adaptive
        map.addSubview(compass)
        compass.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([compass.trailingAnchor.constraint(equalTo:map.trailingAnchor,constant:-18),
                                     compass.topAnchor.constraint(equalTo:map.safeAreaLayoutGuide.topAnchor,constant:80)])
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    @objc private func touched(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began {
            feed.followedVehicleID = nil
            feed.isFollowingUser = false
        }
    }

    func sync(plan:RoutingViewModel, reduced:Bool, reduceVehicles:Bool) {
        guard let map else { return }
        #if DEBUG
        let syncStart = CACurrentMediaTime()
        defer {
            let time = (CACurrentMediaTime() - syncStart) * 1000
            if runsZoomSweep && time >= 12 { NSLog("FollowCheckSync %.2fms vehicles %d", time, motors.count) }
        }
        #endif
        self.reduced = reduced
        self.reduceVehicles = reduceVehicles
        let following = feed.followedVehicleID != nil
        let appearance = following && feed.mapAppearance == .flat ? .realistic : feed.mapAppearance
        if style != appearance {
            style = appearance
            map.isPitchEnabled = style != .flat
            if style == .satellite {
                map.preferredConfiguration = MKHybridMapConfiguration(elevationStyle:.realistic)
            } else {
                let config = MKStandardMapConfiguration(elevationStyle:style == .flat ? .flat : .realistic,emphasisStyle:.muted)
                config.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = config
            }
            let pitch: CGFloat = style == .flat ? 0 : 48
            if !following, abs(map.camera.pitch - pitch) > 0.5, let cam = map.camera.copy() as? MKMapCamera {
                cam.pitch = pitch
                map.setCamera(cam,animated:false)
            }
        }
        let now = CACurrentMediaTime()
        let visible = feed.displayedVehicles
        let incoming = plan.activeRoute?.incomingRide(at: .now, vehicles: visible)?.vehicle?.id
        let priority = feed.selectedVehicleID ?? incoming
        if visible != previous || labelPriority != priority {
            labelPriority = priority
            previous = visible
            let ids = Set(visible.map(\.id))
            drawOrder = ids.sorted()
            if let id = labelPriority, let index = drawOrder.firstIndex(of:id) {
                drawOrder.swapAt(0,index)
            }
            for id in motors.keys.filter({ !ids.contains($0) }) {
                motors.removeValue(forKey:id)?.removeFromSuperview()
            }
            for item in visible {
                if let motor = motors[item.id] {
                    motor.receive(item,now:now,reduce:reduceVehicles)
                } else {
                    let motor = Motor(item,now:now)
                    if !reduceVehicles { motor.schedule(item,now:now) }
                    let id = item.id
                    motor.addAction(UIAction { [weak self] _ in
                        self?.feed.followedVehicleID = nil
                        self?.feed.openVehicle(id:id)
                    },for:.touchUpInside)
                    motors[id] = motor
                    map.addSubview(motor)
                }
            }
        }
        if focus != feed.followedVehicleID {
            focus = feed.followedVehicleID
            setFollowMargins(focus != nil, on:map)
            streetBlend = 0
            appliedStreetRange = nil
            followZoomTarget = nil
            if let id = focus, let motor = motors[id] {
                fittingUntil = now
                let camera = MKMapCamera(lookingAtCenter:motor.location.coordinate,fromDistance:followRange,
                                         pitch:map.isPitchEnabled ? 59 : 0,heading:motor.heading*180 / .pi)
                map.setCamera(camera,animated:false)
                #if DEBUG
                if checksFlatFollow {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak map] in
                        guard let self, let map, self.focus == id else { return }
                        NSLog("FollowFlatCheck inside style %@ pitch %.0f range %.0f",
                              self.style?.rawValue ?? "unset", map.camera.pitch, map.camera.centerCoordinateDistance)
                        self.feed.followedVehicleID = nil
                    }
                }
                #endif
            } else {
                #if DEBUG
                if checksFlatFollow {
                    NSLog("FollowFlatCheck after style %@ pitch %.0f", style?.rawValue ?? "unset", map.camera.pitch)
                }
                #endif
            }
        }
        #if DEBUG
        if !didStartFollowPreview, LocationManager.previewCity,
           let flag = ProcessInfo.processInfo.arguments.firstIndex(of: "-FollowVehiclePreview") {
            let args = ProcessInfo.processInfo.arguments
            let candidates = args.indices.contains(flag + 1) ? visible.filter {
                $0.line.product.rawValue == args[flag + 1] || $0.line.name == args[flag + 1]
            } : []
            if !candidates.isEmpty && previewOfferedAt == nil { previewOfferedAt = now }
            let readiness = previewOfferedAt.map { now-$0 >= 9 } ?? false
            let routed = candidates.first { $0.movementPath.count > 2 &&
                (!runsZoomSweep || motors[$0.id]?.drive != nil) }
            if let candidate = routed ?? (readiness || !runsZoomSweep ? candidates.first : nil) {
                if checksFlatFollow {
                    NSLog("FollowFlatCheck before style %@ pitch %.0f", style?.rawValue ?? "unset", map.camera.pitch)
                }
                didStartFollowPreview = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.feed.selectedVehicleID = candidate.id
                    self.feed.streetFollowCamera = args.contains("-StreetCameraPreview")
                    self.feed.startFollowing(candidate, exit: nil)
                    NSLog("Vehicle camera preview following %@", candidate.line.displayName)
                }
            }
        }
        #endif
        if let id = focus, motors[id] == nil {
            DispatchQueue.main.async { [weak self] in
                if self?.feed.followedVehicleID == id { self?.feed.followedVehicleID = nil }
            }
        }
        let route = plan.activeRoute
        let nextStops = route?.mapStops ?? (feed.showsNearbyStops ? feed.mapNearbyStops : [])
        if nextStops != stops {
            stops = nextStops
            let wanted = Set(nextStops)
            for stop in stopPins.keys.filter({ !wanted.contains($0) }) {
                if let pins = stopPins.removeValue(forKey: stop) { map.removeAnnotations(pins) }
            }
            for stop in nextStops where stopPins[stop] == nil {
                if route == nil, let points = stop.boardingPoints, points.count > 1 {
                    stopPins[stop] = points.map { pin(stop.name, $0, stop, boardingPoint: true) }
                } else {
                    stopPins[stop] = [pin(stop.name, stop.coordinate, stop)]
                }
            }
        }
        if destination != plan.selectedPlace || currentRoute != route {
            destination = plan.selectedPlace
            map.removeAnnotations(endpointPins)
            endpointPins = []
            if let place = destination { endpointPins.append(pin(place.name, place.coordinate, nil)) }
            if let route { endpointPins.append(pin("Start", route.origin, nil)) }
        }

        syncStationTag(on: map)
        if isolatedLine != feed.selectedLineID {
            isolatedLine = feed.selectedLineID
            // Restyle every path: glowing for the isolated line, plain otherwise.
            for id in currentPaths.keys { removeStrokes(.vehicle(id)) }
            currentPaths = [:]
            setDimmed(isolatedLine != nil, on: map)
        }
        let paths = Dictionary(feed.movementPaths.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, path) in currentPaths where paths[id] != path { removeStrokes(.vehicle(id)) }
        for (id, path) in paths where currentPaths[id] != path {
            let paint = motors[id]?.badge.layer.borderColor.map { UIColor(cgColor: $0) } ?? .systemBlue
            if isolatedLine != nil {
                strokeGlow(path.coordinates, color: paint, width: 4, group: .vehicle(id))
                strokeRail(path.coordinates, product: path.product, color: paint, width: 4, group: .vehicle(id))
            } else {
                strokeRail(path.coordinates, product: path.product, color: paint.withAlphaComponent(0.45), width: 2,
                           group: .vehicle(id))
            }
        }
        currentPaths = paths
        if trip != feed.selectedTrip {
            removeStrokes(.trip)
            trip = feed.selectedTrip
            if let trip {
                strokeGlow(trip.path, color: trip.line.paint, width: 5, group: .trip)
                strokeRail(trip.path, product: trip.line.product, color: trip.line.paint, width: 5, group: .trip)
            }
        }
        if currentRoute != route {
            removeStrokes(.route)
            currentRoute = route
            if let route {
                stroke(route.coordinates, .white.withAlphaComponent(0.85), 8)
                for leg in route.legs { stroke(leg.coordinates, leg.line?.paint ?? .systemBlue, 5, leg.kind == .walking) }
            }
        }
        wake()
    }

    private var followRange: Double {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FollowWidePreview") { return 3600 }
        if ProcessInfo.processInfo.arguments.contains("-FollowClosePreview") { return 240 }
        #endif
        return 300
    }

    func zoomFollowing(by factor: Double) -> Bool {
        guard focus != nil, let map else { return false }
        queueFollowZoom((followZoomTarget ?? map.camera.centerCoordinateDistance) * factor)
        return true
    }

    private func queueFollowZoom(_ distance: Double) {
        followZoomTarget = min(150_000, max(120, distance))
        wake()
    }

    @discardableResult
    private func pin(_ title:String,_ coordinate:Coordinate,_ stop:NearbyStop?, boardingPoint: Bool = false) -> Pin {
        let p = Pin()
        p.stop = stop
        p.boardingPoint = boardingPoint
        p.title = title
        p.coordinate = coordinate.clCoordinate
        map?.addAnnotation(p)
        return p
    }
    private func syncStationTag(on map: MKMapView) {
        let stop = feed.activeSheet == nil ? nil : feed.selectedStop
        let lines = stop.flatMap { feed.departuresStopID == $0.id ? StationLines.lines(feed.departures) : nil } ?? []
        let key = stop.map { $0.id + "|" + lines.map(\.id).joined(separator: ",") }
        guard key != stationTagKey else { return }
        stationTagKey = key
        if let old = stationTag { map.removeAnnotation(old) }
        stationTag = nil
        guard let stop, !lines.isEmpty else { return }
        let tag = StationTag()
        tag.lines = lines
        tag.coordinate = stop.coordinate.clCoordinate
        stationTag = tag
        map.addAnnotation(tag)
    }

    private func setDimmed(_ dimmed: Bool, on map: MKMapView) {
        if let dim = dimOverlay { map.removeOverlay(dim) }
        dimOverlay = nil
        guard dimmed else { return }
        let world = MKMapRect.world
        let corners = [MKMapPoint(x: world.minX, y: world.minY), MKMapPoint(x: world.maxX, y: world.minY),
                       MKMapPoint(x: world.maxX, y: world.maxY), MKMapPoint(x: world.minX, y: world.maxY)]
        let dim = MKPolygon(points: corners, count: corners.count)
        dimOverlay = dim
        // Lowest overlay of its level: every route stroke stays above the dimmed city.
        map.insertOverlay(dim, at: 0, level: .aboveLabels)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        if let tag = annotation as? StationTag {
            let reuse = "StationLineTags"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) as? StationTagView
                ?? StationTagView(annotation: tag, reuseIdentifier: reuse)
            view.annotation = tag
            view.show(tag.lines)
            return view
        }
        guard let pin = annotation as? Pin, let stop = pin.stop else { return nil }
        let reuse = "NearbyTransitStop"
        let marker = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) as? MKMarkerAnnotationView
            ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: reuse)
        marker.annotation = pin
        marker.markerTintColor = UIColor(red: 0.76, green: 0.98, blue: 0.20, alpha: 1)
        marker.glyphTintColor = UIColor(red: 0.03, green: 0.07, blue: 0.14, alpha: 1)
        marker.glyphImage = UIImage(systemName: stop.products.contains(.bus) ? "bus.fill" : "mappin")
        marker.titleVisibility = pin.boardingPoint ? .hidden : .adaptive
        marker.displayPriority = pin.boardingPoint ? .required : .defaultHigh
        marker.canShowCallout = false
        marker.accessibilityLabel = stop.name
        return marker
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        guard let pin = view.annotation as? Pin, let stop = pin.stop else { return }
        mapView.deselectAnnotation(pin,animated:false)
        feed.openStop(stop)
    }
    private func stroke(_ geometry:[Coordinate],_ color:UIColor,_ width:CGFloat,_ dotted:Bool = false) {
        guard geometry.count > 1 else { return }
        let line = MKPolyline(coordinates:geometry.map(\.clCoordinate),count:geometry.count)
        addStroke(line,color,width,dotted,group: .route)
    }

    private func strokeRail(_ geometry: [Coordinate], product: TransitProduct, color: UIColor, width: CGFloat, group: OverlayGroup) {
        let points = Street(geometry).nodes
        guard points.count > 1 else { return }
        guard product == .subway || product == .suburban || product == .regional || product == .express else {
            addStroke(MKPolyline(points: points, count: points.count), color, width, false, group: group)
            return
        }
        for (level, span) in RailLevelMap.berlin.split(points, product: product) {
            let line = MKPolyline(points: span, count: span.count)
            if level == .tunnel {
                let shadow = MKPolyline(points: span, count: span.count)
                addStroke(shadow, UIColor(red: 0.02, green: 0.12, blue: 0.18, alpha: 0.87), width + 3, false, group: group)
                addStroke(line, UIColor(red: 0.32, green: 0.83, blue: 0.93, alpha: 0.91), width, true, group: group)
            } else if level == .unknown && product == .subway {
                addStroke(line, color.withAlphaComponent(0.64), width, true, group: group)
            } else {
                addStroke(line, color, width, false, group: group)
            }
        }
    }

    /// Neon halo under a line: two wide translucent strokes in the line colour.
    private func strokeGlow(_ geometry: [Coordinate], color: UIColor, width: CGFloat, group: OverlayGroup) {
        let points = Street(geometry).nodes
        guard points.count > 1 else { return }
        for (extra, alpha) in [(CGFloat(12), CGFloat(0.12)), (CGFloat(6), CGFloat(0.26))] {
            addStroke(MKPolyline(points: points, count: points.count), color.withAlphaComponent(alpha),
                      width + extra, false, group: group)
        }
    }

    private func addStroke(_ line: MKPolyline, _ color: UIColor, _ width: CGFloat, _ dotted: Bool, group: OverlayGroup) {
        lineStyles[ObjectIdentifier(line)] = (color,width,dotted)
        overlayGroups[group, default: []].append(line)
        map?.addOverlay(line)
    }
    private func removeStrokes(_ group: OverlayGroup) {
        guard let lines = overlayGroups.removeValue(forKey: group) else { return }
        map?.removeOverlays(lines)
        for line in lines { lineStyles.removeValue(forKey: ObjectIdentifier(line)) }
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        if let dim = dimOverlay, overlay === dim {
            let renderer = MKPolygonRenderer(polygon: dim)
            renderer.fillColor = UIColor.black.withAlphaComponent(0.45)
            return renderer
        }
        guard let line = overlay as? MKPolyline, let spec = lineStyles[ObjectIdentifier(line)] else {
            return MKOverlayRenderer(overlay:overlay)
        }
        let renderer = MKPolylineRenderer(polyline:line)
        renderer.lineWidth = spec.1
        renderer.strokeColor = spec.0
        renderer.lineCap = .round
        renderer.lineJoin = .round
        if spec.2 { renderer.lineDashPattern = [3,6] }
        return renderer
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { wake() }
    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        if focus == nil { lastBounds = 0 }
        wake()
    }
    private func wake() {
        dirty = true
        clock?.isPaused = false
    }

    private func publishBounds(_ map: MKMapView, at time:Double) {
        let rect = map.bounds.inset(by:UIEdgeInsets(top:map.safeAreaInsets.top+62,left:0,
                                                    bottom:map.safeAreaInsets.bottom+(focus == nil ? 132 : 80),right:0))
        guard rect.width > 0, rect.height > 0 else { return }
        let corners = [CGPoint(x:rect.minX,y:rect.minY),CGPoint(x:rect.maxX,y:rect.minY),
                       CGPoint(x:rect.maxX,y:rect.maxY),CGPoint(x:rect.minX,y:rect.maxY)]
            .map { map.convert($0,toCoordinateFrom:map) }
        guard corners.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { return }
        lastBounds = time
        let region = map.region
        let old = feed.visibleRegion
        if old.center.latitude != region.center.latitude || old.center.longitude != region.center.longitude ||
            old.span.latitudeDelta != region.span.latitudeDelta || old.span.longitudeDelta != region.span.longitudeDelta {
            feed.visibleRegion = region
        }
        let midpoint = map.convert(CGPoint(x:rect.midX,y:rect.midY),toCoordinateFrom:map)
        feed.updateCity(at:Coordinate(midpoint))
        feed.updateViewport(RadarViewport(corners:corners.map(Coordinate.init)))
    }

    #if DEBUG && targetEnvironment(simulator)
    private var simulatedGap = false
    private var costs: [Double] = []
    private var intervals: [Double] = []
    #endif
    #if DEBUG
    private var lastCallback = 0.0
    private var callbackCount = 0
    private var maxCallback = 0.0
    private struct Sample {
        var point: MKMapPoint
        var last: Double
        var intervals = [Double]()
        var distance = 0.0
        var steps = 0
        var peakStep = 0.0
        var driving = 0
    }
    private var samples = [String:Sample]()
    private var reportAt = 0.0
    private func sampleBuses(_ time: Double) {
        if reportAt == 0 { reportAt = time + 3 }
        // Only compare consecutive visible frames of the same model.
        var seen = Set<String>()
        for bus in previous where bus.line.product == .bus {
            guard let m = motors[bus.id], !m.isHidden else { continue }
            seen.insert(bus.id)
            if var s = samples.removeValue(forKey:bus.id) {
                let d = m.location.distance(to:s.point)
                s.distance += d
                s.peakStep = max(s.peakStep,d)
                if m.drive != nil { s.driving += 1 }
                s.steps += d > 0.0001 ? 1 : 0
                s.intervals.append((time-s.last)*1000)
                s.point = m.location
                s.last = time
                samples[bus.id] = s
                if time >= reportAt {
                    let sorted = s.intervals.sorted()
                    print("TransitBus",bus.line.name,"animation",!reduceVehicles,"frames",sorted.count,"moving",s.steps,"meters",s.distance,"p95ms",sorted[sorted.count*95/100],"maxms",sorted.last!,"maxStep",s.peakStep,"driving",s.driving)
                }
            } else {
                samples[bus.id] = Sample(point:m.location,last:time)
            }
        }
        for key in samples.keys where !seen.contains(key) { samples[key] = nil }
        if time >= reportAt {
            print("TransitClock",callbackCount,"maxMs",maxCallback*1000,"time",time)
            callbackCount = 0
            maxCallback = 0
            print("TransitFleet",motors.count,"buses",samples.count,feed.radarLabel)
            samples.removeAll(keepingCapacity:true)
            reportAt = time+3
        }
    }

    private func sampleFollowPreview(_ time: Double, map: MKMapView, metal: Bool) -> Bool {
        guard runsZoomSweep, let focus, let motor = motors[focus] else { return false }
        let start = previewStartedAt ?? time
        if previewStartedAt == nil {
            previewStartedAt = start
            previewWindowAt = time
        }
        let elapsed = time-start
        if elapsed >= 36 { return false }
        let phase = elapsed >= 19 ? 2 : elapsed >= 7 ? 1 : 0
        if phase != previewZoomPhase {
            previewZoomPhase = phase
            let range = phase == 1 ? 150.0 : 650.0
            queueFollowZoom(range)
            NSLog("FollowCheckZoom %@ target %.0f", phase == 1 ? "in" : "out", range)
        }
        if previewLastFrame > 0 { previewIntervals.append((time-previewLastFrame)*1000) }
        if let previous = previewPoint { previewDistance += previous.distance(to: motor.location) }
        if let previous = previewHeading {
            let difference = motor.heading - previous
            let degrees = abs(atan2(sin(difference), cos(difference))) * 180 / .pi
            previewTurn += degrees
            previewPeakTurn = max(previewPeakTurn, degrees)
        }
        previewLastFrame = time
        previewPoint = motor.location
        previewHeading = motor.heading
        if metal { previewMetalFrames += 1 }
        if time-previewWindowAt >= 4, !previewIntervals.isEmpty {
            let sorted = previewIntervals.sorted()
            NSLog("FollowCheck phase %d distance %.1fm turn %.1fdeg peak %.2fdeg p95 %.2fms max %.2fms metal %d/%d pitch %.0f range %.0f animate %@",
                  phase, previewDistance, previewTurn, previewPeakTurn, sorted[sorted.count*95/100], sorted.last ?? 0,
                  previewMetalFrames, sorted.count, map.camera.pitch, map.camera.centerCoordinateDistance,
                  reduceVehicles ? "off" : "on")
            previewWindowAt = time
            previewIntervals.removeAll(keepingCapacity: true)
            previewDistance = 0
            previewTurn = 0
            previewPeakTurn = 0
            previewMetalFrames = 0
        }
        return true
    }
    #endif
    @objc func render(_ link: CADisplayLink) {
        guard let map, !map.bounds.isEmpty else { return }
        let time = link.targetTimestamp
        #if DEBUG
        if LocationManager.measureBuses {
            let actual = CACurrentMediaTime()
            if lastCallback > 0 {
                let elapsed = actual-lastCallback
                if elapsed > 0.08 {
                    print("TransitGap",elapsed,"animating",wasAnimating,"active",UIApplication.shared.applicationState == .active,"time",actual)
                }
                if wasAnimating {
                    maxCallback = max(maxCallback,elapsed)
                    callbackCount += 1
                }
            }
            lastCallback = actual
        }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if !simulatedGap && wasAnimating && motors.values.contains(where: { $0.drive != nil }) &&
            ProcessInfo.processInfo.arguments.contains("-SimulateDisplayGap") {
            simulatedGap = true
            fittingUntil = time+3.419
            print("InjectDisplayGap",time)
        }
        if simulatedGap && time < fittingUntil { return }
        let start = CACurrentMediaTime()
        if time-lastFrame < 0.25 { intervals.append(time-lastFrame) }
        defer {
            costs.append((CACurrentMediaTime()-start)*1000)
            if costs.count == 240 {
                let avg = intervals.reduce(0,+)/Double(max(1,intervals.count))
                NSLog("Fleet sample: %d models, p95 %.2f ms CPU, %.1f Hz callback", motors.count,costs.sorted()[227],1/max(0.001,avg))
                costs.removeAll(keepingCapacity:true)
                intervals.removeAll(keepingCapacity:true)
            }
        }
        #endif
        let elapsed = time-lastFrame
        let interrupted = wasAnimating && elapsed > 0.1 && !reduceVehicles
        let dt = min(0.05,max(0,elapsed))
        lastFrame = time
        let redraw = dirty
        dirty = false
        var moving = false
        for motor in motors.values where motor.drive != nil || motor.orienting != nil {
            if interrupted { motor.recover(after:elapsed, at:time) }
            motor.advance(reduceVehicles ? .greatestFiniteMagnitude : time)
            moving = true
        }
        var followAnchor: CGPoint?
        if let id = focus, let subject = motors[id], time >= fittingUntil {
            subject.updateRailLevel()
            if feed.followedRailLevel != subject.railLevel {
                feed.followedRailLevel = subject.railLevel
                #if DEBUG
                if runsZoomSweep { NSLog("FollowCheckRail %@", subject.railLevel.rawValue) }
                #endif
            }
            let camera = map.camera.copy() as! MKMapCamera
            let priorRange = camera.centerCoordinateDistance
            let pose = FollowPose(position:subject.location, heading:subject.heading,
                                  bearing:camera.heading * .pi/180, elapsed:dt,
                                  bounds:map.bounds, reduced:reduced)
            let street = feed.streetFollowCamera && map.isPitchEnabled && subject.railLevel != .tunnel
            let targetBlend = street ? 1.0 : 0.0
            let prior = streetBlend
            if prior == 1, let oldRange = appliedStreetRange,
               abs(oldRange - camera.centerCoordinateDistance) > 2 {
                streetBaseRange = camera.centerCoordinateDistance / 0.54
                appliedStreetRange = camera.centerCoordinateDistance
            }
            streetBlend = rtv_camera_step(prior, targetBlend, dt, reduced)
            var target = pose.target
            if prior != streetBlend {
                if appliedStreetRange == nil { streetBaseRange = camera.centerCoordinateDistance }
                let distance = streetBaseRange * (1 - 0.46 * streetBlend)
                camera.centerCoordinateDistance = max(120, distance)
                appliedStreetRange = streetBlend == 0 ? nil : camera.centerCoordinateDistance
                camera.pitch = map.isPitchEnabled ? 59 + 15 * streetBlend : 0
            }
            if let range = followZoomTarget {
                let next = rtv_camera_step(camera.centerCoordinateDistance, range, dt, reduced)
                let finished = abs(range - next) < 0.5
                camera.centerCoordinateDistance = finished ? range : next
                if streetBlend > 0 {
                    appliedStreetRange = camera.centerCoordinateDistance
                    streetBaseRange = camera.centerCoordinateDistance / (1 - 0.46 * streetBlend)
                }
                if finished { followZoomTarget = nil }
            }
            if streetBlend > 0 {
                let ahead = 17 * streetBlend * MKMapPointsPerMeterAtLatitude(target.coordinate.latitude)
                let bearing = camera.heading * .pi / 180 + pose.turn
                target = MKMapPoint(x: target.x + sin(bearing) * ahead,
                                    y: target.y - cos(bearing) * ahead)
            } else {
                followAnchor = pose.anchor
            }
            let center = MKMapPoint(camera.centerCoordinate)
            if prior != streetBlend || camera.centerCoordinateDistance != priorRange ||
                pose.turn != 0 || hypot(center.x-target.x,center.y-target.y) > 0.1 {
                camera.centerCoordinate = target.coordinate
                camera.heading += pose.turn*180 / .pi
                map.setCamera(camera,animated:false)
                moving = true
            }
        }
        let camera = map.camera
        let scene = camera.pitch > 0.5 && !motors.isEmpty && vehicleScene?.prepare() == true ? vehicleScene : nil
        if scene == nil && metalWasPresented {
            vehicleScene?.clear()
            metalWasPresented = false
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var occupied: [CGRect] = []
        for id in drawOrder {
            guard let motor = motors[id] else { continue }
            let projected = map.convert(motor.location.coordinate,toPointTo:map)
            let pixel = id == focus ? (followAnchor ?? projected) : projected
            // Consists trail behind the lead car, so keep drawing them a little past the edge.
            let margin: CGFloat = motor.carCount > 1 ? 160 : 0
            motor.isHidden = !map.bounds.insetBy(dx:-margin,dy:-margin).contains(pixel)
            if !motor.isHidden {
                motor.updateRailLevel()
                if motor.usesMetal != metalWasPresented {
                    motor.usesMetal = metalWasPresented
                }
                if motor.carCount > 1, let stock = motor.stock, motor.headingKnown {
                    let street = motor.consistStreet
                    let forward = street.map { Consist.forward(on: $0, at: motor.location, heading: motor.heading) } ?? 1
                    // True to scale: metres to screen points through the local map scale.
                    let near = map.convert(CGPoint(x:projected.x+50,y:projected.y),toCoordinateFrom:map)
                    // MapKit's distance is already in metres. Only convert to map
                    // points when sampling the route, never for the body scale.
                    let metresPerScreenPoint = motor.location.distance(to:MKMapPoint(near))/50
                    let mapPointsPerMetre = MKMapPointsPerMeterAtLatitude(motor.location.coordinate.latitude)
                    guard metresPerScreenPoint.isFinite, metresPerScreenPoint > 0 else { continue }
                    let screenPointsPerMetre = 1/metresPerScreenPoint
                    let magnify = scene == nil
                        ? Consist.magnification(carPoints: stock.carLength*screenPointsPerMetre,
                                                widthPoints: stock.width*screenPointsPerMetre)
                        : rtv_scale(stock.carLength, screenPointsPerMetre)
                    let unit = screenPointsPerMetre*magnify/Double(Motor.pointsPerMetre)
                    let routeUnit = mapPointsPerMetre*magnify
                    let routeOffsets = (0..<stock.cars).map { stock.offset(of: $0)*routeUnit }
                    let cars = Consist.poses(lead: motor.location, heading: motor.heading, street: street,
                                             forward: forward, offsets: routeOffsets)
                    let offsets = cars.map { car -> CGPoint in
                        let p = map.convert(car.point.coordinate,toPointTo:map)
                        return CGPoint(x:p.x-projected.x,y:p.y-projected.y)
                    }
                    if let scene, motor.showsSurfaceBody || motor.railLevel == .tunnel {
                        let regional = motor.product == .regional || motor.product == .express
                        let height = regional ? 4.3 : motor.product == .tram ? 3.4 : 3.65
                        for (index, car) in cars.enumerated() {
                            if index > 0 && car.clamped && car.point.distance(to: cars[index - 1].point) < 1e-6 { continue }
                            let offset = offsets[index]
                            let level = motor.product == .tram ? .surface :
                                RailLevelMap.berlin.level(at: car.point, heading: car.angle, product: motor.product)
                            if motor.product == .subway && level == .unknown && index > 0 { continue }
                            let tunnel = level == .tunnel || (index == 0 && motor.railLevel == .tunnel)
                            scene.addCar(map: map, pose: car,
                                         at: CGPoint(x: pixel.x + offset.x, y: pixel.y + offset.y),
                                         length: stock.length(of: index), width: stock.width, height: tunnel ? 0 : height,
                                         magnification: magnify, pointsPerMetre: screenPointsPerMetre,
                                         colors: motor.colors, model: tunnel ? 5 : regional ? 3 : motor.product == .tram ? 2 : 1,
                                         vehicle: id, index: index, articulated: stock.joint == .articulation)
                        }
                    }
                    // A pitched camera stretches nearby cars more than the lead.
                    // Project each car's own axis so its length follows that perspective.
                    let axes = motor.usesMetal ? [] : cars.enumerated().map { k, car -> CGPoint in
                        let length = stock.length(of:k)
                        let half = length*routeUnit/2
                        let dx = sin(car.angle)*half, dy = -cos(car.angle)*half
                        let front = map.convert(MKMapPoint(x:car.point.x+dx,y:car.point.y+dy).coordinate,toPointTo:map)
                        let rear = map.convert(MKMapPoint(x:car.point.x-dx,y:car.point.y-dy).coordinate,toPointTo:map)
                        let modelLength = length*Motor.pointsPerMetre
                        return CGPoint(x:(rear.x-front.x)/modelLength,y:(rear.y-front.y)/modelLength)
                    }
                    motor.place(pixel,camera:camera,selected:labelPriority == id,cars:cars,offsets:offsets,axes:axes,unitScale:unit)
                } else {
                    if let scene, motor.stock == nil {
                        let sample = map.convert(CGPoint(x: projected.x + 24, y: projected.y), toCoordinateFrom: map)
                        let metres = motor.location.distance(to: MKMapPoint(sample))
                        if metres.isFinite && metres > 0 {
                            let ferry = motor.product == .ferry
                            let length = ferry ? 24.0 : 12.0
                            let scale = 24 / metres
                            scene.addCar(map: map, pose: CarPose(point: motor.location, angle: motor.heading),
                                         at: pixel, length: length, width: ferry ? 6.5 : 2.55,
                                         height: ferry ? 4.0 : 3.25, magnification: rtv_scale(length, scale),
                                         pointsPerMetre: scale, colors: motor.colors, model: ferry ? 2 : 0,
                                         vehicle: id)
                        }
                    }
                    motor.place(pixel,camera:camera,selected:labelPriority == id)
                }
                let label = motor.badge.frame.offsetBy(dx:motor.frame.minX,dy:motor.frame.minY)
                // Extra clearance before restoring a label prevents flicker.
                let gap: CGFloat = motor.badge.isHidden ? 6 : 2
                let area = label.insetBy(dx:-gap,dy:-gap)
                let hidden = occupied.contains { $0.intersects(area) }
                if motor.badge.isHidden != hidden { motor.badge.isHidden = hidden }
                if !hidden { occupied.append(label) }
            }
        }
        let metalDrawn = scene?.draw() == true
        if metalDrawn != metalWasPresented {
            metalWasPresented = metalDrawn
            dirty = true
        }
        CATransaction.commit()
        #if DEBUG
        if LocationManager.measureBuses { sampleBuses(time) }
        if sampleFollowPreview(time, map: map, metal: metalDrawn) { moving = true }
        #endif
        if lastBounds == 0 || (redraw && time-lastBounds > (focus == nil ? 0.18 : 1)) {
            publishBounds(map,at:time)
        }
        wasAnimating = moving
        if !moving && !dirty && time >= fittingUntil { link.isPaused = true }
    }
}
