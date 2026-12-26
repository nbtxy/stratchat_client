# StratChat Core

StratChat 的跨平台 C++20 核心同步引擎，通过 C11 FFI（`include/stratchat/stratchat.h`）为 iOS、macOS 及 CLI 客户端提供一致的本地存储、消息同步与实时通信能力。

## 架构概览

- **双执行器模型**（`src/engine/`）：
  - `executor_`（本地状态与命令队列）：处理无阻塞本地操作（打开会话、SQLite 缓存读取、乐观消息写入、WebSocket 帧入库与快照下发）。
  - `sync_executor_`（网络同步队列）：串行执行阻塞 HTTP 请求（Token 刷新、好友与会话同步、历史消息分页、消息发送与群管理操作），避免冷启动或弱网阻塞本地交互。
- **本地持久化**（`src/storage/`）：基于 SQLite WAL 模式存储会话、消息与元数据，支持按 `seq` 连续区间校验、发送重试与离线恢复。
- **网络层**（`src/net/`）：基于 `ixwebsocket` 实现线程安全的 HTTP 客户端与双通道 WebSocket（全局收件箱 + 当前活跃会话）。
- **C11 ABI**（`src/ffi/`）：向 Swift / 其他原生语言暴露稳定的 C 接口与事件回调。

## 构建与测试

依赖：CMake ≥ 3.20、C++20 编译器（macOS Xcode Command Line Tools）。

```sh
# 1. 配置并构建 macOS Debug + 单元测试
cmake --preset macos-debug -S .
cmake --build build/macos-debug -j

# 2. 运行 Catch2 单元测试
ctest --test-dir build/macos-debug --output-on-failure

# 3. 为 Apple 端生成多架构 XCFramework（macOS + iOS 真机 + iOS 模拟器）
bash bindings/apple/build-xcframework.sh
```

生成的 `build/apple/StratChatCoreFFI.xcframework` 由同级仓库 `stratchat_apple` 直接引用。

## License

本项目基于 [MIT License](./LICENSE) 开源。
