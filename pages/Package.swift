// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LarkspurPages",
    products: [.library(name: "LarkspurPages", targets: ["LarkspurPages"])],
    dependencies: [.package(name: "LarkspurKit", path: "../kit"), .package(name: "LarkspurSystem", path: "../system")],
    targets: [
        .target(name: "LarkspurPages", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .executableTarget(name: "page-picture", dependencies: ["LarkspurPages"]),
        .testTarget(name: "LarkspurPagesTests", dependencies: ["LarkspurPages"]),
    ],
    swiftLanguageModes: [.v5]
)
