// swift-tools-version:6.0
import PackageDescription

// portkit: turns the Swift source of an AppKit app into Swift that builds against
// compat/AppKit on Linux, where there is no Objective-C runtime. See docs/phase5.md.
let package = Package(
    name: "portkit",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
    ],
    targets: [
        .target(name: "Porting", dependencies: [
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax"),
        ]),
        .executableTarget(name: "portkit", dependencies: ["Porting"]),
        .testTarget(name: "PortingTests", dependencies: ["Porting"]),
    ]
)
