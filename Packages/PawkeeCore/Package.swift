// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PawkeeCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "PawkeeCore", targets: ["PawkeeCore"])
    ],
    targets: [
        .target(
            name: "PawkeeCore",
            path: "Sources/PawkeeCore"
        ),
        .testTarget(
            name: "PawkeeCoreTests",
            dependencies: ["PawkeeCore"],
            path: "Tests/PawkeeCoreTests"
        )
    ]
)
