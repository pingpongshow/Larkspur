// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PrintCenter",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "PrintCenter", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "PrintCenterTests", dependencies: ["PrintCenter"]),
    ],
    swiftLanguageModes: [.v5]
)
