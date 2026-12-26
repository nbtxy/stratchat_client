# StratChat Apple (iOS & macOS)

StratChat 的原生 Apple 客户端仓库，包含共享业务逻辑包、iOS（UIKit）与 macOS（SwiftUI）应用。

## 目录结构

- `stratchat_apple_shared/`：Swift 6 共享包，包含 C++ Core 桥接（`StratChatEngineBridge`）、全局状态管理（`StratChatStore`）、首屏内存缓存（`ConversationPages`）、媒体缓存与分段播放、ViewModels 以及多语言资源（`Resources/Localizable.xcstrings`）。
- `stratchat_ios/`：iOS 17+ 客户端（UIKit 纯代码布局，详见 [stratchat_ios/README.md](./stratchat_ios/README.md)）。
- `stratchat_mac/`：macOS 14+ 客户端（SwiftUI + SwiftPM / Xcode 工程）。

## 快速开始

### 1. 构建 C++ Core XCFramework

首次打开工程前，在工作区根目录构建 `StratChatCoreFFI.xcframework`：

```sh
bash ../sync-and-build-core.sh
```

### 2. 配置签名团队与包名

仓库已清空 `DEVELOPMENT_TEAM` 以便开源使用。在 Xcode 中打开 `StratChat.xcworkspace`（或各自的 `.xcodeproj`）：

- 在 **Signing & Capabilities** 中选择你自己的 Apple Development Team。
- 按需调整 Bundle Identifier（默认 iOS 为 `com.nbtxy.stratchat`，macOS 为 `app.stratchat.mac`），并与后端 Worker 的 `APPLE_TEAM_ID`、`IOS_BUNDLE_ID`、`MAC_BUNDLE_ID` 保持一致。

### 3. 命令行构建与测试

```sh
# 运行共享包单元测试
swift test --package-path stratchat_apple_shared

# 构建 macOS 客户端
swift build --package-path stratchat_mac

# 构建 iOS 模拟器目标（无需签名）
xcodebuild -project stratchat_ios/StratChatIOS.xcodeproj \
  -scheme StratChatIOS \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

## 多语言

所有界面文案均使用语义化英文 key，通过 `tr("...")` 读取 `stratchat_apple_shared/Sources/StratChatAppleShared/Resources/Localizable.xcstrings`，支持跟随系统、简体中文、繁体中文和英文。

## License

本项目基于 [MIT License](./LICENSE) 开源。
