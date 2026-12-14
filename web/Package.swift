// swift-tools-version:6.0
import PackageDescription

/// Web pages in windows of ours. WebKit reads and draws them in processes of its own; here
/// its pictures come in, and what the user does goes out.
let package = Package(
    name: "LarkspurWeb",
    products: [.library(name: "LarkspurWeb", targets: ["LarkspurWeb"])],
    dependencies: [.package(name: "LarkspurKit", path: "../kit")],
    targets: [
        .systemLibrary(name: "CWebKit", pkgConfig: "wpe-webkit-2.0"),
        .target(name: "CWeb", dependencies: ["CWebKit"]),
        .target(name: "LarkspurWeb", dependencies: ["CWeb", "LarkspurKit"]),
        .testTarget(name: "LarkspurWebTests", dependencies: ["LarkspurWeb"]),
    ],
    swiftLanguageModes: [.v5]
)
