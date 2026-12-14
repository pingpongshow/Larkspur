// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Preview",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurPages", path: "../../pages")],
    targets: [
        .executableTarget(name: "Preview", dependencies: ["LarkspurKit", "LarkspurSystem", "LarkspurPages"]),
        .testTarget(name: "PreviewTests", dependencies: ["Preview", "LarkspurPages"]),
    ],
    swiftLanguageModes: [.v5]
)
