// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SystemInformation",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "SystemInformation", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "SystemInformationTests", dependencies: ["SystemInformation"]),
    ],
    swiftLanguageModes: [.v5]
)
