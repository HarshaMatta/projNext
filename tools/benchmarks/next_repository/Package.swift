// swift-tools-version: 6.1
import Foundation
import PackageDescription
let package = Package(name: "NextReleaseBenchmark", platforms: [.macOS(.v15)],
    dependencies: [.package(name: "NextStorage", path: ProcessInfo.processInfo.environment["NEXT_BENCH_STORAGE"] ?? "../../../Next/NextStorage")],
    targets: [.executableTarget(name: "Benchmark", dependencies: [
        .product(name: "NextStorage", package: "NextStorage"), .product(name: "NextDomain", package: "NextStorage")
    ])])
