// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "McCommander",
    platforms: [.macOS(.v13)],
    dependencies: [
        // The terminal that can be shown inside a panel.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0"),
    ],
    targets: [
        .target(name: "McCommanderCore"),
        .executableTarget(name: "McCommander", dependencies: ["McCommanderCore", .product(name: "SwiftTerm", package: "SwiftTerm")]),
        .testTarget(name: "McCommanderCoreTests", dependencies: ["McCommanderCore"]),
    ]
)
