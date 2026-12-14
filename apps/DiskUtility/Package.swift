// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DiskUtility",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "DiskUtility", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "DiskUtilityTests", dependencies: ["DiskUtility"]),
    ],
    swiftLanguageModes: [.v5]
)
