// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "McCommander",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "McCommanderCore"),
        .executableTarget(name: "McCommander", dependencies: ["McCommanderCore"]),
        .testTarget(name: "McCommanderCoreTests", dependencies: ["McCommanderCore"]),
    ]
)
