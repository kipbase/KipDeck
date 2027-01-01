import Foundation
import KipControllerTesterCore
import StreamKit
import SwiftUI

/// Concrete UI language after resolving `.automatic` against the system language.
enum ResolvedAppLanguage: String, Sendable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"
}

extension AppLanguage {
    /// Maps KipDeck's language setting onto the embedded KipControllerTester's selector.
    var testerLanguage: KipControllerTesterCore.AppLanguage {
        switch self {
        case .automatic: .system
        case .simplifiedChinese: .simplifiedChinese
        case .english: .english
        }
    }

    var resolved: ResolvedAppLanguage {
        switch self {
        case .automatic:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh") ? .simplifiedChinese : .english
        case .simplifiedChinese:
            return .simplifiedChinese
        case .english:
            return .english
        }
    }
}

/// Lightweight runtime localization. Source strings are Simplified Chinese and
/// the English table maps them to English at display time, so switching the
/// language in Settings updates the whole UI without restarting the app.
struct AppLocalization: Equatable, Sendable {
    let language: ResolvedAppLanguage

    init(language: ResolvedAppLanguage = AppLanguage.automatic.resolved) {
        self.language = language
    }

    var locale: Locale {
        Locale(identifier: language.rawValue)
    }

    func t(_ key: String) -> String {
        guard language == .english else { return key }
        return Self.english[key] ?? key
    }

    /// Format a localized template. All placeholders use `%@` so both languages
    /// can safely pass pre-formatted strings (numbers, names, etc.).
    func f(_ key: String, _ arguments: String...) -> String {
        String(format: t(key), locale: locale, arguments: arguments)
    }

    func title(for language: AppLanguage) -> String {
        switch language {
        case .automatic:
            return self.language == .english ? "Default" : "默认"
        case .simplifiedChinese:
            return "简体中文"
        case .english:
            return "English"
        }
    }

    func title(for stage: StreamStartupStage) -> String {
        switch stage {
        case .preparingConnection: t("准备 WebRTC 连接")
        case .requestingSession: t("申请主机串流会话")
        case .exchangingSDP: t("交换 SDP")
        case .collectingCandidates: t("收集本地网络候选")
        case .exchangingICE: t("交换 ICE 候选")
        case .connectingICE: t("建立 ICE 连接")
        case .waitingForMedia: t("等待媒体轨道")
        case .waitingForFirstFrame: t("等待首帧画面")
        }
    }

    func title(for tab: SettingsTab) -> String {
        switch tab {
        case .general: t("通用")
        case .streaming: t("串流")
        case .controller: t("手柄")
        case .about: t("关于")
        }
    }

    func title(for theme: AppTheme) -> String {
        switch theme {
        case .system: t("跟随系统")
        case .light: t("明亮")
        case .dark: t("暗黑")
        }
    }

    func title(for option: ConsoleQualityOption) -> String {
        switch option {
        case .automatic: t("自动")
        case .p720, .p1080, .p1440: option.rawValue
        }
    }

    func title(for codec: XboxCodecPreference) -> String {
        switch codec {
        case .h264: "H264"
        case .h265: "H265"
        case .automatic: t("自动")
        }
    }

    func title(for codec: PlayStationCodecPreference) -> String {
        switch codec {
        case .h264: "H264"
        case .h265: "H265"
        case .automatic: t("自动")
        }
    }

    func title(for bitrate: ConsoleBitrateOption) -> String {
        switch bitrate {
        case .automatic:
            return f("自动（%@ Mbps）", String(ConsoleBitrateOption.automaticBitrateMbps))
        default:
            return "\(bitrate.rawValue) Mbps"
        }
    }

    func title(for level: SharpeningLevel) -> String {
        switch level {
        case .off:
            return language == .english ? "Off" : "关闭"
        case .low:
            return language == .english ? "Low" : "低"
        case .medium:
            return language == .english ? "Medium" : "中"
        case .high:
            return language == .english ? "High" : "高"
        }
    }

    var statsCodecLabel: String {
        language == .english ? "Codec" : "编码"
    }

    var closeButtonTitle: String {
        language == .english ? "Close" : "关闭"
    }

    private static let english: [String: String] = [
        // MARK: Navigation / settings tabs
        "主机": "Consoles",
        "设置": "Settings",
        "通用": "General",
        "串流": "Streaming",
        "手柄": "Controllers",
        "关于": "About",

        // MARK: Common actions
        "取消": "Cancel",
        "确认": "Confirm",
        "重试": "Retry",
        "刷新": "Refresh",
        "好": "OK",
        "自动": "Auto",
        "关闭": "Close",
        "高": "High",

        // MARK: Settings header / reset
        "恢复默认设置": "Reset to Defaults",
        "恢复默认设置？": "Reset to Defaults?",
        "恢复默认": "Reset",
        "将把「%@」页面的设置恢复为默认值，不会影响其他页面。": "Reset the settings on the “%@” page to their defaults? Other pages will not be affected.",
        "此设置已从默认值修改": "Modified from default",
        "已修改": "Modified",

        // MARK: General settings
        "外观": "Appearance",
        "应用语言": "App Language",
        "主题": "Theme",
        "跟随系统": "System",
        "明亮": "Light",
        "暗黑": "Dark",
        "退出时断开串流": "Disconnect when quitting",

        // MARK: Streaming settings
        "MetalFX 超分辨率": "MetalFX Upscaling",
        "使用 MetalFX 将串流画面放大到窗口分辨率；设备不支持时自动回退，XBOX 和 PlayStation 通用。": "Upscale the stream to the window resolution with MetalFX. Falls back automatically if unsupported. Shared by XBOX and PlayStation.",
        "锐化": "Sharpening",
        "找回视频压缩损失的细节。": "Recover fine detail lost to video compression.",
        "帧生成（实验性）": "Frame Generation (Experimental)",
        "开启后会把 30/60fps 画面补到 60/120fps，具体以实际效果为准，并会增加输入延迟。": "Interpolates 30/60fps content up to 60/120fps. Actual results may vary, and input latency will increase.",
        "编码": "Encoding",
        "视频编码": "Video Codec",
        "最高码率": "Maximum Bitrate",
        "自动（%@ Mbps）": "Auto (%@ Mbps)",
        "远程注册": "Remote Register",
        "正在远程注册…": "Registering remotely…",
        "PSN 账号下的主机可直接远程注册，无需 8 位配对码；也可以填入局域网 IP 使用本地配对。": "Consoles on your PSN account can be registered remotely without an 8-digit PIN. You can also enter a LAN IP for local pairing.",
        "画质": "Quality",
        "默认串流画质": "Default Stream Quality",
        "自动：由主机根据机型和显示输出决定分辨率。XBOX Series X|S 最高 1440p（主机显示输出设为 1440p 或 4K UHD 时），XBOX One 系列最高 1080p。": "Auto: the console chooses the resolution based on its model and display output. XBOX Series X|S supports up to 1440p (when the console display output is set to 1440p or 4K UHD); XBOX One supports up to 1080p.",
        "HDR 色调映射": "HDR Tone Mapping",
        "把 XBOX 的 SDR 画面映射到显示器 HDR 亮度范围，高光更亮。这是本地转换，不是原生 HDR。": "Maps the XBOX SDR picture into the display's HDR brightness range for brighter highlights. This is a local conversion, not native HDR.",
        "仅在 H.265 生效。开启后由主机发送原生 HDR 画面。": "Only applies to H.265. When enabled, the console sends a native HDR picture.",
        "仅在 H.264 生效。把 PlayStation 的 SDR 画面映射到显示器 HDR 亮度范围，高光更亮。这是本地转换，不是原生 HDR。": "Only applies to H.264. Maps the PlayStation SDR picture into the display's HDR brightness range for brighter highlights. This is a local conversion, not native HDR.",
        "仅在 H.264 生效。未检测到支持 HDR 的显示器，暂不可用。": "Only applies to H.264. No HDR-capable display detected. Currently unavailable.",
        "未检测到支持 HDR 的显示器，暂不可用。": "No HDR-capable display detected. Currently unavailable.",
        "串流时开启主机电源": "Power On Console While Streaming",
        "关闭时直接从待机状态串流，主机电源灯不亮；开启后会先彻底开机再串流，并可能唤醒显示器。": "When off, KipDeck streams directly from standby without turning on the console's power light. When on, KipDeck fully powers on the console before streaming, which may wake the display.",

        // MARK: Controller settings
        "震动反馈": "Rumble Feedback",
        "开启键盘映射": "Enable Keyboard Mapping",
        "编辑映射": "Edit Mapping",
        "已连接的手柄": "Connected Controllers",
        "未检测到手柄。连接 XBOX 手柄或其他受支持的手柄后会自动出现在这里。": "No controllers detected. Connect an XBOX or other supported controller and it will appear here automatically.",
        "玩家 %@": "Player %@",
        "测试振动": "Test Rumble",

        // MARK: About
        "版本 %@": "Version %@",
        "非官方 XBOX 串流客户端，与 Microsoft、XBOX 无关。": "An unofficial XBOX streaming client. Not affiliated with Microsoft or XBOX.",
        "当前支持同一 Microsoft 账号下的 XBOX 主机串流（xHome），以及 PlayStation 5 局域网远程游玩（Remote Play）；不支持 PS4（含 PS4 Pro）、XBOX Cloud Gaming（xCloud）与 PSN 远程串流。": "This version supports XBOX console streaming (xHome) under the same Microsoft account and PlayStation 5 Remote Play on the local network. PS4 (including PS4 Pro) streaming, XBOX Cloud Gaming (xCloud), and PSN remote streaming are not supported.",
        "串流协议与 WebRTC 传输基于 Starfold 的 XboxKit、StreamKit（MIT License）以及 LiveKit WebRTC。": "Streaming protocol and WebRTC transport are based on Starfold's XboxKit and StreamKit (MIT License) and LiveKit WebRTC.",
        "PlayStation Remote Play 由纯 Swift 实现的 PSKit 提供，参考了 Chiaki-ng 的协议细节（不包含其 C 核心）。": "PlayStation Remote Play is implemented in pure Swift by PSKit, using protocol details from Chiaki-ng without its C core.",
        "诊断日志": "Diagnostic Logs",
        "导出应用版本、系统环境、脱敏设置摘要和最近串流日志。账号、Token、配对密钥、IP、MAC 与主机名称会被移除或替换。": "Export the app version, system environment, a sanitized settings summary, and recent streaming logs. Accounts, tokens, pairing keys, IP/MAC addresses, and console names are removed or replaced.",
        "导出脱敏诊断日志…": "Export Sanitized Diagnostic Logs…",
        "导出脱敏诊断日志": "Export Sanitized Diagnostic Logs",
        "导出": "Export",
        "在 Finder 中显示": "Show in Finder",
        "已导出：%@": "Exported: %@",
        "导出失败：%@": "Export failed: %@",

        // MARK: Consoles
        "刷新主机列表": "Refresh console list",
        "正在读取主机列表…": "Loading consoles…",
        "开始串流": "Start Streaming",
        "正在连接…": "Connecting…",
        "正在唤醒并连接…": "Waking and connecting…",
        "唤醒中…": "Waking…",
        "唤醒主机": "Wake Console",
        "在线": "Online",
        "待机": "Standby",
        "离线": "Offline",
        "未知": "Unknown",
        "没有找到 XBOX 主机": "No XBOX consoles found",
        "请确认已在这台 XBOX 上开启「远程功能」，并用同一 Microsoft 账号登录。": "Make sure Remote features is enabled on your XBOX and that you are signed in with the same Microsoft account.",
        "正在扫描主机…": "Scanning for consoles…",
        "没有找到主机": "No consoles found",
        "请确认主机已开启远程功能，并用同一账号登录。": "Make sure Remote features is enabled on your console and that you are signed in with the same account.",
        "请确认主机已开启远程功能并登录同一账号；PlayStation 主机也可以手动输入 IP 配对。": "Make sure Remote features is enabled and that you are signed in with the same account. You can also pair a PlayStation console by entering its IP address.",
        "添加账号": "Add Account",
        "账号": "Accounts",
        "登录 XBOX 或 PlayStation 账号，并为至少一台主机完成配对。": "Sign in to an XBOX or PlayStation account and pair at least one console.",
        "手动添加 PlayStation 主机": "Add PlayStation Console Manually",
        "添加 PlayStation 主机": "Add PlayStation Console",
        "输入 PS5 的 IP 地址和配对码，完成局域网配对。": "Enter the PS5 IP address and pairing PIN to pair over the local network.",
        "主机 IP 地址": "Console IP Address",
        "例如 192.168.1.50": "e.g. 192.168.1.50",
        "8 位配对码": "8-Digit Pairing PIN",
        "8 位数字": "8 digits",
        "在 PS5 上打开：设置 → 系统 → 远程游玩 → 配对设备，保持该页面开启，然后输入屏幕上显示的 8 位数字。": "On the PS5, open Settings → System → Remote Play → Pair Device, keep that screen open, and enter the 8-digit code shown on screen.",
        "如果 PS5 和电脑不在同一网段，请填写 PS5 的局域网 IP 地址，并确保电脑可以访问该地址。": "If the PS5 and this Mac are on different network segments, enter the PS5's LAN IP address and make sure this Mac can reach it.",
        "正在配对…": "Pairing…",
        "配对主机": "Pair Console",
        "配对 PlayStation 主机": "Pair PlayStation Console",
        "配对并进入": "Pair and Continue",
        "正在查找账号下和局域网中的 PS5 主机…": "Looking for PS5 consoles in your account and on the local network…",
        "没有自动发现到主机。请确认 PS5 已开启远程游玩，并在下方手动输入主机 IP 和 8 位配对码。": "No consoles were discovered automatically. Make sure Remote Play is enabled on your PS5, then enter the console IP address and 8-digit PIN below.",
        "已登录 %@，需要先配对至少一台主机才能进入主界面。": "Signed in as %@. Pair at least one console before continuing to the main window.",
        "找到的主机": "Consoles Found",
        "PSN 账号 · 局域网": "PSN Account · LAN",
        "局域网 · %@": "LAN · %@",
        "填入 IP": "Use IP",
        "需填写 IP": "Enter IP",
        "扫描 PlayStation 主机失败：%@": "Failed to scan for PlayStation consoles: %@",
        "获取 PSN 主机列表失败：%@": "Failed to fetch the PSN console list: %@",
        "已绑定": "Paired",
        "未配对": "Not Paired",
        "已发现": "Found",
        "编辑主机": "Edit Console",
        "主机名称": "Console Name",
        "IP 地址": "IP Address",
        "保存": "Save",
        "找不到要编辑的主机。": "The console could not be found.",
        "主机名称不能为空。": "Console name cannot be empty.",
        "请输入有效的 IP 地址或主机名。": "Enter a valid IP address or hostname.",
        "保存主机失败：%@": "Failed to save console: %@",
        "PlayStation 串流": "PlayStation Streaming",
        "主机端已结束远程游玩。": "Remote Play was ended by the console.",
        "PlayStation 控制通道已断开。": "The PlayStation control channel was disconnected.",
        "PlayStation 串流画面已中断。": "The PlayStation stream stopped receiving video.",
        "PlayStation 串流连接失败。": "PlayStation streaming connection failed.",
        "PlayStation 主机当前不可达。": "The PlayStation console is currently unreachable.",
        "等待 PlayStation 画面超时。": "Timed out waiting for PlayStation video.",
        "PlayStation 视频解码器初始化失败。": "Failed to initialize the PlayStation video decoder.",
        "PlayStation 视频解码连续失败。": "PlayStation video decoding failed repeatedly.",
        "串流已中断": "Stream Interrupted",
        "正在重新连接 %@…": "Reconnecting to %@…",
        "连接中断，正在尝试恢复串流": "The connection was interrupted. Attempting to restore the stream.",
        "第 %@ / %@ 次尝试": "Attempt %@ of %@",
        "重新连接": "Reconnect",
        "退出串流": "Exit Stream",
        "未检测到手柄。连接手柄到 Mac 后会自动生效。": "No controller detected. Connect a controller to your Mac and it will work automatically.",

        // MARK: Login
        "连接你的 XBOX": "Connect Your XBOX",
        "使用 Microsoft 账号登录，获取你的主机列表": "Sign in with your Microsoft account to load your consoles",
        "连接你的 PlayStation": "Connect Your PlayStation",
        "使用 PSN 账号登录，管理你的 PlayStation 主机": "Sign in with your PSN account to manage your PlayStation consoles",
        "登录 XBOX": "Sign In to XBOX",
        "登录 PlayStation": "Sign In to PlayStation",
        "返回": "Back",
        "返回平台选择": "Back to platform selection",
        "%@ %@ · 非官方客户端": "%@ %@ · Unofficial client",
        "正在获取登录代码…": "Getting sign-in code…",
        "使用 Microsoft 账号登录": "Sign in with Microsoft",
        "将打开浏览器完成授权，登录后自动返回应用": "Your browser will open to finish signing in. You will return to the app automatically.",
        "或继续使用已保存的账号": "Or continue with a saved account",
        "在浏览器中打开并输入以下代码": "Open the link in your browser and enter this code",
        "重新打开浏览器": "Reopen Browser",
        "等待浏览器完成授权…": "Waiting for browser authorization…",
        "1. 打开 PSN 登录页面": "1. Open the PSN sign-in page",
        "打开 PSN 登录页面": "Open PSN Sign-In Page",
        "在浏览器中登录你的 PSN 账号。": "Sign in to your PSN account in the browser.",
        "2. 粘贴登录后的链接": "2. Paste the link after signing in",
        "粘贴登录后的回调链接": "Paste the callback link after signing in",
        "粘贴": "Paste",
        "登录完成后浏览器会跳转到 remoteplay.dl.playstation.net。复制地址栏中的完整链接粘贴到上面。": "After signing in, the browser will redirect to remoteplay.dl.playstation.net. Copy the full link from the address bar and paste it above.",
        "完成登录": "Complete Sign-In",
        "正在完成 PSN 登录…": "Completing PSN sign-in…",

        // MARK: Main / alert
        "串流已结束": "Stream Ended",
        "XBOX 账号": "XBOX Account",
        "PlayStation 账号": "PlayStation Account",
        "PSN 账号": "PSN Account",
        "当前": "Current",
        "当前账号": "Current Account",
        "切换账号": "Switch Account",
        "暂无账号": "No accounts yet",
        "退出登录": "Sign Out",
        "返回主界面": "Back to main window",
        "退出 PlayStation 账号？": "Sign Out of PlayStation Account?",
        "退出 XBOX 账号？": "Sign Out of XBOX Account?",
        "退出后会删除该账号在本机的登录凭据，需要重新登录才能串流。": "Signing out removes this account's credentials from this Mac. You will need to sign in again to stream.",
        "退出并删除主机": "Sign Out and Delete Consoles",
        "退出后会同时删除该账号绑定的 PlayStation 主机配置，且无法恢复。": "Signing out will also delete the PlayStation consoles bound to this account. This cannot be undone.",

        // MARK: Statistics overlay
        "延迟": "Latency",
        "分辨率": "Resolution",
        "帧率": "Frame Rate",
        "码率": "Bitrate",
        "网络": "Network",
        "往返延迟": "Round-Trip",
        "解码": "Decode",
        "抖动缓冲": "Jitter Buffer",
        "显示": "Display",
        "丢包率": "Packet Loss",
        "音频": "Audio",
        "音频码率": "Audio Bitrate",
        "音频延迟": "Audio Latency",
        "音频补偿": "Concealed Frames",
        "%@ 帧": "%@ frames",
        "≈ %@ 毫秒": "≈ %@ ms",
        "%@ 毫秒": "%@ ms",
        "%@ · 自动": "%@ · Auto",
        "局域网": "LAN",
        "互联网": "Internet",
        "中继": "Relay",
        "以太网": "Ethernet",
        "蜂窝网络": "Cellular",

        // MARK: Stream controls / overlays
        "手柄状态": "Controller Status",
        "隐藏统计信息": "Hide Statistics",
        "显示统计信息": "Show Statistics",
        "音频设置": "Audio Settings",
        "音频输出": "Audio Output",
        "系统默认": "System Default",
        "不可用的音频设备": "Unavailable Audio Device",
        "断开串流": "Disconnect",
        "断开串流？": "Disconnect Stream?",
        "确定要断开当前串流吗？": "Are you sure you want to disconnect the current stream?",
        "断开": "Disconnect",
        "断开后让主机进入待机": "Put Console in Rest Mode After Disconnecting",
        "正在结束会话…": "Ending session…",
        "回到串流窗口": "Return to Stream Window",
        "调整画面": "Adjust Picture",
        "未检测到手柄。连接 XBOX 手柄后会自动生效。": "No controllers detected. Connect an XBOX controller and it will work automatically.",
        "查看键盘映射": "View Keyboard Mapping",
        "正在等待画面…": "Waiting for video…",
        "正在连接 %@…": "Connecting to %@…",
        "码流已建立，正在等待第一帧画面": "Stream established. Waiting for the first frame.",
        "%@待机的主机会先自动唤醒，可能需要约 30 秒": "%@ A console in standby will wake automatically first. This may take about 30 seconds.",
        "正在与 PlayStation 主机建立远程游玩会话": "Establishing a Remote Play session with the PlayStation console",
        "初始化远程会话": "Initializing remote session",
        "建立控制通道": "Opening control channel",
        "Takion 传输握手": "Takion transport handshake",
        "交换串流密钥": "Exchanging stream keys",
        "接收画面": "Receiving video",
        "正在准备会话…": "Preparing session…",
        "准备 WebRTC 连接": "Preparing WebRTC",
        "申请主机串流会话": "Requesting console session",
        "交换 SDP": "Negotiating SDP",
        "收集本地网络候选": "Gathering local ICE candidates",
        "交换 ICE 候选": "Exchanging ICE candidates",
        "建立 ICE 连接": "Establishing ICE connection",
        "等待媒体轨道": "Waiting for media tracks",
        "等待首帧画面": "Waiting for first frame",
        "主机正在准备串流会话，请稍候…": "The console is preparing the streaming session. Please wait…",
        "自动：由主机根据网络状况和显示设备选择合适的分辨率。": "Auto: the console chooses a suitable resolution based on network conditions and the display.",
        "自动：PlayStation 串流最高 1080p，由主机根据网络状况和显示设备选择合适的分辨率。": "Auto: PlayStation streaming supports up to 1080p. The console chooses a suitable resolution based on network conditions and the display.",
        "待机的主机会先自动唤醒，可能需要约 30 秒": "A console in standby will wake automatically first. This may take about 30 seconds.",
        "正在排队…": "Queued…",
        "正在连接主机…": "Connecting to console…",
        "已连接": "Connected",
        "已断开": "Disconnected",

        // MARK: Keyboard mapping
        "键盘映射": "Keyboard Mapping",
        "点击右侧按键，再按下新的键盘按键即可修改。若新按键已被其他项占用，两项会自动交换。": "Click a key on the right, then press a new keyboard key to change it. If the key is already assigned, the two bindings are swapped.",
        "恢复初始": "Reset to Default",
        "恢复为 Starfold 风格的默认键盘映射": "Restore the default Starfold-style keyboard mapping",
        "按下按键…": "Press a key…",
        "点击后按下新的键盘按键": "Click, then press a new keyboard key",
        "正在修改「%@」，请按下新的键盘按键…": "Editing “%@”. Press a new keyboard key…",
        "左摇杆 ↑": "Left Stick ↑",
        "左摇杆 ↓": "Left Stick ↓",
        "左摇杆 ←": "Left Stick ←",
        "左摇杆 →": "Left Stick →",
        "右摇杆 ↑": "Right Stick ↑",
        "右摇杆 ↓": "Right Stick ↓",
        "右摇杆 ←": "Right Stick ←",
        "右摇杆 →": "Right Stick →",
        "方向键 ↑": "D-Pad ↑",
        "方向键 ↓": "D-Pad ↓",
        "方向键 ←": "D-Pad ←",
        "方向键 →": "D-Pad →",
        "A 键": "A Button",
        "B 键": "B Button",
        "X 键": "X Button",
        "Y 键": "Y Button",
        "左肩键 (LB)": "Left Bumper (LB)",
        "右肩键 (RB)": "Right Bumper (RB)",
        "左扳机 (LT)": "Left Trigger (LT)",
        "右扳机 (RT)": "Right Trigger (RT)",
        "菜单键 (Menu)": "Menu Button (Menu)",
        "视图键 (View)": "View Button (View)",
        "左摇杆按下 (LS)": "Left Stick Click (LS)",
        "右摇杆按下 (RS)": "Right Stick Click (RS)",
        "空格": "Space",
        "左 Shift": "Left Shift",
        "右 Shift": "Right Shift",
        "键码 %@": "Key %@",

        // MARK: Error messages
        "唤醒失败：%@": "Wake failed: %@",
        "当前设备不支持 Metal，无法渲染串流画面。": "This device does not support Metal and cannot render the stream.",
        "无法开始串流：%@": "Unable to start streaming: %@",
        "登录已过期，请重新登录。": "Your sign-in has expired. Please sign in again.",
        "请先粘贴登录后地址栏中的完整链接。": "Paste the full link from the address bar after signing in.",
        "这个链接不是有效的登录回调地址。": "That does not look like a valid callback link.",
        "这个链接不是 PlayStation Remote Play 的登录跳转地址。": "This link is not a PlayStation Remote Play sign-in redirect.",
        "这个链接里没有授权码，请复制登录后的完整地址。": "The link does not contain an authorization code. Copy the full URL after signing in.",
        "PSN 服务返回了无法解析的数据。": "The PSN service returned unreadable data.",
        "PSN 登录失败（%@）：%@": "PSN sign-in failed (%@): %@",
        "PSN 响应缺少 %@。": "The PSN response is missing %@.",
        "PSN 返回了无效的用户 ID：%@": "PSN returned an invalid user ID: %@",
        "请先登录 PlayStation 账号。": "Please sign in to your PlayStation account first.",
        "无法解析主机地址：%@": "Could not resolve the console address: %@",
        "没有收到 PS5 的配对响应。请确认已打开“设置 → 系统 → 远程游玩 → 配对设备”页面，IP 地址正确，并且电脑能访问该地址。": "No pairing response was received from the PS5. Make sure Settings → System → Remote Play → Pair Device is open, the IP address is correct, and this Mac can reach it.",
        "请填写 PS5 的 IPv4 局域网地址。": "Enter the PS5's IPv4 LAN address.",
        "查找 PlayStation 主机失败：%@": "Failed to find the PlayStation console: %@",
        "配对码必须是 8 位数字。": "The pairing PIN must be exactly 8 digits.",
        "主机登录 PIN 必须是 4 位数字。": "The console sign-in PIN must be exactly 4 digits.",
        "当前仅支持 PS5 本地配对，不支持 %@。": "Only PS5 local pairing is supported; %@ is not supported.",
        "目前仅支持配对 PS5；不支持 PS4 / PS4 Pro。": "Only PS5 pairing is supported; PS4 and PS4 Pro are not supported.",
        "当前不支持 PS4 / PS4 Pro 串流，仅支持 PlayStation 5。": "PS4 and PS4 Pro streaming are not supported; only PlayStation 5 is supported.",
        "Xbox One / One S / One X 尚未真机验证；串流时会自动使用 H.264 并限制在 1080p。": "Xbox One / One S / One X have not been verified on real hardware; streaming automatically uses H.264 and is capped at 1080p.",
        "Xbox One / One S / One X 尚未真机验证。": "Xbox One / One S / One X have not been verified on real hardware.",
        "连接 PS5 超时，请确认主机与电脑网络互通，并保持在配对页面。": "Connecting to the PS5 timed out. Make sure the console and this Mac can reach each other and keep the pairing screen open.",
        "配对已取消。": "Pairing was cancelled.",
        "连接 PS5 失败：%@": "Failed to connect to the PS5: %@",
        "PS5 返回了无法解析的数据：%@": "The PS5 returned unreadable data: %@",
        "PS5 拒绝了配对请求（%@）：%@": "The PS5 rejected the pairing request (%@): %@",
        "PS5 拒绝了配对请求（%@）。请检查配对码是否仍然有效。": "The PS5 rejected the pairing request (%@). Check that the pairing PIN is still valid.",
        "PlayStation 协议错误：%@": "PlayStation protocol error: %@",
        "当前暂不支持：%@": "Not supported yet: %@",
        "请先配对 PlayStation 主机。": "Please pair the PlayStation console first.",
        "无法获取该 XBOX 账号的主机列表，账号未保存：%@": "Could not load the console list for this XBOX account. The account was not saved: %@",
        "这个 XBOX 账号下没有可用的主机，账号未保存。": "This XBOX account has no available consoles. The account was not saved.",
        "连接已取消。": "The connection was cancelled.",
        "：": ": ",
        "等待 %@ 超时": "Timed out waiting for %@",
        "服务返回了无法解析的数据（%@）": "The service returned unreadable data (%@)",
        "授权码已过期，请重试。": "The authorization code has expired. Please try again.",
        "授权被拒绝。": "Authorization was declined.",
        "%@：%@": "%@: %@",
        "需要重新登录 Microsoft 账号。": "Please sign in to your Microsoft account again.",
        "当前账号未开通云游戏。": "Cloud gaming is not enabled for this account.",
        "客厅主机": "Living Room",
        "书房主机": "Study",
        "影音室主机": "Media Room",
        "卧室主机": "Bedroom",
        "备用主机": "Backup",

        // MARK: Achievements
        "游戏成就": "Game Achievements",
        "XBOX 成就": "XBOX Achievements",
        "查看成就": "View Achievements",
        "搜索游戏": "Search games",
        "全部": "All",
        "进行中": "In Progress",
        "已完成": "Completed",
        "神话": "Mythic",
        "查看大图": "View Full Size",
        "筛选成就": "Filter achievements",
        "神话成就": "Mythic Achievements",
        "神话成就 %@ / %@": "Mythic %@ / %@",
        "非神话成就": "Non-Mythic Achievements",
        "关闭": "Close",
        "正在加载原图…": "Loading full-resolution image…",
        "原图加载失败": "Couldn't load the original image",
        "保存到下载文件夹": "Save to Downloads",
        "保存图片…": "Save Image…",
        "保存失败": "Couldn't save the image",
        "已解锁": "Unlocked",
        "未解锁": "Locked",
        "没有匹配的游戏": "No matching games",
        "选择左侧的游戏查看成就": "Select a game on the left to view its achievements",
        "成就进度": "Achievement Progress",
        "上次游玩：%@": "Last played: %@",
        "游戏时间 %@": "Playtime %@",
        "%@ / %@ 成就": "%@ / %@ achievements",
        "%@ / %@ 项": "%@ / %@ items",
        "没有符合条件的成就": "No achievements match this filter",
        "成就": "achievements",
        "解锁于 %@": "Unlocked %@",
        "刷新成就": "Refresh achievements",
        "秘密成就": "Secret Achievement",
        "点击显示此成就": "Click to reveal this achievement",
        "%@%% 的玩家已将此解除锁定": "%@%% of players unlocked this achievement",
        "继续游玩以解锁这个秘密成就。": "Keep playing to unlock this secret achievement.",
    ]
}

private struct AppLocalizationKey: EnvironmentKey {
    static let defaultValue = AppLocalization()
}

extension EnvironmentValues {
    var localization: AppLocalization {
        get { self[AppLocalizationKey.self] }
        set { self[AppLocalizationKey.self] = newValue }
    }
}