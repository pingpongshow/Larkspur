// swift-tools-version:6.0
import PackageDescription

/// Films and sound: playing them, what is in their files, and the keys and
/// panels of the system that control them.
let package = Package(
    name: "LarkspurMedia",
    products: [.library(name: "LarkspurMedia", targets: ["LarkspurMedia"])],
    dependencies: [.package(name: "LarkspurKit", path: "../kit"), .package(name: "LarkspurSystem", path: "../system")],
    targets: [
        .target(name: "CMedia", linkerSettings: ["avformat", "avcodec", "avfilter", "swscale", "avutil", "pulse"].map { .linkedLibrary($0) }),
        .target(name: "LarkspurMedia", dependencies: ["CMedia", "LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "LarkspurMediaTests", dependencies: ["LarkspurMedia", "CMedia"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx20
)
