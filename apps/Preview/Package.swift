// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Preview",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Preview", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "PreviewTests", dependencies: ["Preview"]),
    ],
    swiftLanguageModes: [.v5]
)
