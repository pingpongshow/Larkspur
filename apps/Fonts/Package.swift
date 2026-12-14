// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Fonts",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Fonts", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "FontsTests", dependencies: ["Fonts"]),
    ],
    swiftLanguageModes: [.v5]
)
