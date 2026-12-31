# KipDeck

[English](README.md) | 简体中文

一个面向 macOS 的原生 SwiftUI XBOX 与 PlayStation 5 串流客户端（非官方）。

> KipDeck 与 Microsoft、XBOX、Sony 无关。支持同一 Microsoft 账号下的 XBOX 主机串流
> （xHome），以及局域网内的 PlayStation 5 远程游玩（Remote Play，使用主机 IP 与 8 位
> 配对码配对）。不支持 xCloud 云游戏、PSN 远程串流与 PS4 / PS4 Pro 串流。Xbox One / One S / One X 尚未真机验证，详见已知限制。

## 功能

- **账号登录**：Microsoft 设备码授权，凭据保存在系统 Keychain，可自动登录已保存的账号
- **主机管理**：查看 XBOX 主机型号与状态，支持刷新、远程唤醒
- **xHome 串流**：16:9 可缩放窗口，硬件解码、音频、手柄输入与震动反馈
- **PlayStation 5 远程游玩**：局域网 PS5 配对（主机 IP + 8 位配对码）与 PSN 账号登录；支持 H.264 / H.265 / H.265 HDR 视频（H.264 可开启 HDR 色调映射）、可调最高码率、带丢包补偿的 Opus 音频、串流音量 / 音频输出设备切换与音频统计；支持 DualSense 触摸板、陀螺仪、自适应扳机，以及通过有线 DualSense USB 音频输出回放原始触觉 PCM，并支持自动重连与网络切换恢复
- **画面增强**：
  - MetalFX 超分辨率
  - 锐化（关闭 / 低 / 中 / 高）
  - HDR 色调映射（把 SDR 画面映射到 HDR 显示器亮度范围；未检测到 HDR 显示器时不可用，串流窗口移动到非 HDR 屏幕时自动暂停）
  - 帧生成（实验性；30→60 / 60→120，需设备支持 VideoToolbox 帧插值，60→120 还需要 119Hz 以上显示器）
- **串流设置**：
  - 视频编码：H264 / H265 / 自动
  - 最高码率：自动（30 Mbps）/ 10–80 Mbps
  - 默认串流画质：720p / 1080p / 1440p / 自动
  - 串流时开启主机电源（默认关闭；关闭时直接从待机状态串流）
- **串流内控制**：悬浮控制条、画面调整菜单、音频设置弹窗（音量与输出设备）、可切换的统计信息（左上角，含画面与音频指标）、手柄状态、只读键盘映射查看、`Esc` 断开
- **手柄与键盘**：支持系统 GameController 兼容手柄、震动测试、可编辑键盘映射；连接手柄后自动生效
- **界面**：原生 SwiftUI + Liquid Glass，支持明亮 / 暗黑 / 跟随系统主题，支持简体中文

## 系统要求

- macOS 26 及以上
- Apple Silicon（arm64）

> 构建需要 Xcode 27（Swift 6）以及
> [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

## 下载安装

1. 前往 [Releases](../../releases/latest) 下载最新的 `KipDeck-<版本号>.dmg`
2. 打开磁盘映像，把 `KipDeck.app` 拖到「应用程序」
3. 首次打开如果被 macOS 阻止，右键点击 App 选择「打开」，或到「系统设置 → 隐私与安全性」中允许打开

首次启动会请求「本地网络」权限，请允许，否则无法发现和连接主机。

使用前请确认 XBOX 已开启「远程功能」（设置 → 设备和连接 → 远程功能），并且主机与 KipDeck 登录的是同一个 Microsoft 账号。

## 从源码构建

```bash
git clone <你的仓库地址> KipDeck
cd KipDeck
brew install xcodegen
./scripts/build.sh
open dist/KipDeck.app
```

`scripts/build.sh` 会执行：

1. `./scripts/generate.sh` 生成 Xcode 工程（同级存在 `../KipControllerTester` 时用本地仓库，否则作为 Swift Package 从 GitHub 获取）
2. `xcodebuild` 构建 Release
3. 拷贝到 `dist/KipDeck.app`
4. 优先使用本机签名证书，找不到证书时回退为 ad-hoc 签名

也可以先执行 `./scripts/generate.sh`，然后用 Xcode 打开生成的 `KipDeck.xcodeproj` 运行。

可选环境变量：

- `KIPDECK_VERSION`：覆盖构建产物的版本号
- `KIPDECK_BUILD_NUMBER`：覆盖构建号
- `KIPDECK_SIGN_IDENTITY`：指定签名证书名称

### 开发预览

Debug 构建支持假数据预览，跳过登录和联网：

```bash
KIPDECK_MOCK_UI=1 ./build/DerivedData/Build/Products/Debug/KipDeck.app/Contents/MacOS/KipDeck
# 可选：KIPDECK_MOCK_PAGE=settings-general|settings-streaming|settings-controller|settings-about
```

## 目录结构

```
KipDeck/
├─ project.yml                      # XcodeGen 工程定义
├─ Sources/KipDeck/
│  ├─ App/                          # AppModel、设置、账号与 HDR 检测
│  ├─ Stream/                       # StreamSession、视频宿主、键盘映射
│  └─ Views/                        # 登录、主机、串流、设置、统计等
├─ Resources/                       # Info.plist、AppIcon
├─ Vendor/StarfoldPackages/         # XboxKit + StreamKit（MIT，含 KipDeck 修改）
├─ scripts/build.sh                 # 构建与签名
├─ scripts/release.sh               # 升级版本、更新 changelog、打标签并推送
├─ CHANGELOG.md                     # 更新日志
├─ .github/workflows/release.yml    # 推送 v* 标签时自动构建并发布 Release
└─ docs/                            # 设计素材与截图
```

## 发布版本

推送形如 `v*` 的标签后，GitHub Actions 会自动构建 App、打包 DMG 并生成校验文件，然后创建 GitHub Release：

```bash
./scripts/release.sh prepare patch   # 或 minor / major；更新版本号和 CHANGELOG
# 编辑 CHANGELOG.md
./scripts/release.sh publish         # 提交、打 vX.Y.Z 标签并推送分支和标签
```

也可以在 GitHub 页面手动创建 Release 并上传本地构建的 DMG。

## 已知限制

- XBOX 串流仅支持同一 Microsoft 账号下的主机（xHome）；PlayStation 串流仅支持局域网内的 PS5
- 不支持 PS4 / PS4 Pro 串流；同时暂不支持 PSN 远程串流、xCloud、多账号切换、录制与画中画
- Xbox One / One S / One X 尚未真机验证；对这些主机串流时会自动使用 H.264，并将请求画质限制在 1080p
- HDR 色调映射是把 SDR 画面映射到 HDR 显示器亮度范围，不是原生 HDR 串流
- 帧生成是实验性功能，会增加输入延迟，且 10-bit HDR / 大于 2560×1440 的流可能无法插帧
- PS5 原始触觉回放需要有线 DualSense，并在「音频 MIDI 设置」中把其 USB 音频设备配置为四声道；否则会自动回退到手柄震动

## 参与贡献

欢迎提交 Issue 和 Pull Request，提交前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [AGENTS.md](AGENTS.md)。

## 致谢与许可

- 串流协议与渲染基于 [Starfold](https://github.com/JarvanSun/Starfold) 的 `XboxKit` / `StreamKit`（MIT License，Copyright Jiawen Sun），本项目在 `Vendor/StarfoldPackages/` 中携带了带有本地修改的版本
- WebRTC 来自 [LiveKit WebRTC](https://github.com/livekit/webrtc-xcframework)
- 完整第三方声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

本项目以 [GNU Affero General Public License v3.0](LICENSE) 开源。
较早发布的版本曾使用 MIT License；自此之后的版本均按 AGPL-3.0 授权。修改并分发本项目时，需要以相同许可证提供对应源码。