// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RoutivioRadar",
    platforms: [.iOS("17.4")],
    products: [.library(name: "RoutivioRadar", targets: ["RoutivioRadar"])],
    targets: [
        .binaryTarget(name: "CRoutivioRadar", path: "Artifacts/CRoutivioRadar.xcframework"),
        .target(
            name: "RoutivioRadar",
            dependencies: ["CRoutivioRadar"],
            path: "Sources/RoutivioRadar"
        ),
    ]
)
