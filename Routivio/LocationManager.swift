import Combine
import CoreLocation
import Foundation
import UIKit

@MainActor
final class LocationManager: NSObject, ObservableObject {
    #if DEBUG || targetEnvironment(simulator)
    nonisolated static let previewCity = ProcessInfo.processInfo.arguments.contains("-BerlinPreview") || ProcessInfo.processInfo.arguments.contains("-ViennaPreview")
    #else
    nonisolated static let previewCity = false
    #endif
    nonisolated static let viennaTest = previewCity && ProcessInfo.processInfo.arguments.contains("-ViennaPreview")
    #if DEBUG
    nonisolated static let gpsBusTest = !previewCity && ProcessInfo.processInfo.arguments.contains("-GPSBusTest")
    #else
    nonisolated static let gpsBusTest = false
    #endif
    nonisolated static let measureBuses = viennaTest || gpsBusTest
    nonisolated static let initialRange = viennaTest ? 4400.0 : (gpsBusTest ? 5200.0 : 1600.0)
    @Published private(set) var coordinate: CLLocationCoordinate2D?
    @Published private(set) var accuracy: CLLocationAccuracy?
    @Published private(set) var heading: CLLocationDirection = 0
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var isTracking = false
    @Published var errorMessage: String?

    /// Do not route from a retained fix if permission has since been revoked.
    /// The Debug preview cities supply a deterministic simulated GPS fix.
    var journeyCoordinate: Coordinate? {
        guard Self.previewCity || authorizationStatus == .authorizedWhenInUse ||
            authorizationStatus == .authorizedAlways else { return nil }
        return coordinate.map(Coordinate.init)
    }

    private let manager = CLLocationManager()

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 10
        manager.headingFilter = 5
        manager.allowsBackgroundLocationUpdates = false
        manager.pausesLocationUpdatesAutomatically = true
    }

    func requestPermission() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            errorMessage = "Location access is off. Enable While Using the App in Settings to use GPS and nearby stops."
        }
    }

    func start() {
        if Self.previewCity {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-FollowZoomSweep"), let flag = args.firstIndex(of: "-FollowVehiclePreview"),
               args.indices.contains(flag + 1), args[flag + 1] == "bus" {
                coordinate = CLLocationCoordinate2D(latitude: 52.4459, longitude: 13.4347)
                return
            }
            #endif
            coordinate = Self.viennaTest ? CLLocationCoordinate2D(latitude:48.206, longitude:16.349) : CLLocationCoordinate2D(latitude: 52.521, longitude: 13.412)
            return
        }
        requestPermission()
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else {
            isTracking = false
            return
        }
        errorMessage = nil
        isTracking = true
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
        isTracking = false
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

extension LocationManager: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            start()
        } else {
            stop()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        guard latest.horizontalAccuracy >= 0, latest.horizontalAccuracy <= 100 else { return }
        coordinate = latest.coordinate
        accuracy = latest.horizontalAccuracy
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        heading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let locationError = error as? CLError, locationError.code == .denied {
            errorMessage = "Location permission was denied. The map remains browsable without GPS."
            stop()
        } else {
            errorMessage = "GPS is temporarily unavailable. The last known position is kept when possible."
        }
    }
}
