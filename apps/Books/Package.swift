// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Books",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurPages", path: "../../pages")],
    targets: [
        .systemLibrary(name: "CZlib"),
        .executableTarget(name: "Books", dependencies: ["CZlib", "LarkspurKit", "LarkspurSystem", "LarkspurPages"]),
        .testTarget(name: "BooksTests", dependencies: ["Books"]),
    ],
    swiftLanguageModes: [.v5]
)
