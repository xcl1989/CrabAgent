// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CrabAgentCore",
    defaultLocalization: "zh-Hans",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "AgentCore", targets: ["AgentCore"]),
        .library(name: "ProviderKit", targets: ["ProviderKit"]),
        .library(name: "ContextLayer", targets: ["ContextLayer"]),
        .library(name: "WorkStore", targets: ["WorkStore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
    ],
    targets: [
        .target(
            name: "AgentCore",
            dependencies: ["ContextLayer", "ProviderKit", "WorkStore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "AgentCoreTests",
            dependencies: ["AgentCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "ProviderKit",
            dependencies: ["WorkStore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ProviderKitTests",
            dependencies: ["ProviderKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "ContextLayer",
            dependencies: ["WorkStore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ContextLayerTests",
            dependencies: ["ContextLayer"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "WorkStore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift", condition: .when(platforms: [.iOS, .macOS])),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "WorkStoreTests",
            dependencies: ["WorkStore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
