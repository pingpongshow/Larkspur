// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Browser",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurWeb", path: "../../web"), .package(name: "LarkspurMail", path: "../../mailbox")],
    targets: [
        .executableTarget(name: "Browser", dependencies: ["LarkspurKit", "LarkspurSystem", "LarkspurWeb", .product(name: "LarkspurDatabase", package: "LarkspurMail")]),
        .testTarget(name: "BrowserTests", dependencies: ["Browser"]),
    ],
    swiftLanguageModes: [.v5]
)
