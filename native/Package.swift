// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "HikingCore",
    platforms: [.iOS(.v17), .watchOS(.v8), .macOS(.v13)],
    products: [
        .library(name: "HikingCore", targets: ["HikingCore"]),
        .library(name: "HikingOfflineMaps", targets: ["HikingOfflineMaps"]),
        .library(name: "HikingLLM", targets: ["HikingLLM"]),
        .library(name: "HikingWatchMaps", targets: ["HikingWatchMaps"])
    ],
    targets: [
        .target(name: "HikingCore", resources: [.process("Resources")]),
        .target(name: "HikingOfflineMaps", resources: [.copy("OfflineTerrain")]),
        .target(name: "HikingWatchMaps", resources: [.process("Resources")]),
        .binaryTarget(name: "llama", path: "Vendor/llama.xcframework"),
        .systemLibrary(name: "CSQLite"),
        .target(name: "HikingLLM", dependencies: ["HikingCore", "llama", "CSQLite"], resources: [.copy("Models"), .copy("Resources")]),
        .executableTarget(name: "QwenSmoke", dependencies: ["HikingLLM", "HikingCore"]),
        .testTarget(name: "HikingLLMTests", dependencies: ["HikingLLM", "HikingCore"]),
        .testTarget(name: "HikingCoreTests", dependencies: ["HikingCore", "HikingOfflineMaps", "HikingWatchMaps"])
    ]
)
