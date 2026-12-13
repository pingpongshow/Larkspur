// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ActivityMonitor",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "ActivityMonitor", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "ActivityMonitorTests", dependencies: ["ActivityMonitor"]),
    ],
    swiftLanguageModes: [.v5]
)
