// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Settings",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [.executableTarget(name: "Settings", dependencies: ["LarkspurKit", "LarkspurSystem"])],
    swiftLanguageModes: [.v5]
)
