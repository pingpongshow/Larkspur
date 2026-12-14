// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Reminders",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurData", path: "../../data")],
    targets: [
        .executableTarget(name: "Reminders", dependencies: ["LarkspurKit", "LarkspurSystem", .product(name: "LarkspurBooks", package: "LarkspurData")]),
        .testTarget(name: "RemindersTests", dependencies: ["Reminders"]),
    ],
    swiftLanguageModes: [.v5]
)
