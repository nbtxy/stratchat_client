# StratChat Client

StratChat 的跨平台客户端仓库，包含 C++20 同步引擎与原生客户端实现。服务端与 Web 客户端位于同级仓库 `stratchat`。

## 目录结构

- `stratchat_core/`：C++20 核心同步引擎（双执行器 + 持久化 Outbox + SQLite WAL + C11 FFI），详见 [stratchat_core/README.md](./stratchat_core/README.md)。
- `stratchat_apple/`：Apple 原生客户端（`stratchat_apple_shared`、`stratchat_ios`、`stratchat_mac`），详见 [stratchat_apple/README.md](./stratchat_apple/README.md)。
- `stratchat_android/`、`stratchat_win_linux/`：预留的 Android / Windows / Linux 客户端目录。
- `assets/`：品牌与图标资源。
- `sync-and-build-core.sh`：一键构建并测试 C++ Core、生成 `StratChatCoreFFI.xcframework` 并验证 macOS 构建。

## 快速开始

```sh
# 1. 构建 C++ Core、跑单测、生成 Apple XCFramework 并验证 macOS 客户端
bash sync-and-build-core.sh

# 2. 运行 Apple 共享包单元测试
swift test --package-path stratchat_apple/stratchat_apple_shared
```

在 Xcode 中打开 `stratchat_apple/StratChat.xcworkspace`，在 **Signing & Capabilities** 中选择你自己的 Apple Development Team 即可运行 iOS 或 macOS 客户端。

## License

本项目基于 [MIT License](./LICENSE) 开源。
