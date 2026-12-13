// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Screenshot",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Screenshot", dependencies: ["LarkspurKit", "LarkspurSystem", .product(name: "CWayland", package: "LarkspurKit")]),
        .testTarget(name: "ScreenshotTests", dependencies: ["Screenshot"]),
    ],
    swiftLanguageModes: [.v5]
)
