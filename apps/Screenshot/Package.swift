// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Screenshot",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .systemLibrary(name: "CPipeWire", pkgConfig: "libpipewire-0.3", providers: [.apt(["libpipewire-0.3-dev"])]),
        // Passes the screen on to a program that the user has allowed it for.
        .target(name: "CSharing", dependencies: ["CPipeWire"]),
        .executableTarget(name: "Screenshot", dependencies: ["CSharing", "LarkspurKit", "LarkspurSystem", .product(name: "CWayland", package: "LarkspurKit")]),
        .testTarget(name: "ScreenshotTests", dependencies: ["Screenshot"]),
    ],
    swiftLanguageModes: [.v5]
)
