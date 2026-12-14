// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Clock",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Clock", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "ClockTests", dependencies: ["Clock"]),
    ],
    swiftLanguageModes: [.v5]
)
