// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Dictionary",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Dictionary", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "DictionaryTests", dependencies: ["Dictionary"]),
    ],
    swiftLanguageModes: [.v5]
)
