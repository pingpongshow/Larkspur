// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Player",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurMedia", path: "../../media")],
    targets: [
        .executableTarget(name: "Player", dependencies: ["LarkspurKit", "LarkspurSystem", "LarkspurMedia"]),
        .testTarget(name: "PlayerTests", dependencies: ["Player"]),
    ],
    swiftLanguageModes: [.v5]
)
