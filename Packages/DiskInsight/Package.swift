// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiskInsight",
    platforms: [.macOS(.v15)],
    products: [.library(name: "DiskInsight", targets: ["DiskInsight"])],
    targets: [
        .target(name: "DiskInsight"),
        .testTarget(name: "DiskInsightTests", dependencies: ["DiskInsight"]),
    ],
    swiftLanguageModes: [.v6]
)
