// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Music",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurMedia", path: "../../media")],
    targets: [
        .executableTarget(name: "Music", dependencies: ["LarkspurKit", "LarkspurSystem", "LarkspurMedia"]),
        .testTarget(name: "MusicTests", dependencies: ["Music"]),
    ],
    swiftLanguageModes: [.v5]
)
