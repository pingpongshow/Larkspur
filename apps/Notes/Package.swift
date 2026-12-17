// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Notes",
    dependencies: [
        .package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"),
        .package(name: "LarkspurMail", path: "../../mailbox"), .package(name: "LarkspurPages", path: "../../pages"),
    ],
    targets: [
        .target(name: "CLock", linkerSettings: [.linkedLibrary("crypto")]),
        .executableTarget(name: "Notes", dependencies: [
            "CLock", "LarkspurKit", "LarkspurSystem", .product(name: "LarkspurMail", package: "LarkspurMail"),
            .product(name: "LarkspurDatabase", package: "LarkspurMail"), .product(name: "LarkspurPages", package: "LarkspurPages"),
        ]),
        .testTarget(name: "NotesTests", dependencies: ["Notes"]),
    ],
    swiftLanguageModes: [.v5]
)
