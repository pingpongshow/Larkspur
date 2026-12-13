// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Gallery",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit")],
    targets: [.executableTarget(name: "Gallery", dependencies: ["LarkspurKit"])],
    swiftLanguageModes: [.v5]
)
