// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Terminal",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .systemLibrary(name: "CTerminal", pkgConfig: "larkspur-terminal"),
        .executableTarget(name: "Terminal", dependencies: [
            "CTerminal", "LarkspurKit", "LarkspurSystem", .product(name: "CWayland", package: "LarkspurKit"),
        ]),
        .testTarget(name: "TerminalTests", dependencies: ["Terminal"]),
    ],
    swiftLanguageModes: [.v5]
)
