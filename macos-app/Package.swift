// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FoliocaskMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "FoliocaskCore", targets: ["FoliocaskCore"]),
        .executable(name: "FoliocaskApp", targets: ["FoliocaskApp"])
    ],
    targets: [
        .target(
            name: "FoliocaskCore",
            path: "Sources/FoliocaskCore"
        ),
        .executableTarget(
            name: "FoliocaskApp",
            dependencies: ["FoliocaskCore"],
            path: "Sources/FoliocaskApp"
        ),
        .testTarget(
            name: "FoliocaskCoreTests",
            dependencies: ["FoliocaskCore"],
            path: "Tests/FoliocaskCoreTests"
        )
    ]
)
