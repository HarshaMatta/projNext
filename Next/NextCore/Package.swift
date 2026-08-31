// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "NextCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "NextCore", targets: ["NextCore"])
    ],
    targets: [
        .target(name: "NextCore"),
        .testTarget(name: "NextCoreTests", dependencies: ["NextCore"])
    ]
)
