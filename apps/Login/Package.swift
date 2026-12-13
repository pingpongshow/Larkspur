// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Login",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .target(name: "CPam", linkerSettings: [.linkedLibrary("pam")]),
        .executableTarget(name: "Login", dependencies: ["CPam", "LarkspurKit", "LarkspurSystem", .product(name: "CWayland", package: "LarkspurKit")]),
        .testTarget(name: "LoginTests", dependencies: ["Login"]),
    ],
    swiftLanguageModes: [.v5]
)
