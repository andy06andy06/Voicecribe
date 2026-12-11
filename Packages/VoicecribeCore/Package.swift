// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VoicecribeCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VoicecribeCore", targets: ["VoicecribeCore"])
    ],
    targets: [
        .target(
            name: "VoicecribeCore",
            // 簡轉繁資料（由 scripts/opencc/build_s2tw.py 產生）
            resources: [.copy("Text/s2tw.txt")]
        ),
        .testTarget(
            name: "VoicecribeCoreTests",
            dependencies: ["VoicecribeCore"],
            resources: [.copy("Resources/s2tw-golden.tsv")]
        )
    ]
)
