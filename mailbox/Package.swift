// swift-tools-version:6.0
import PackageDescription

/// Mail: messages, the servers they come from and go to, and where they are kept.
let package = Package(
    name: "LarkspurMail",
    products: [.library(name: "LarkspurMail", targets: ["LarkspurMail"]), .library(name: "LarkspurDatabase", targets: ["LarkspurDatabase"])],
    dependencies: [.package(name: "LarkspurPages", path: "../pages"), .package(name: "LarkspurKit", path: "../kit")],
    targets: [
        .systemLibrary(name: "CCurl"),
        .systemLibrary(name: "CSQLite"),
        .target(name: "LarkspurDatabase", dependencies: ["CSQLite"]),
        .target(name: "LarkspurMail", dependencies: ["CCurl", "LarkspurDatabase", .product(name: "LarkspurPages", package: "LarkspurPages"), .product(name: "LarkspurLanguage", package: "LarkspurKit")]),
        .testTarget(name: "LarkspurMailTests", dependencies: ["LarkspurMail"]),
    ],
    swiftLanguageModes: [.v5]
)
