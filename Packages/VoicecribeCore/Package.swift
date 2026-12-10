// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VoicecribeCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VoicecribeCore", targets: ["VoicecribeCore"])
    ],
    targets: [
        .target(name: "VoicecribeCore"),
        .testTarget(name: "VoicecribeCoreTests", dependencies: ["VoicecribeCore"])
    ]
)
