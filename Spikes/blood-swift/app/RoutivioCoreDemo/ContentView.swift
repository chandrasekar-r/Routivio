import SwiftUI
import MapKit
import RoutivioCore

/// The two Berlin endpoints used by the demo map.
enum DemoGeo {
    static let alexanderplatz = CLLocationCoordinate2D(latitude: 52.5219, longitude: 13.4132)
    static let brandenburgerTor = CLLocationCoordinate2D(latitude: 52.5163, longitude: 13.3777)
}

/// Every value in this type was produced by the Blood XCFramework (RoutivioCore),
/// not by Swift.  The initializer mirrors the calls Routivio would make from Drive.swift.
struct CoreReadout: Sendable {
    let metres: Double
    let bearing: Double
    let ramps: DriveRamps
    let profile: DriveProfile
    let yawStep: Double
    let delta: Double
    let radar: RadarSummary
    let callMicros: Double

    init() {
        let from = GeoPoint(latitude: DemoGeo.alexanderplatz.latitude,
                            longitude: DemoGeo.alexanderplatz.longitude)
        let to = GeoPoint(latitude: DemoGeo.brandenburgerTor.latitude,
                          longitude: DemoGeo.brandenburgerTor.longitude)
        let started = Date()
        let distanceMetres = haversineM(a: from, b: to)
        self.callMicros = Date().timeIntervalSince(started) * 1_000_000
        self.metres = distanceMetres
        self.bearing = RoutivioCore.bearingDeg(a: from, b: to)
        self.delta = RoutivioCore.angleDelta(a: 3.1, b: -3.1)
        self.yawStep = followTurn(heading: 0.5, bearing: 0, elapsed: 0.05, reduced: false)
        let r = driveRamps(duration: 10, brakingDuration: -1)
        self.ramps = r
        self.profile = driveProfile(now: 5, began: 0, duration: 10, a: 0, b: 100,
                                    speedRatio: 1, entry: r.entry, exit: r.exit, timed: false)
        if let url = Bundle.main.url(forResource: "radar-sample", withExtension: "json"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            self.radar = radarSummary(text)
        } else {
            self.radar = RadarSummary(parsed: false, movements: 0, stopovers: 0, delayedStopovers: 0,
                                      maxDelayS: 0, firstLat: 0, firstLon: 0, updatedAt: 0)
        }
    }
}

struct ContentView: View {
    private let readout = CoreReadout()
    private let start = MKMapPoint(DemoGeo.alexanderplatz)
    private let end = MKMapPoint(DemoGeo.brandenburgerTor)

    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 52.5315, longitude: 13.3955),
                           span: MKCoordinateSpan(latitudeDelta: 0.050, longitudeDelta: 0.050))
    )

    var body: some View {
        Map(position: $position) {
            MapPolyline(coordinates: [DemoGeo.alexanderplatz, DemoGeo.brandenburgerTor])
                .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            Annotation("Alexanderplatz", coordinate: DemoGeo.alexanderplatz) {
                pin(color: .blue)
            }
            Annotation("Brandenburger Tor", coordinate: DemoGeo.brandenburgerTor) {
                pin(color: .orange)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .ignoresSafeArea()
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    private func pin(color: Color) -> some View {
        Image(systemName: "mappin.circle.fill")
            .font(.title2)
            .foregroundStyle(color)
            .background(Circle().fill(.white).padding(4))
            .shadow(radius: 2)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("RoutivioCore")
                    .font(.title2.weight(.bold))
                Spacer()
                Text("BLOOD → SWIFT")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.blue.opacity(0.12), in: Capsule())
            }
            Text("A generated Swift 6 package calling an XCFramework static library")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Divider()

            metric("Haversine distance", value: String(format: "%.1f m", readout.metres),
                   detail: "Alexanderplatz ↔ Brandenburger Tor")
            metric("Initial bearing", value: String(format: "%.2f°", readout.bearing),
                   detail: "GeoPoint input record → f64")
            metric("Drive.pose at t = 0.5", value: String(format: "%.0f %% · %.2f m/s", readout.profile.progress * 100, readout.profile.speedMps),
                   detail: "velocity ×\(String(format: "%.3f", readout.profile.velocity)) · arc \(String(format: "%.1f", readout.profile.arc)) · ramps \(String(format: "%.2f", readout.ramps.entry)) / \(String(format: "%.2f", readout.ramps.exit))")
            metric("FollowPose yaw step", value: String(format: "%.4f rad", readout.yawStep),
                   detail: "angleDelta(3.1, −3.1) = \(String(format: "%.4f", readout.delta))")
            metric("BVG radar decode (std.json)", value: "\(readout.radar.movements) vehicles · \(readout.radar.delayedStopovers) delayed",
                   detail: "\(readout.radar.stopovers) stopovers · max delay \(readout.radar.maxDelayS) s · updated \(readout.radar.updatedAt)")
            Text(String(format: "%.1f µs · 7 Blood functions · arm64 iOS simulator slice", readout.callMicros))
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func metric(_ title: String, value: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
            Text("RoutivioCore.xcframework · ios-arm64 + ios-arm64-simulator")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 6)
    }
}
