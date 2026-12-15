// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LarkspurKit",
    products: [
        .library(name: "LarkspurKit", targets: ["LarkspurKit"]),
        // Translations alone, for libraries that draw nothing.
        .library(name: "LarkspurLanguage", targets: ["LarkspurLanguage"]),
        // For the shell, which speaks protocols that no other app can see.
        .library(name: "CWayland", targets: ["CWayland"]),
    ],
    targets: [
        .target(name: "CWayland", linkerSettings: [.linkedLibrary("wayland-client")]),
        .systemLibrary(name: "CGraphics", pkgConfig: "larkspur-graphics"),
        .systemLibrary(name: "CAccessKit", pkgConfig: "accesskit"),
        .systemLibrary(name: "CXkb", pkgConfig: "xkbcommon"),
        .target(name: "LarkspurLanguage"),
        .target(name: "LarkspurKit", dependencies: ["LarkspurLanguage", "CWayland", "CGraphics", "CAccessKit", "CXkb"]),
        .testTarget(name: "LarkspurKitTests", dependencies: ["LarkspurKit", "LarkspurLanguage"]),
    ],
    swiftLanguageModes: [.v5]
)
