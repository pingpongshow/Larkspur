// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "larkspur-shell",
    dependencies: [.package(name: "LarkspurKit", path: "../kit")],
    targets: [
        .systemLibrary(name: "CSystemd", pkgConfig: "libsystemd"),
        .executableTarget(name: "larkspur-shell", dependencies: [
            "CSystemd", .product(name: "LarkspurKit", package: "LarkspurKit"), .product(name: "CWayland", package: "LarkspurKit"),
        ], path: "Sources/Shell"),
        .testTarget(name: "ShellTests", dependencies: ["larkspur-shell"]),
    ],
    swiftLanguageModes: [.v5]
)
