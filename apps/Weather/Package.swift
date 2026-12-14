// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Weather",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Weather", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "WeatherTests", dependencies: ["Weather"]),
    ],
    swiftLanguageModes: [.v5]
)
