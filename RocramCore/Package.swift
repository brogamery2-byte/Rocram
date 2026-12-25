// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RocramCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RocramCore", targets: ["RocramCore"])
    ],
    targets: [
        .target(name: "RocramCore", path: "Sources/RocramCore"),
        .testTarget(
            name: "RocramCoreTests",
            dependencies: ["RocramCore"],
            path: "Tests/RocramCoreTests",
            resources: [.copy("Fixtures")]
        )
    ]
)
