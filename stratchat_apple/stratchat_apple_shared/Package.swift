// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StratChatAppleShared",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "StratChatAppleShared",
            targets: ["StratChatAppleShared"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/kishikawakatsumi/KeychainAccess.git", from: "4.2.2"),
    ],
    targets: [
        .testTarget(name: "StratChatAppleSharedTests", dependencies: ["StratChatAppleShared"]),
        .binaryTarget(
            name: "StratChatCoreFFI",
            path: "../../stratchat_core/build/apple/StratChatCoreFFI.xcframework"
        ),
        .target(
            name: "StratChatAppleShared",
            dependencies: [
                "StratChatCoreFFI",
                .product(name: "KeychainAccess", package: "KeychainAccess"),
            ],
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedFramework("Security"),
                .linkedFramework("Foundation"),
            ]
        ),
    ]
)
