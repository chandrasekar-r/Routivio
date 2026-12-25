import MapKit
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
        map.setCamera(MKMapCamera(lookingAtCenter:start ?? .linkedBerlinView,fromDistance:start == nil ? 4200 : LocationManager.initialRange,pitch:48,heading:0),animated:false)
        lens.map = map
        context.coordinator.mount(map)
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.sync(plan:plan, reduced:reduced, reduceVehicles:reduceVehicles)
    }
    static func dismantleUIView(_ view: MKMapView, coordinator: Director) {
        coordinator.clock?.invalidate()
        view.delegate = nil
    }
}

private final class Pin: MKPointAnnotation {
    var stop: NearbyStop?
    var boardingPoint = false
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
    var clock: CADisplayLink?
    var motors: [String:Motor] = [:]
    var drawOrder: [String] = []
    var labelPriority: String?
    var reduced = false
    var reduceVehicles = false
    var focus: String?
    var style: MapAppearance?
    var currentRoute: RouteSuggestion?
    var currentPaths: [VehiclePath] = []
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

    init(_ feed: AppViewModel) { self.feed = feed }
    func mount(_ map: MKMapView) {
        self.map = map
        map.delegate = self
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
        self.reduced = reduced
        self.reduceVehicles = reduceVehicles
        if style != feed.mapAppearance {
            style = feed.mapAppearance
            map.isPitchEnabled = style != .flat
            if style == .satellite {
                map.preferredConfiguration = MKHybridMapConfiguration(elevationStyle:.realistic)
            } else {
                let config = MKStandardMapConfiguration(elevationStyle:style == .flat ? .flat : .realistic,emphasisStyle:.muted)
                config.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = config
            }
            let pitch: CGFloat = style == .flat ? 0 : 48
            if abs(map.camera.pitch - pitch) > 0.5, let cam = map.camera.copy() as? MKMapCamera {
                cam.pitch = pitch
                map.setCamera(cam,animated:false)
            }
        }
        let now = CACurrentMediaTime()
        let visible = feed.displayedVehicles
        if visible != previous || labelPriority != feed.selectedVehicleID {
            labelPriority = feed.selectedVehicleID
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
            if let id = focus, let motor = motors[id] {
                fittingUntil = now
                let camera = MKMapCamera(lookingAtCenter:motor.location.coordinate,fromDistance:560,
                                         pitch:map.isPitchEnabled ? 59 : 0,heading:motor.heading*180 / .pi)
                map.setCamera(camera,animated:false)
            }
        }
        if let id = focus, motors[id] == nil {
            DispatchQueue.main.async { [weak self] in
                if self?.feed.followedVehicleID == id { self?.feed.followedVehicleID = nil }
            }
        }
        let nearby = feed.showsNearbyStops ? feed.mapNearbyStops : []
        if nearby != stops || destination != plan.selectedPlace || currentRoute != plan.activeRoute {
            stops = nearby
            destination = plan.selectedPlace
            map.removeAnnotations(map.annotations.compactMap { $0 as? Pin })
            for item in nearby {
                if let points = item.boardingPoints, points.count > 1 {
                    for point in points { pin(item.name, point, item, boardingPoint: true) }
                } else {
                    pin(item.name, item.coordinate, item)
                }
            }
            if let place = destination { pin(place.name,place.coordinate,nil) }
            if let route = plan.activeRoute { pin("Start",route.origin,nil) }
        }
        let paths = feed.movementPaths
        if paths != currentPaths || trip != feed.selectedTrip || currentRoute != plan.activeRoute {
            trip = feed.selectedTrip
            currentPaths = paths
            currentRoute = plan.activeRoute
            map.removeOverlays(map.overlays)
            lineStyles.removeAll()
            for p in paths {
                let paint = motors[p.id]?.badge.layer.borderColor.map { UIColor(cgColor:$0) } ?? .systemBlue
                stroke(p.coordinates,paint.withAlphaComponent(0.45),2)
            }
            if let trip { stroke(trip.path,trip.line.paint,5) }
            if let route = currentRoute {
                stroke(route.coordinates,.white.withAlphaComponent(0.85),8)
                for leg in route.legs { stroke(leg.coordinates,leg.line?.paint ?? .systemBlue,5,leg.kind == .walking) }
            }
        }
        wake()
    }

    private func pin(_ title:String,_ coordinate:Coordinate,_ stop:NearbyStop?, boardingPoint: Bool = false) {
        let p = Pin()
        p.stop = stop
        p.boardingPoint = boardingPoint
        p.title = title
        p.coordinate = coordinate.clCoordinate
        map?.addAnnotation(p)
    }
    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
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
        lineStyles[ObjectIdentifier(line)] = (color,width,dotted)
        map?.addOverlay(line)
    }
    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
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
        let interrupted = wasAnimating && elapsed > 0.1 && elapsed < 6 && !reduceVehicles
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
            let camera = map.camera.copy() as! MKMapCamera
            let pose = FollowPose(position:subject.location, heading:subject.heading,
                                  bearing:camera.heading * .pi/180, elapsed:dt,
                                  bounds:map.bounds, reduced:reduced)
            followAnchor = pose.anchor
            let center = MKMapPoint(camera.centerCoordinate)
            if pose.turn != 0 || hypot(center.x-pose.target.x,center.y-pose.target.y) > 0.1 {
                camera.centerCoordinate = pose.target.coordinate
                camera.heading += pose.turn*180 / .pi
                map.setCamera(camera,animated:false)
                moving = true
            }
        }
        let camera = map.camera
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
                    let magnify = Consist.magnification(carPoints: stock.carLength*screenPointsPerMetre,
                                                        widthPoints: stock.width*screenPointsPerMetre)
                    let unit = screenPointsPerMetre*magnify/Double(Motor.pointsPerMetre)
                    let routeUnit = mapPointsPerMetre*magnify
                    let routeOffsets = (0..<stock.cars).map { stock.offset(of: $0)*routeUnit }
                    let cars = Consist.poses(lead: motor.location, heading: motor.heading, street: street,
                                             forward: forward, offsets: routeOffsets)
                    let offsets = cars.map { car -> CGPoint in
                        let p = map.convert(car.point.coordinate,toPointTo:map)
                        return CGPoint(x:p.x-projected.x,y:p.y-projected.y)
                    }
                    // A pitched camera stretches nearby cars more than the lead.
                    // Project each car's own axis so its length follows that perspective.
                    let axes = cars.enumerated().map { k, car -> CGPoint in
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
        CATransaction.commit()
        #if DEBUG
        if LocationManager.measureBuses { sampleBuses(time) }
        #endif
        if lastBounds == 0 || (redraw && time-lastBounds > (focus == nil ? 0.18 : 1)) {
            publishBounds(map,at:time)
        }
        wasAnimating = moving
        if !moving && !dirty && time >= fittingUntil { link.isPaused = true }
    }
}
