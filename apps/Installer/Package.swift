// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Installer",
    // Settings changes the keys of the disk with the same code.
    products: [.library(name: "InstallWork", targets: ["InstallWork"])],
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        // What both sides know: the window, which may do nothing, and the work,
        // which needs no window.
        .target(name: "InstallWork", dependencies: [.product(name: "LarkspurLanguage", package: "LarkspurKit")]),
        .executableTarget(name: "larkspur-install", dependencies: ["InstallWork", .product(name: "LarkspurLanguage", package: "LarkspurKit")]),
        .executableTarget(name: "larkspur-disk", dependencies: ["InstallWork", .product(name: "LarkspurLanguage", package: "LarkspurKit")]),
        .executableTarget(name: "larkspur-update", dependencies: ["InstallWork", .product(name: "LarkspurLanguage", package: "LarkspurKit")]),
        .executableTarget(name: "Installer", dependencies: ["InstallWork", "LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "InstallerTests", dependencies: ["InstallWork"]),
    ],
    swiftLanguageModes: [.v5]
)
