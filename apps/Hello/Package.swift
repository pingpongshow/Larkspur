// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Hello",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit")],
    targets: [.executableTarget(name: "Hello", dependencies: ["LarkspurKit"])],
    swiftLanguageModes: [.v5]
)
