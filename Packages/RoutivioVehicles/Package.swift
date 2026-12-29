// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RoutivioVehicles",
    platforms: [.iOS("17.4")],
    products: [.library(name: "RoutivioVehicles", targets: ["RoutivioVehicles"])],
    targets: [.binaryTarget(name: "RoutivioVehicles", path: "RoutivioVehicles.xcframework")]
)
