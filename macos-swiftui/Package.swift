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
    dependencies: [
        .package(url: "https://github.com/Helms-AI/ferro-ui.git", revision: "d4effeb127ad0d6b619fdebb2a2c95e30be5d7fe"),
    ],
    targets: [
        .target(name: "FerroDiskIdentity"),
        .target(
            name: "FerroDiskScanner",
            dependencies: ["FerroDiskIdentity"]
        ),
        .target(
            name: "FerroDiskAcp",
            dependencies: ["FerroDiskIdentity"]
        ),
        .target(
            name: "FerroDiskSentinel",
            dependencies: ["FerroDiskIdentity", "FerroDiskScanner", "FerroDiskAcp"]
        ),
        .executableTarget(
            name: "FerroDiskSentinelDaemon",
            dependencies: ["FerroDiskIdentity", "FerroDiskSentinel", "FerroDiskScanner", "FerroDiskAcp"]
        ),
        .target(
            name: "FerroDiskIndexing",
            dependencies: ["FerroDiskIdentity", "FerroDiskScanner", "FerroDiskSentinel"]
        ),
        .executableTarget(
            name: "FerroDiskIndexer",
            dependencies: ["FerroDiskIndexing", "FerroDiskScanner", "FerroDiskSentinel"]
        ),
        .executableTarget(
            name: "FerroDiskMcp",
            dependencies: ["FerroDiskIdentity", "FerroDiskScanner", "FerroDiskAcp", "FerroDiskSentinel", "FerroDiskIndexing"]
        ),
        .executableTarget(
            name: "FerroDisk",
            dependencies: [
                "FerroDiskIdentity", "FerroDiskScanner", "FerroDiskAcp", "FerroDiskSentinel", "FerroDiskIndexing",
                .product(name: "FerroUIThemeKit", package: "ferro-ui"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(name: "FerroDiskIdentityTests", dependencies: ["FerroDiskIdentity"]),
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
            dependencies: ["FerroDiskSentinel", "FerroDiskScanner", "FerroDiskAcp", "FerroDiskIdentity"]
        ),
    ]
)
