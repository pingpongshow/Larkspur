// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "larkspur-shell",
    dependencies: [.package(name: "LarkspurKit", path: "../kit"), .package(name: "LarkspurSystem", path: "../system")],
    targets: [
        .executableTarget(name: "larkspur-shell", dependencies: [
            .product(name: "LarkspurKit", package: "LarkspurKit"), .product(name: "CWayland", package: "LarkspurKit"),
            .product(name: "LarkspurSystem", package: "LarkspurSystem"),
        ], path: "Sources/Shell"),
        .testTarget(name: "ShellTests", dependencies: ["larkspur-shell"]),
    ],
    swiftLanguageModes: [.v5]
)
