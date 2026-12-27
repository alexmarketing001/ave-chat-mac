// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AveChatMac",
    platforms: [.macOS(.v14)],
    targets: [
        // 不带界面的部分：接口、消息解析、合并、轮询节奏。能单独测
        .target(name: "ChatCore"),
        .target(name: "AveChatUI", dependencies: ["ChatCore"], resources: [.copy("Resources/ave-logo.svg"), .copy("Resources/github-mark.svg"), .copy("Resources/claude-mark.svg")]),
        .executableTarget(name: "AveChat", dependencies: ["AveChatUI"]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore"]),
        .testTarget(name: "AveChatUITests", dependencies: ["AveChatUI"]),
    ],
    swiftLanguageModes: [.v5]
)
