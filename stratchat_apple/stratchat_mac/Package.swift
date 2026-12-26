// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StratChatMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "StratChatMacApp", targets: ["StratChatMacApp"]),
    ],
    dependencies: [
        .package(path: "../stratchat_apple_shared"),
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui.git", from: "2.4.0"),
        .package(url: "https://github.com/onevcat/Kingfisher.git", from: "8.9.0"),
    ],
    targets: [
        .executableTarget(
            name: "StratChatMacApp",
            dependencies: [
                .product(name: "StratChatAppleShared", package: "stratchat_apple_shared"),
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
                .product(name: "Kingfisher", package: "Kingfisher"),
            ]
        ),
    ]
)
