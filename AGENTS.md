# KipDeck — AI 协作规范

本文件约束在本仓库内工作的 AI Agent（包括豆包工作、Codex、Claude Code、Cursor 等）。

## 项目概况

- macOS 26+ / arm64 / Swift 6 的 SwiftUI 非官方 XBOX（xHome）与 PlayStation 5（局域网 Remote Play）串流客户端。
- 工程由 XcodeGen 生成：`project.yml` → `KipDeck.xcodeproj`，Bundle ID `com.kipbase.KipDeck`，显示名 `KipDeck`，版本 `0.1.0`。
- 依赖在 `Vendor/StarfoldPackages/`（`XboxKit` 负责认证、主机列表、GSSV 会话；`StreamKit` 负责 WebRTC、解码、输入），来源为 Starfold（MIT）；PlayStation Remote Play 由 `Packages/PSKit/` 纯 Swift 实现（不引入 Chiaki C 核心、FFmpeg/OpenSSL 等 C 依赖或桥接头文件）。
- 内置手柄测试工具是远程 Swift Package（产物 `KipControllerTesterCore` / `KipControllerTesterUI`，独立仓库 `kipbase/KipControllerTester` 的 `main` 分支）；`project.yml` 通过环境变量 `${KIP_CONTROLLER_TESTER_URL}` 指定包地址，由 `./scripts/generate.sh` 自动注入（`build.sh` 内部调用它）：同级存在本地仓库时用 `file://` 引用本地 `main`（注意本地改动需先 commit 才会被带上），否则用 GitHub 远程地址（所以只拉 KipDeck、没有 tester 仓库也能打包）。不要直接裸跑 `xcodegen generate`（缺少该环境变量时包地址无效），需要重新生成工程请用 `./scripts/generate.sh`。`KipDeck.xcodeproj` 是生成物，不纳入 git 跟踪。输入桥接在 `Sources/KipDeck/Controller/ControllerHubInputProvider.swift`，不抢 `GCController.valueChangedHandler`。
- 当前支持 XBOX xHome 串流与 PS5 局域网 Remote Play（PSN 登录、手动 IP + 8 位配对码）；明确不支持 PS4 / PS4 Pro 串流（无真机验证条件，不再作为待实现功能），暂不支持 PSN 远程串流与 xCloud。Xbox One / One S / One X 尚未真机验证，串流时会自动回退为 H.264 且请求画质上限 1080p。设置里的 PlayStation 页签包含 PlayStation 编码 / HDR / HDR 色调映射 / 最高码率与默认画质设置。
- 新增功能时的参考优先级：**优先看 `Vendor/StarfoldPackages`（XboxKit / StreamKit）与 `Packages/PSKit` 已经实现或预留的能力**；没有覆盖的部分可参考社区项目（如 Geocld/XStreaming、Chiaki-ng），协议层细节以官方公告/文档为准。

## 常用命令

```bash
# Release 构建 + 签名（输出 dist/KipDeck.app，不再打 zip）
./scripts/build.sh

# Debug 构建
xcodebuild -project KipDeck.xcodeproj -scheme KipDeck -configuration Debug \
  -derivedDataPath build/DerivedData \
  -clonedSourcePackagesDirPath build/SourcePackages build

# 预览模式（假数据，不读 Keychain，不联网）
open --env KIPDECK_MOCK_UI=1 --env KIPDECK_MOCK_PAGE=settings-general \
  build/DerivedData/Build/Products/Debug/KipDeck.app

# 可选页面：settings-general / settings-streaming / settings-controller / settings-about
# 不传 KIPDECK_MOCK_PAGE 则进入主机列表（5 台模拟主机）
```

改完 UI 后：构建 Debug，用预览模式把 app 拉起来让用户自己看，**不需要截图发给用户**。用户实际验收直接用 `dist/KipDeck.app`（**不要再压缩成 zip 交付**），需要时重新执行 `./scripts/build.sh`。

## UI 规范（重要）

- **保持原生 SwiftUI 风格**：优先使用原生控件（`Picker(.segmented)`、`Picker(.menu)`、`Toggle(.switch)`、`ProgressView`、`AsyncImage` 等）及其默认交互与外观；不要为了"好看"用一堆自定义 Button/ZStack 仿造原生控件。
- **设置选项的控件样式**：2–4 个选项用分段（tab）样式（原生 `Picker(.segmented)`，含 4 个选项时同样用分段）；4 个以上选项用下拉菜单样式（原生 `Picker(.menu)`）。
- **不要给原生控件硬套固定宽度**：原生 `Picker` 用 `.fixedSize()` / 固有尺寸，让 HStack 的尾部对齐自然生效，这样下拉框、分段控件、开关的右边缘能对齐在同一条线。只有确实需要时才固定宽度。
- **颜色只能使用 `Theme.swift` 里的自适应语义色**（`appBackground`、`appSidebar`、`appCard`、`appStroke`、`appFill*`、`appText*`、`appTab*`、`appAccentText`、`appErrorText` 等），禁止在视图里新写死 `.white.opacity(...)` / `Color(white:)` / `.black` 等深浅模式单一颜色（串流画面上的悬浮控制条除外，它刻意保持深色）。
- **任何界面改动都要同时适配明亮 / 暗黑 / 跟随系统**。主题切换统一由 `RootView.applyAppearance()` 设置 `NSApp.appearance` 与窗口 `appearance` 驱动（`.system` 时为 `nil`），默认跟随系统。不要回退到 `.preferredColorScheme`：它在切回「跟随系统」时不会立即刷新，要等窗口重新激活。
- 卡片：使用 `.cardBackground(cornerRadius:)`（设置卡片 14，主机卡片 16）；设置页左右留白 36、标题 28pt bold；设置项标签用 `appTextPrimary`，说明文字用 `appTextSecondary` / `appTextTertiary`。
- 界面文案中的品牌名一律写全大写 **XBOX**（如「连接你的 XBOX」「XBOX 手柄」）；代码标识符（`XboxKit`、`XboxAccount`、`XboxGlyph`、`XboxSeriesX` 等）保持原样，不要改。
- 设置页「串流」里的平台选项卡是浏览器式标签：等宽占满整行、顶部圆角、底部有基线。「默认串流画质」按平台分别存储（`xboxDefaultQuality` / `playStationDefaultQuality`），不在「通用」里；PlayStation 标签还包含编码、HDR、HDR 色调映射与最高码率。
- 设置项应真实生效，不要放纯展示、无实际功能的开关或控件。
- 某个设置项的解释 / 补充说明小字，必须放在对应设置项所在的 `SettingsCard` 卡片内部（该项下方、卡片内边距之内），不要单独放在卡片外面。
- 「退出时断开串流」目前只做了 XBOX 的实现（`AppDelegate.applicationShouldTerminate` → `StreamSession.stop()` → `StreamKit` 的 `StreamController.stop()` → `gssvSession.stop()`）；用户明确要求暂不改它。

## 窗口与布局（踩过的坑）

- **绝对不要设置 `window.contentAspectRatio` 或 `window.aspectRatio`**（哪怕是 `.zero`）：在 macOS 26 上会导致窗口无法拖动缩放。主窗口最小 1000×660，串流窗口最小 960×540，可自由缩放。
- 开始串流时打开独立 AppKit `NSWindow`（`StreamWindowController` + `StreamWindowView`），主窗口保留主机列表；保持单路会话，关闭串流窗口即断开当前串流。
- 主窗口侧栏固定宽 226；设置条目宽度随窗口伸缩，不要再加 `maxWidth: 760` 之类的限制。
- 主机列表为 `LazyVGrid` 自适应列（最小 272、最大 320、间距 16），卡片内图片高 172。

## 资源与图片

- App 图标：`Resources/Assets.xcassets/AppIcon.appiconset`；关于页/启动页小图标用 `AppIconMark`。
- 侧栏「主机」图标是自绘显示器 `MonitorGlyph`（template 图）；登录页是 `XboxGlyph`。
- 主机外观图：`ConsoleXSX`、`ConsoleXSS`、`ConsoleOneX`、`ConsoleOneS`、`ConsoleOne` 均为透明 PNG，`ConsoleDeviceArt` 按 `consoleType` 选图。新增主机型号时同步补 imageset 和映射。
- 替换图片前检查尺寸、透明通道（alpha）与清晰度，避免把棋盘格假透明图直接放进去。

## 账号、签名与安全

- 登录凭据存 Keychain（service 为 `com.kipbase.KipDeck.accounts`，PSKit 为 `com.kipbase.KipDeck.pskit.accounts` / `com.kipbase.KipDeck.pskit.consoles`）。不要主动读取或删除用户的 Keychain 条目。
- Debug 与 Release 统一使用 Apple Development 开发证书签名（Team ID `X8G48KZ7CG`，`project.yml` 里的 `CODE_SIGN_IDENTITY` / `DEVELOPMENT_TEAM`），本地重新编译后签名指纹保持稳定，Keychain 不会每次重新授权。
- 头像通过 `XboxLiveClient.profile()` 读取 `GameDisplayPicRaw`，并按 XUID 缓存在 UserDefaults（`profile.avatarURLs`）。

## 发布与 Push 流程（重要）

- 每次用户让助手 push 代码时，**必须先询问用户本次要升级大版本（major）、中版本（minor）还是小版本（patch）**，不要自行决定。
- 用户选择后执行 `./scripts/release.sh prepare <major|minor|patch>`，脚本会更新 `project.yml` 版本号并插入 `CHANGELOG.md` 新版本段落。
- 然后根据本次改动补全 `CHANGELOG.md` 对应版本的内容（英文、每条面向用户，删除未使用的分类和所有 `TODO` 占位符）。
- 确认 changelog 完整后执行 `./scripts/release.sh publish`，脚本会提交、创建 `vX.Y.Z` 标签并推送分支和标签；标签推送会触发 GitHub Actions 构建并发布 Release。
- 推送前确保仓库已配置 `origin` 远程；如没有，先提示用户创建远程仓库，不要伪造远程地址。

## README 语言同步（重要）

- `README.md` 是英文主 README，顶部必须有简体中文链接 `README.zh-CN.md`；`README.zh-CN.md` 顶部必须有 English 链接。
- 以后修改 README 内容时必须同步更新 `README.md` 和 `README.zh-CN.md`，保持两份内容一致。

## 协作偏好

- 修改后简述改了什么即可；默认不贴代码 diff，除非用户要求。
- 做完直接给出可用的结果（重新打包 / 拉起来预览），不要每步都停下来等确认。
- 涉及删除、清理系统或用户文件的操作，先列出清单让用户确认。