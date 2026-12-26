# StratChat iOS

iOS 17 及以上，Swift 6，UIKit 纯代码布局。打开 `StratChatIOS.xcodeproj`，选择 `StratChatIOS`。首次构建前在工作区根目录执行 `bash sync-and-build-core.sh` 生成本地 XCFramework。

- `AppDelegate` 创建应用环境并接收 APNs 事件，`SceneDelegate` 管理窗口、前后台状态和链接。
- `App` 中的 `RootViewController` 观察登录状态，切换登录、完善资料和主界面。登录后只有一个主导航栈，根页面是 MainTabBarController，直接承载消息、联系人和我的三个首页。详情页由共用的 Router 推入主栈，返回首页时底栏随页面恢复。
- `Services` 通过 `AppEnvironment` 提供共享的 `StratChatStore`。消息存储、同步和重试使用 C++ Core。
- `Common` 包含 Router、UIKit 组件和设计样式。`Business` 按登录、会话、聊天、联系人和个人中心拆分。
- `stratchat_apple_shared` 提供共享模型、状态、语言资源、文件传输和原生桥接。macOS 的视图位于 `stratchat_mac`。

## 通讯录

「联系人」标签打开通讯录。好友按姓名拼音分组，非字母开头的名称排在末尾的 # 组。搜索框仅在已有联系人中匹配昵称、邮箱、拼音和首字母。「好友申请」管理收到和发出的申请。右上角保留扫码和添加好友两个按钮。「添加好友」页也支持扫码或输入完整邮箱。创建群聊请从「消息 → 新建会话」进入。

联系人分组和检索由共享包的 `ContactDirectory` 处理，好友列表变化时由 `ContactsViewModel` 更新索引。通讯录、好友申请和添加好友页面使用同一个主导航栈。

## 语言

在「我的 → 语言」选择跟随系统、简体中文、繁體中文或 English。偏好保存在设备上。iOS 和 macOS 通过 `tr` 读取共享包的 `Resources/Localizable.xcstrings`。翻译中的 `%@` 由客户端替换为原始参数。系统权限说明由两个应用目标共用的 `InfoPlist.xcstrings` 提供，显示语言由系统决定。

## 模拟器 UI 测试

使用未登录的 iPhone 模拟器。相册中需要至少一张测试图片。测试用例会创建临时账号和群聊，验证好友申请、拼音搜索、消息、头像、语言切换、重启偏好和退出登录。测试使用本机 8795 端口，日常开发服务不受影响。

在 Web 工程 `stratchat` 目录中准备本地 `.dev.vars`，留空邮件、推送及 R2 凭据并设置 `DEV_EXPOSE_OTP=1`。运行以下命令启动隔离服务，再在 Xcode 按 ⌘U。

```sh
npm run build
state=$(mktemp -d)
npx wrangler d1 migrations apply DB --local --force --persist-to "$state"
npx wrangler dev --local --ip 127.0.0.1 --port 8795 --persist-to "$state"
```
