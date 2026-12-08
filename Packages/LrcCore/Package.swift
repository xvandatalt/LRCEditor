// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LrcCore",
    platforms: [
        .iOS(.v15),
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "LrcCore",
            targets: ["LrcCore"]
        )
    ],
    targets: [
        .target(
            name: "LrcCore"
        ),
        .testTarget(
            name: "LrcCoreTests",
            dependencies: ["LrcCore"]
        )
    ]
)
