// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FerroDisk",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "FerroDisk", targets: ["FerroDisk"]),
        .executable(name: "ferrodisk-mcp", targets: ["FerroDiskMcp"]),
        .executable(name: "ferrodisk-sentinel", targets: ["FerroDiskSentinelDaemon"]),
        .executable(name: "ferrodisk-indexer", targets: ["FerroDiskIndexer"]),
        .library(name: "FerroDiskScanner", targets: ["FerroDiskScanner"]),
        .library(name: "FerroDiskAcp", targets: ["FerroDiskAcp"]),
        .library(name: "FerroDiskSentinel", targets: ["FerroDiskSentinel"]),
    ],
    targets: [
        .target(
            name: "FerroDiskScanner"
        ),
        .target(
            name: "FerroDiskAcp"
        ),
        .target(
            name: "FerroDiskSentinel",
            dependencies: ["FerroDiskScanner", "FerroDiskAcp"]
        ),
        .executableTarget(
            name: "FerroDiskSentinelDaemon",
            dependencies: ["FerroDiskSentinel", "FerroDiskScanner", "FerroDiskAcp"]
        ),
        .target(
            name: "FerroDiskIndexing",
            dependencies: ["FerroDiskScanner", "FerroDiskSentinel"]
        ),
        .executableTarget(
            name: "FerroDiskIndexer",
            dependencies: ["FerroDiskIndexing", "FerroDiskScanner", "FerroDiskSentinel"]
        ),
        .executableTarget(
            name: "FerroDiskMcp",
            dependencies: ["FerroDiskScanner", "FerroDiskAcp", "FerroDiskSentinel", "FerroDiskIndexing"]
        ),
        .executableTarget(
            name: "FerroDisk",
            dependencies: ["FerroDiskScanner", "FerroDiskAcp", "FerroDiskSentinel", "FerroDiskIndexing"],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "FerroDiskTests",
            dependencies: ["FerroDisk"]
        ),
        .testTarget(
            name: "FerroDiskScannerTests",
            dependencies: ["FerroDiskScanner"]
        ),
        .testTarget(
            name: "FerroDiskIndexingTests",
            dependencies: ["FerroDiskIndexing", "FerroDiskScanner", "FerroDiskSentinel"]
        ),
        .testTarget(
            name: "FerroDiskAcpTests",
            dependencies: ["FerroDiskAcp", "FerroDiskScanner"]
        ),
        .testTarget(
            name: "FerroDiskSentinelTests",
            dependencies: ["FerroDiskSentinel", "FerroDiskScanner", "FerroDiskAcp"]
        ),
    ]
)
