// swift-tools-version:6.0
import PackageDescription

// What the shell and our apps share and other apps do not need: icons, kinds of
// files, the trash, starting apps, settings and D-Bus.
let package = Package(
    name: "LarkspurSystem",
    products: [.library(name: "LarkspurSystem", targets: ["LarkspurSystem"])],
    dependencies: [.package(name: "LarkspurKit", path: "../kit")],
    targets: [
        .systemLibrary(name: "CSystemd", pkgConfig: "libsystemd"),
        .target(name: "CFiles", linkerSettings: [.linkedLibrary("crypt"), .linkedLibrary("crypto")]),
        .systemLibrary(name: "CCups", pkgConfig: "cups"),
        .systemLibrary(name: "CPulse", pkgConfig: "libpulse"),
        .target(name: "CAudio", dependencies: ["CPulse"]),
        .target(name: "LarkspurSystem", dependencies: [
            "CAudio", "CCups", "CFiles", "CSystemd", .product(name: "LarkspurKit", package: "LarkspurKit"), .product(name: "CWayland", package: "LarkspurKit"),
        ]),
        .testTarget(name: "LarkspurSystemTests", dependencies: ["LarkspurSystem"]),
    ],
    swiftLanguageModes: [.v5]
)
