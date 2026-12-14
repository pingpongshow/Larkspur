// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Logs",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Logs", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "LogsTests", dependencies: ["Logs"]),
    ],
    swiftLanguageModes: [.v5]
)
