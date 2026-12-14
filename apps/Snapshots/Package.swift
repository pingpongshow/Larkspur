// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Snapshots",
    dependencies: [.package(name: "LarkspurKit", path: "../../kit"), .package(name: "LarkspurSystem", path: "../../system"), .package(name: "Installer", path: "../Installer")],
    targets: [
        // What the window and the part with the administrator's rights both know.
        .target(name: "SnapshotWork", dependencies: [.product(name: "InstallWork", package: "Installer")]),
        .executableTarget(name: "larkspur-snapshots", dependencies: ["SnapshotWork"]),
        .executableTarget(name: "larkspur-snapshots-test", dependencies: ["SnapshotWork"]),
        .executableTarget(name: "Snapshots", dependencies: ["SnapshotWork", "LarkspurKit", "LarkspurSystem"]),
        .testTarget(name: "SnapshotTests", dependencies: ["SnapshotWork"]),
    ],
    swiftLanguageModes: [.v5]
)
