// swift-tools-version:6.0
import PackageDescription

/// Calendars, reminders and contacts: what they are, where they are kept, and
/// how they are kept the same on a server.
let package = Package(
    name: "LarkspurData",
    products: [.library(name: "LarkspurData", targets: ["LarkspurData"]), .library(name: "LarkspurBooks", targets: ["LarkspurBooks"])],
    dependencies: [.package(name: "LarkspurKit", path: "../kit"), .package(name: "LarkspurSystem", path: "../system")],
    targets: [
        .target(name: "LarkspurData", dependencies: [.product(name: "LarkspurLanguage", package: "LarkspurKit")]),
        // For the apps: the books as they are now, and changing them.
        .target(name: "LarkspurBooks", dependencies: ["LarkspurData", "LarkspurKit", "LarkspurSystem"]),
        // Keeps them the same as on the servers, and tells what is due.
        .executableTarget(name: "larkspur-books", dependencies: ["LarkspurBooks"]),
        .testTarget(name: "LarkspurDataTests", dependencies: ["LarkspurData"]),
    ],
    swiftLanguageModes: [.v5]
)
