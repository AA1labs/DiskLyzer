// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiskEngine",
    platforms: [.macOS(.v15)],
    products: [.library(name: "DiskEngine", targets: ["DiskEngine"])],
    targets: [
        .target(name: "CRemoveTree"),
        .target(name: "DiskEngine", dependencies: ["CRemoveTree"]),
        .testTarget(name: "DiskEngineTests", dependencies: ["DiskEngine"]),
    ]
)
