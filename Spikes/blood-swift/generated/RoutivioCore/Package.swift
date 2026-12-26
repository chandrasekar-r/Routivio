// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RoutivioCore",
    platforms: [.iOS("17.4")],
    products: [.library(name: "RoutivioCore", targets: ["RoutivioCore"])],
    targets: [
        .binaryTarget(name: "CRoutivioCore", path: "Artifacts/CRoutivioCore.xcframework"),
        .target(
            name: "RoutivioCore",
            dependencies: ["CRoutivioCore"],
            path: "Sources/RoutivioCore"
        ),
    ]
)
