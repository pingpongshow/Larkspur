// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Mail",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurData", path: "../../data"), .package(path: "../../mailbox"), .package(name: "LarkspurPages", path: "../../pages")],
    targets: [
        .executableTarget(name: "Mail", dependencies: ["LarkspurKit", "LarkspurSystem", .product(name: "LarkspurBooks", package: "LarkspurData"), .product(name: "LarkspurMail", package: "mailbox"), .product(name: "LarkspurPages", package: "LarkspurPages")]),
        .testTarget(name: "MailTests", dependencies: ["Mail"]),
    ],
    swiftLanguageModes: [.v5]
)
