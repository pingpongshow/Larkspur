// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Calendar",
    // Not called as its type in Foundation, which the code needs.
    products: [.executable(name: "Calendar", targets: ["CalendarApp"])],
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurData", path: "../../data")],
    targets: [
        .executableTarget(name: "CalendarApp", dependencies: ["LarkspurKit", "LarkspurSystem", .product(name: "LarkspurBooks", package: "LarkspurData")]),
        .testTarget(name: "CalendarTests", dependencies: ["CalendarApp"]),
    ],
    swiftLanguageModes: [.v5]
)
