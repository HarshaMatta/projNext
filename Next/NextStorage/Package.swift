// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "NextStorage",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "NextDomain", targets: ["NextDomain"]),
        .library(name: "NextStorage", targets: ["NextStorage"]),
    ],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.0")],
    targets: [
        .target(name: "NextDomain", resources: [.copy("Resources/PrivacyInfo.xcprivacy")]),
        .target(name: "NextStorage", dependencies: ["NextDomain", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "NextStorageTests", dependencies: ["NextDomain", "NextStorage", .product(name: "GRDB", package: "GRDB.swift")], resources: [.copy("Fixtures")]),
    ]
)
