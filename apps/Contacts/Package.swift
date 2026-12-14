// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Contacts",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "LarkspurData", path: "../../data")],
    targets: [
        .executableTarget(name: "Contacts", dependencies: ["LarkspurKit", "LarkspurSystem", .product(name: "LarkspurBooks", package: "LarkspurData")]),
        .testTarget(name: "ContactsTests", dependencies: ["Contacts"]),
    ],
    swiftLanguageModes: [.v5]
)
