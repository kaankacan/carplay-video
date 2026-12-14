// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CarVideoCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "CarVideoCore", targets: ["CarVideoCore"])
    ],
    targets: [
        .target(name: "CarVideoCore", path: "Shared"),
        .testTarget(
            name: "CarVideoCoreTests",
            dependencies: ["CarVideoCore"],
            path: "PackageTests"
        )
    ]
)
