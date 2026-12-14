// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Calculator",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "Calculator", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "CalculatorTests", dependencies: ["Calculator"]),
    ],
    swiftLanguageModes: [.v5]
)
