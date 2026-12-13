// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Materials",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit")],
    targets: [.executableTarget(name: "Materials", dependencies: ["LarkspurKit"])],
    swiftLanguageModes: [.v5]
)
