// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SnapShelf",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SnapShelfCore"),
        .executableTarget(name: "SnapShelf", dependencies: ["SnapShelfCore"]),
        .testTarget(name: "SnapShelfCoreTests", dependencies: ["SnapShelfCore"]),
    ]
)
