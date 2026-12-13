// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Files",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [.executableTarget(name: "Files", dependencies: ["LarkspurKit", "LarkspurSystem"])],
    swiftLanguageModes: [.v5]
)
