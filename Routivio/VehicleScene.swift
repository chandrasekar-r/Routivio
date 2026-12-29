import MapKit
import Metal
import RoutivioVehicles

/// Transparent native Metal surface. MapKit supplies ground projections and
/// BloodKit draws the cars as a single instanced mesh.
@MainActor
final class VehicleScene: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var renderer: routivio_vehicles_VehicleRenderer?
    private var instances: [Instance] = []
    private var buffer: [Float] = []
    private var lastCar: (vehicle: String, index: Int, instance: Instance)?
    private let renderQueue = DispatchQueue(label: "org.routivio.vehicle-metal", qos: .userInteractive)
    private var framePending = false
    private var presentedAt: CFTimeInterval?
    private var renderGeneration = 0
    private var trapped = false
    var onFirstPresentation: (() -> Void)?

    private struct Instance {
        var center: CGPoint
        var forward: CGVector
        var right: CGVector
        var height: Double
        var colors: VehicleColors
        var model: Float
    }

    init(frame: CGRect, displayScale: CGFloat) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        isOpaque = false
        let metal = layer as! CAMetalLayer
        metal.isOpaque = false
        metal.contentsScale = displayScale
        metal.framebufferOnly = true
        metal.zPosition = 2
    }

    required init?(coder: NSCoder) { nil }

    func prepare() -> Bool {
        guard let metal = layer as? CAMetalLayer, window != nil, !bounds.isEmpty else { return false }
        if renderer == nil {
            let pointer = UInt64(UInt(bitPattern: Unmanaged.passUnretained(metal).toOpaque()))
            let result = rtv_open(pointer)
            renderer = result
            if result.pipeline == 0 {
                NSLog("BloodKit vehicles unable to create the Metal pipeline")
            } else {
                NSLog("BloodKit vehicles Metal pipeline ready")
            }
        }
        guard let renderer, renderer.pipeline != 0, !trapped else { return false }
        isHidden = false
        let scale = window?.screen.scale ?? metal.contentsScale
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if metal.drawableSize != size {
            metal.contentsScale = scale
            metal.drawableSize = size
        }
        instances.removeAll(keepingCapacity: true)
        lastCar = nil
        return true
    }

    func clear() {
        isHidden = true
        presentedAt = nil
        renderGeneration += 1
        instances.removeAll(keepingCapacity: false)
        buffer.removeAll(keepingCapacity: false)
    }

    func shutdown() {
        if let renderer {
            renderQueue.async {
                var renderer = renderer
                rtv_close(&renderer)
            }
        }
        renderer = nil
        removeFromSuperview()
    }

    func addCar(map: MKMapView, pose: CarPose, at center: CGPoint, length: Double, width: Double,
                height: Double, magnification: Double, pointsPerMetre: Double, colors: VehicleColors, model: Float,
                vehicle: String, index: Int = 0, articulated: Bool = false) {
        let metres = MKMapPointsPerMeterAtLatitude(pose.point.coordinate.latitude) * magnification
        let bearingX = sin(pose.angle), bearingY = -cos(pose.angle)
        let longitudinal = length * metres / 2
        let lateral = width * metres / 2
        func axis(_ dx: Double, _ dy: Double) -> CGVector {
            let a = MKMapPoint(x: pose.point.x + dx, y: pose.point.y + dy)
            let b = MKMapPoint(x: pose.point.x - dx, y: pose.point.y - dy)
            let front = map.convert(a.coordinate, toPointTo: map)
            let back = map.convert(b.coordinate, toPointTo: map)
            return CGVector(dx: (front.x - back.x) / 2, dy: (front.y - back.y) / 2)
        }
        let forward = axis(bearingX * longitudinal, bearingY * longitudinal)
        let right = axis(-bearingY * lateral, bearingX * lateral)
        let lift = height * magnification * pointsPerMetre * sin(map.camera.pitch * .pi / 180)
        guard instances.count < 1536,
              center.x.isFinite, center.y.isFinite,
              forward.dx.isFinite, forward.dy.isFinite, right.dx.isFinite, right.dy.isFinite,
              lift.isFinite, hypot(forward.dx, forward.dy) >= 0.45 else { return }
        let car = Instance(center: center, forward: forward, right: right, height: lift, colors: colors, model: model)
        if model != 5, let previous = lastCar, previous.instance.model != 5,
           previous.vehicle == vehicle, previous.index == index - 1,
           let joint = connection(from: previous.instance, to: car, articulated: articulated),
           instances.count < 1535 {
            instances.append(joint)
        }
        instances.append(car)
        lastCar = (vehicle, index, car)
    }

    private func connection(from lead: Instance, to tail: Instance, articulated: Bool) -> Instance? {
        let back = CGPoint(x: lead.center.x - lead.forward.dx * 0.96, y: lead.center.y - lead.forward.dy * 0.96)
        let front = CGPoint(x: tail.center.x + tail.forward.dx * 0.96, y: tail.center.y + tail.forward.dy * 0.96)
        let axis = CGVector(dx: (back.x - front.x) / 2, dy: (back.y - front.y) / 2)
        let gap = hypot(axis.dx, axis.dy) * 2
        let width = hypot(lead.right.dx, lead.right.dy)
        guard gap >= 0.35, gap <= max(2, width * 2.5) else { return nil }
        let thickness = articulated ? 0.74 : 0.29
        let right = CGVector(dx: (lead.right.dx + tail.right.dx) * thickness / 2,
                             dy: (lead.right.dy + tail.right.dy) * thickness / 2)
        return Instance(center: CGPoint(x: (back.x + front.x) / 2, y: (back.y + front.y) / 2),
                        forward: axis, right: right,
                        height: min(lead.height, tail.height) * (articulated ? 0.82 : 0.32), colors: lead.colors, model: 4)
    }

    @discardableResult
    func draw() -> Bool {
        guard let renderer, renderer.pipeline != 0, !trapped else { return false }
        let visible = presentedAt.map { CACurrentMediaTime() - $0 < 0.4 } ?? false
        // The layer must stay composited while requesting a drawable. A small
        // opacity avoids a stale body competing with the fallback during a wait.
        layer.opacity = visible ? 1 : 0.02
        if framePending {
            return visible
        }
        let sx = 2 / bounds.width, sy = -2 / bounds.height
        buffer.removeAll(keepingCapacity: true)
        buffer.reserveCapacity(instances.count * 18)
        // Draw distant cars first. With a pitched map their ground anchors
        // appear higher on screen, including when a consist curves back.
        instances.sort { $0.center.y < $1.center.y }
        for car in instances {
            buffer.append(Float(car.center.x * sx - 1))
            buffer.append(Float(car.center.y * sy + 1))
            buffer.append(Float(car.forward.dx * sx))
            buffer.append(Float(car.forward.dy * sy))
            buffer.append(Float(car.right.dx * sx))
            buffer.append(Float(car.right.dy * sy))
            buffer.append(0)
            buffer.append(Float(-car.height * sy))
            car.colors.append(to: &buffer)
            buffer.append(car.model)
        }
        framePending = true
        let payload = buffer
        let generation = renderGeneration
        renderQueue.async { [weak self] in
            // nextDrawable can wait when Core Animation stops consuming frames.
            // Keep that wait off the thread that drives MapKit and vehicle poses.
            let (drawn, failed) = autoreleasepool {
                var renderer = renderer
                let drawn: Bool
                if payload.isEmpty {
                    var sentinel: Float = 0
                    drawn = rtv_draw(&renderer, &sentinel, 0)
                } else {
                    drawn = payload.withUnsafeBufferPointer { rtv_draw(&renderer, $0.baseAddress!, $0.count) }
                }
                return (drawn, rtv_runtime_cdylib_last_trap() != 0)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.framePending = false
                guard self.renderer != nil, self.renderGeneration == generation else { return }
                if failed {
                    self.trapped = true
                    self.clear()
                    self.onFirstPresentation?()
                } else if drawn {
                    let now = CACurrentMediaTime()
                    let first = self.presentedAt.map { now - $0 >= 0.4 } ?? true
                    self.presentedAt = now
                    if first { self.onFirstPresentation?() }
                }
            }
        }
        return visible
    }
}

struct VehicleColors {
    var body: SIMD3<Float>
    var roof: SIMD3<Float>
    var stripe: SIMD3<Float>

    init(_ livery: Livery) {
        func rgb(_ color: UIColor) -> SIMD3<Float> {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return SIMD3(Float(r), Float(g), Float(b))
        }
        body = rgb(livery.body)
        roof = rgb(livery.roof)
        stripe = rgb(livery.band)
    }

    func append(to buffer: inout [Float]) {
        buffer.append(body.x)
        buffer.append(body.y)
        buffer.append(body.z)
        buffer.append(roof.x)
        buffer.append(roof.y)
        buffer.append(roof.z)
        buffer.append(stripe.x)
        buffer.append(stripe.y)
        buffer.append(stripe.z)
    }
}
