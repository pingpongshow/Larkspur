// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LarkspurKit",
    products: [.library(name: "LarkspurKit", targets: ["LarkspurKit"])],
    targets: [
        .target(name: "CWayland", linkerSettings: [.linkedLibrary("wayland-client")]),
        .systemLibrary(name: "CGraphics", pkgConfig: "larkspur-graphics"),
        .systemLibrary(name: "CAccessKit", pkgConfig: "accesskit"),
        .systemLibrary(name: "CXkb", pkgConfig: "xkbcommon"),
        .target(name: "LarkspurKit", dependencies: ["CWayland", "CGraphics", "CAccessKit", "CXkb"]),
        .testTarget(name: "LarkspurKitTests", dependencies: ["LarkspurKit"]),
    ],
    swiftLanguageModes: [.v5]
)
