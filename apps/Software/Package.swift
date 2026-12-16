// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Software",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .systemLibrary(name: "CExpat"),
        .systemLibrary(name: "CFlatpak", pkgConfig: "flatpak", providers: [.apt(["libflatpak-dev"])]),
        // Installs and removes, and tells how far it is. A program of its own, so that it can be stopped.
        .executableTarget(name: "larkspur-apps", dependencies: ["CFlatpak"]),
        // The catalogue, and what apps may do. Without windows, for the tests.
        .target(name: "SoftwareWork", dependencies: ["CExpat", .product(name: "LarkspurLanguage", package: "LarkspurKit")]),
        .executableTarget(name: "Software", dependencies: ["SoftwareWork", "LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "SoftwareTests", dependencies: ["SoftwareWork"]),
    ],
    swiftLanguageModes: [.v5]
)
