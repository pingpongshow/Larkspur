// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TextEditor",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system")],
    targets: [
        .executableTarget(name: "TextEditor", dependencies: ["LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "TextEditorTests", dependencies: ["TextEditor"]),
    ],
    swiftLanguageModes: [.v5]
)
