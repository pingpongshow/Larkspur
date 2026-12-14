// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Photos",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurMedia", path: "../../media")],
    targets: [
        .executableTarget(name: "Photos", dependencies: ["LarkspurKit", "LarkspurSystem", "LarkspurMedia"]),
        .testTarget(name: "PhotosTests", dependencies: ["Photos"]),
    ],
    swiftLanguageModes: [.v5]
)
