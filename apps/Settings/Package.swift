// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Settings",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "Installer", path: "../Installer"), .package(name: "LarkspurData", path: "../../data")],
    targets: [.executableTarget(name: "Settings", dependencies: ["LarkspurKit", "LarkspurSystem", .product(name: "InstallWork", package: "Installer"), .product(name: "LarkspurBooks", package: "LarkspurData")])],
    swiftLanguageModes: [.v5]
)
