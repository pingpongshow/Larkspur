// swift-tools-version:6.0
import PackageDescription

// AppKit source code on Larkspur: the parts of AppKit, Core Graphics, Quartz Core and
// Uniform Type Identifiers that AppKit apps use most, drawn and run by LarkspurKit.
// See docs/phase5.md. Apps first go through `portkit`, which turns what needs the
// Objective-C runtime (selectors, outlets, `@objc`) into plain Swift.
let package = Package(
    name: "AppKit",
    products: [
        .library(name: "AppKit", targets: ["AppKit", "Cocoa", "ObjectiveC", "CoreGraphics", "QuartzCore", "UniformTypeIdentifiers"]),
    ],
    dependencies: [
        .package(name: "LarkspurKit", path: "../../kit"),
        .package(name: "LarkspurSystem", path: "../../system"),
    ],
    targets: [
        // What Foundation and Dispatch keep for CoreFoundation's run loop.
        .target(name: "CBridge"),
        .target(name: "ObjectiveC"),
        .target(name: "CoreGraphics", dependencies: ["ObjectiveC"]),
        .target(name: "QuartzCore", dependencies: ["CoreGraphics"]),
        .target(name: "UniformTypeIdentifiers"),
        .target(name: "AppKit", dependencies: [
            "CBridge", "ObjectiveC", "CoreGraphics", "QuartzCore", "UniformTypeIdentifiers",
            .product(name: "LarkspurKit", package: "LarkspurKit"), .product(name: "LarkspurSystem", package: "LarkspurSystem"),
        ]),
        .target(name: "Cocoa", dependencies: ["AppKit"]),
        .testTarget(name: "AppKitTests", dependencies: ["AppKit"]),
    ],
    swiftLanguageModes: [.v5]
)
