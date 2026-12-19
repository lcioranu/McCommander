// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "McCommander",
    platforms: [.macOS(.v13)],
    dependencies: [
        // The terminal that can be shown inside a panel.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0"),
        // Markdown to HTML, the GitHub kind (tables, task lists), for the preview of .md files.
        .package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.7.0"),
    ],
    targets: [
        .target(name: "McCommanderCore", dependencies: [
            .product(name: "cmark-gfm", package: "swift-cmark"),
            .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
        ]),
        .executableTarget(name: "McCommander", dependencies: ["McCommanderCore", .product(name: "SwiftTerm", package: "SwiftTerm")]),
        .testTarget(name: "McCommanderCoreTests", dependencies: ["McCommanderCore"]),
    ]
)
