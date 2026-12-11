// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "myshot",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MyShotCore"),
        .executableTarget(name: "myshot", dependencies: ["MyShotCore"]),
        .testTarget(name: "MyShotCoreTests", dependencies: ["MyShotCore"])
    ]
)
