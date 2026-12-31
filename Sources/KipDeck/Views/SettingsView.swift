import AppKit
import KipControllerTesterCore
import KipControllerTesterUI
import StreamKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case streaming
    case controller
    case about

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: "gearshape.fill"
        case .streaming: "dot.radiowaves.left.and.right"
        case .controller: "gamecontroller.fill"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    let tab: SettingsTab

    @State private var streamingPlatform: StreamingPlatform = .xbox
    @State private var isShowingResetConfirmation = false
    @State private var isShowingKeyboardMapping = false
    @State private var hasHDRDisplay = HDRDisplaySupport.anyScreenSupportsHDR
    @State private var exportedDiagnosticURL: URL?
    @State private var diagnosticExportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(l10n.title(for: tab))
                    .font(.system(size: 28, weight: .bold))

                Spacer()

                if tab != .about {
                    Button {
                        isShowingResetConfirmation = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise")
                            Text(l10n.t("恢复默认设置"))
                        }
                        .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 30)
            .padding(.bottom, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch tab {
                    case .general: generalTab
                    case .streaming: streamingTab
                    case .controller: controllerTab
                    case .about: aboutTab
                    }
                }
                .padding(.horizontal, 36)
                .padding(.top, 10)
                .padding(.bottom, 34)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert(l10n.t("恢复默认设置？"), isPresented: $isShowingResetConfirmation) {
            Button(l10n.t("取消"), role: .cancel) {}
            Button(l10n.t("恢复默认"), role: .destructive) {
                resetCurrentPage()
            }
        } message: {
            Text(l10n.f("将把「%@」页面的设置恢复为默认值，不会影响其他页面。", l10n.title(for: tab)))
        }
        .onAppear {
            refreshHDRDisplayAvailability()
            if !availableStreamingPlatforms.contains(streamingPlatform),
               let first = availableStreamingPlatforms.first {
                streamingPlatform = first
            }
        }
        .onChange(of: availableStreamingPlatforms) { _, platforms in
            if !platforms.contains(streamingPlatform), let first = platforms.first {
                streamingPlatform = first
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshHDRDisplayAvailability()
        }
        .sheet(isPresented: $isShowingKeyboardMapping) {
            KeyboardMappingEditor(initialBindings: model.settings.keyboardKeyBindings) { updated in
                model.settings.keyboardKeyBindings = updated
            }
        }
    }

    private func refreshHDRDisplayAvailability() {
        let available = HDRDisplaySupport.anyScreenSupportsHDR
        if hasHDRDisplay != available {
            hasHDRDisplay = available
        }
    }

    private var hdrToneMappingBinding: Binding<Bool> {
        Binding(
            get: { model.settings.hdrToneMappingEnabled && hasHDRDisplay },
            set: { model.settings.hdrToneMappingEnabled = $0 }
        )
    }

    private var playStationHDRToneMappingBinding: Binding<Bool> {
        Binding(
            get: { model.settings.playStationHDRToneMappingEnabled && hasHDRDisplay },
            set: { model.settings.playStationHDRToneMappingEnabled = $0 }
        )
    }

    private var frameGenerationBinding: Binding<Bool> {
        Binding(
            get: { model.settings.frameGenerationEnabled && FrameGenerationSupport.isSupported },
            set: { model.settings.frameGenerationEnabled = $0 }
        )
    }

    private var availableStreamingPlatforms: [StreamingPlatform] {
        var detected = Set(model.consoles.map(\.streamingPlatform))
        if !model.xboxLinkedAccounts.isEmpty {
            detected.insert(.xbox)
        }
        if !model.playStationLinkedAccounts.isEmpty
            || model.activePlayStationAccountID != nil
            || !model.psConsoles.isEmpty {
            detected.insert(.playstation)
        }
        let ordered = StreamingPlatform.allCases.filter { detected.contains($0) }
        return ordered.isEmpty ? [.xbox] : ordered
    }

    private var activeStreamingPlatform: StreamingPlatform {
        let platforms = availableStreamingPlatforms
        return platforms.contains(streamingPlatform) ? streamingPlatform : (platforms.first ?? .xbox)
    }

    private func resetCurrentPage() {
        switch tab {
        case .general:
            model.settings.resetGeneralDefaults()
        case .streaming:
            model.settings.resetStreamingDefaults()
        case .controller:
            model.settings.resetControllerDefaults()
        case .about:
            break
        }
    }

    // MARK: - 通用

    @ViewBuilder
    private var generalTab: some View {
        @Bindable var settings = model.settings

        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t("外观"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.horizontal, 4)

            SettingsCard {
                SettingsRow(label: l10n.t("应用语言"), isModified: settings.isLanguageModified) {
                    Picker("", selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(l10n.title(for: language)).tag(language)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                SettingsDivider()
                SettingsRow(label: l10n.t("主题"), isModified: settings.isThemeModified) {
                    Picker("", selection: $settings.theme) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(l10n.title(for: theme)).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        }

        SettingsCard {
            SettingsRow(label: l10n.t("退出时断开串流"), isModified: settings.isDisconnectOnQuitModified) {
                Toggle("", isOn: $settings.disconnectOnQuit)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(.appGreen)
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t("账号"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.horizontal, 4)

            SettingsCard {
                SettingsRow(
                    label: l10n.t("添加账号"),
                    description: l10n.t("登录 XBOX 或 PlayStation 账号，并为至少一台主机完成配对。")
                ) {
                    Button(l10n.t("添加账号")) {
                        model.beginAddingAccount()
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - 串流

    @ViewBuilder
    private var streamingTab: some View {
        @Bindable var settings = model.settings

        SettingsCard {
            VStack(alignment: .leading, spacing: 0) {
                SettingsRow(
                    label: l10n.t("MetalFX 超分辨率"),
                    description: l10n.t("使用 MetalFX 将串流画面放大到窗口分辨率；设备不支持时自动回退，XBOX 和 PlayStation 通用。"),
                    isModified: settings.isMetalFXUpscalingModified
                ) {
                    Toggle("", isOn: $settings.metalFXUpscalingEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(.appGreen)
                }

                SettingsDivider()

                SettingsRow(
                    label: l10n.t("锐化"),
                    description: l10n.t("找回视频压缩损失的细节。"),
                    isModified: settings.isSharpeningModified
                ) {
                    HStack(spacing: 8) {
                        Text(l10n.title(for: .off))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize()
                        Slider(value: $settings.sharpening, in: 0...1)
                            .frame(width: 170)
                        Text(l10n.title(for: .high))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize()
                    }
                }

                SettingsDivider()

                SettingsRow(
                    label: l10n.t("帧生成（实验性）"),
                    description: l10n.t("开启后会把 30/60fps 画面补到 60/120fps，具体以实际效果为准，并会增加输入延迟。"),
                    isModified: settings.isFrameGenerationModified
                ) {
                    Toggle("", isOn: frameGenerationBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(.appGreen)
                        .disabled(!FrameGenerationSupport.isSupported)
                }
            }
        }

        if availableStreamingPlatforms.count > 1 {
            StreamingPlatformTabs(
                platforms: availableStreamingPlatforms,
                selection: Binding(
                    get: { activeStreamingPlatform },
                    set: { streamingPlatform = $0 }
                )
            )
        }

        switch activeStreamingPlatform {
        case .xbox:
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.t("编码"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.horizontal, 4)

                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsRow(label: l10n.t("视频编码"), isModified: settings.isXboxCodecPreferenceModified) {
                            Picker("", selection: $settings.xboxCodecPreference) {
                                ForEach(XboxCodecPreference.allCases) { option in
                                    Text(l10n.title(for: option)).tag(option)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .fixedSize()
                        }

                        SettingsDivider()

                        SettingsRow(label: l10n.t("最高码率"), isModified: settings.isXboxMaxBitrateModified) {
                            Picker("", selection: $settings.xboxMaxBitrate) {
                                ForEach(ConsoleBitrateOption.allCases) { option in
                                    Text(l10n.title(for: option)).tag(option)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                    }
                }

                Text(l10n.t("画质"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.horizontal, 4)

                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsRow(
                            label: l10n.t("默认串流画质"),
                            description: l10n.t("自动：由主机根据机型和显示输出决定分辨率。XBOX Series X|S 最高 1440p（主机显示输出设为 1440p 或 4K UHD 时），XBOX One 系列最高 1080p。"),
                            isModified: settings.isXboxQualityModified
                        ) {
                            QualityPicker(selection: $settings.xboxDefaultQuality)
                        }

                        SettingsDivider()

                        SettingsRow(
                            label: l10n.t("HDR 色调映射"),
                            description: hasHDRDisplay
                                ? l10n.t("把 XBOX 的 SDR 画面映射到显示器 HDR 亮度范围，高光更亮。这是本地转换，不是原生 HDR。")
                                : l10n.t("未检测到支持 HDR 的显示器，暂不可用。"),
                            isModified: settings.isHDRToneMappingModified
                        ) {
                            Toggle("", isOn: hdrToneMappingBinding)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .tint(.appGreen)
                                .disabled(!hasHDRDisplay)
                        }
                    }
                }

                Text(l10n.t("Xbox One / One S / One X 尚未真机验证；串流时会自动使用 H.264 并限制在 1080p。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.appTextTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)

                SettingsCard {
                    SettingsRow(
                        label: l10n.t("串流时开启主机电源"),
                        description: l10n.t("关闭时直接从待机状态串流，主机电源灯不亮；开启后会先彻底开机再串流，并可能唤醒显示器。"),
                        isModified: settings.isXboxPowerOnWhenStreamingModified
                    ) {
                        Toggle("", isOn: $settings.xboxPowerOnWhenStreaming)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(.appGreen)
                    }
                }
            }

        case .playstation:
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.t("编码"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.horizontal, 4)

                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsRow(
                            label: l10n.t("视频编码"),
                            isModified: settings.isPlayStationCodecPreferenceModified
                        ) {
                            Picker("", selection: $settings.playStationCodecPreference) {
                                ForEach(PlayStationCodecPreference.allCases) { option in
                                    Text(l10n.title(for: option)).tag(option)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .fixedSize()
                        }

                        SettingsDivider()

                        SettingsRow(
                            label: l10n.t("最高码率"),
                            isModified: settings.isPlayStationMaxBitrateModified
                        ) {
                            Picker("", selection: $settings.playStationMaxBitrate) {
                                ForEach(ConsoleBitrateOption.allCases) { option in
                                    Text(l10n.title(for: option)).tag(option)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                    }
                }

                Text(l10n.t("画质"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.horizontal, 4)

                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsRow(
                            label: l10n.t("默认串流画质"),
                            description: l10n.t("自动：PlayStation 串流最高 1080p，由主机根据网络状况和显示设备选择合适的分辨率。"),
                            isModified: settings.isPlayStationQualityModified
                        ) {
                            QualityPicker(
                                selection: $settings.playStationDefaultQuality,
                                options: ConsoleQualityOption.playStationOptions
                            )
                        }

                        SettingsDivider()

                        SettingsRow(
                            label: "HDR",
                            description: l10n.t("仅在 H.265 生效。开启后由主机发送原生 HDR 画面。"),
                            isModified: settings.isPlayStationHDRModified
                        ) {
                            Toggle("", isOn: $settings.playStationHDREnabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .tint(.appGreen)
                        }

                        SettingsDivider()

                        SettingsRow(
                            label: l10n.t("HDR 色调映射"),
                            description: hasHDRDisplay
                                ? l10n.t("仅在 H.264 生效。把 PlayStation 的 SDR 画面映射到显示器 HDR 亮度范围，高光更亮。这是本地转换，不是原生 HDR。")
                                : l10n.t("仅在 H.264 生效。未检测到支持 HDR 的显示器，暂不可用。"),
                            isModified: settings.isPlayStationHDRToneMappingModified
                        ) {
                            Toggle("", isOn: playStationHDRToneMappingBinding)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .tint(.appGreen)
                                .disabled(!hasHDRDisplay)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 手柄

    @ViewBuilder
    private var controllerTab: some View {
        @Bindable var settings = model.settings

        SettingsCard {
            SettingsRow(label: l10n.t("震动反馈"), isModified: settings.isRumbleModified) {
                Toggle("", isOn: $settings.rumbleEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(.appGreen)
            }
        }

        SettingsCard {
            SettingsRow(
                label: l10n.t("开启键盘映射"),
                isModified: settings.isKeyboardMappingModified
            ) {
                HStack(spacing: 10) {
                    Button(l10n.t("编辑映射")) {
                        isShowingKeyboardMapping = true
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

                    Toggle("", isOn: $settings.keyboardMappingEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(.appGreen)
                }
            }
        }

        connectedControllersSection
    }

    private var connectedControllersSection: some View {
        let controllers = model.controllerSettingsItems

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text(l10n.t("已连接的手柄"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                Spacer()
                Button(l10n.t("刷新")) {
                    model.controllerHub.checkControllers()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.appAccentText)
            }
            .padding(.horizontal, 4)

            if controllers.isEmpty {
                SettingsCard {
                    VStack(spacing: 10) {
                        Image(systemName: "gamecontroller")
                            .font(.system(size: 26))
                            .foregroundStyle(Color.appTextTertiary)
                        Text(l10n.t("未检测到手柄。连接 XBOX 手柄或其他受支持的手柄后会自动出现在这里。"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appTextSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                }
            } else {
                GlassEffectContainer(spacing: ControllerTesterCard.spacing) {
                    LazyVGrid(
                        columns: [
                            GridItem(
                                .adaptive(
                                    minimum: ControllerTesterCard.width,
                                    maximum: ControllerTesterCard.width
                                ),
                                spacing: ControllerTesterCard.spacing,
                                alignment: .top
                            ),
                        ],
                        alignment: .leading,
                        spacing: ControllerTesterCard.spacing
                    ) {
                        ForEach(controllers) { item in
                            ControllerTesterCard(item: item)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - 关于

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                AppGlyph(size: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppConfig.displayName)
                        .font(.system(size: 18, weight: .bold))
                    Text(l10n.f("版本 %@", AppConfig.version))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextSecondary)
                }
            }

            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(l10n.t("非官方 XBOX 串流客户端，与 Microsoft、XBOX 无关。"))
                        .font(.system(size: 13))
                        .foregroundStyle(Color.appTextPrimary)

                    Text(l10n.t("当前支持同一 Microsoft 账号下的 XBOX 主机串流（xHome），以及 PlayStation 5 局域网远程游玩（Remote Play）；不支持 PS4（含 PS4 Pro）、XBOX Cloud Gaming（xCloud）与 PSN 远程串流。"))
                    Text(l10n.t("Xbox One / One S / One X 尚未真机验证。"))
                    Text(l10n.t("串流协议与 WebRTC 传输基于 Starfold 的 XboxKit、StreamKit（MIT License）以及 LiveKit WebRTC。"))
                    Text(l10n.t("PlayStation Remote Play 由纯 Swift 实现的 PSKit 提供，参考了 Chiaki-ng 的协议细节（不包含其 C 核心）。"))
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(l10n.t("诊断日志"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)

                    Text(l10n.t("导出应用版本、系统环境、脱敏设置摘要和最近串流日志。账号、Token、配对密钥、IP、MAC 与主机名称会被移除或替换。"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 12) {
                        Button {
                            exportDiagnosticLogs()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                Text(l10n.t("导出脱敏诊断日志…"))
                            }
                            .font(.system(size: 13, weight: .medium))
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.regular)

                        if let exportedDiagnosticURL {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([exportedDiagnosticURL])
                            } label: {
                                Text(l10n.t("在 Finder 中显示"))
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                            .controlSize(.regular)
                        }
                    }

                    if let exportedDiagnosticURL {
                        Label(
                            l10n.f("已导出：%@", exportedDiagnosticURL.lastPathComponent),
                            systemImage: "checkmark.circle.fill"
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextSecondary)
                    } else if let diagnosticExportError {
                        Label(diagnosticExportError, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appErrorText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func exportDiagnosticLogs() {
        let panel = NSSavePanel()
        panel.title = l10n.t("导出脱敏诊断日志")
        panel.prompt = l10n.t("导出")
        panel.nameFieldStringValue = DiagnosticLogExporter.defaultFileName()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    try DiagnosticLogExporter.writeReport(to: url, model: model)
                    exportedDiagnosticURL = url
                    diagnosticExportError = nil
                } catch {
                    exportedDiagnosticURL = nil
                    diagnosticExportError = l10n.f("导出失败：%@", error.localizedDescription)
                }
            }
        }

        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }
}

// MARK: - Building blocks

struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SettingsRow<Content: View>: View {
    @Environment(\.localization) private var l10n
    let label: String
    let description: String?
    let isModified: Bool
    @ViewBuilder let content: Content

    init(
        label: String,
        description: String? = nil,
        isModified: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.label = label
        self.description = description
        self.isModified = isModified
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(label)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.appTextPrimary)

                    if isModified {
                        Circle()
                            .fill(Color.appModifiedDot)
                            .frame(width: 6, height: 6)
                            .help(l10n.t("此设置已从默认值修改"))
                            .accessibilityLabel(l10n.t("已修改"))
                    }
                }

                if let description {
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)
            content
        }
        .padding(.vertical, description == nil ? 0 : 12)
        .frame(minHeight: 54)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.appDivider)
            .frame(height: 1)
    }
}

private struct StreamingPlatformTabs: View {
    let platforms: [StreamingPlatform]
    @Binding var selection: StreamingPlatform

    var body: some View {
        HStack(spacing: 10) {
            ForEach(platforms) { platform in
                tab(platform)
            }
        }
        .padding(.top, 2)
    }

    private func tab(_ platform: StreamingPlatform) -> some View {
        let isSelected = selection == platform
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                selection = platform
            }
        } label: {
            Text(platform.title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.9))
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background {
                    ZStack {
                        shape.fill(
                            LinearGradient(
                                colors: platform.gradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        shape.fill(Color.black.opacity(isSelected ? 0 : 0.18))
                    }
                    .shadow(
                        color: platform.accentColor.opacity(isSelected ? 0.5 : 0.16),
                        radius: isSelected ? 14 : 5,
                        y: isSelected ? 5 : 2
                    )
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(isSelected ? 0.55 : 0.24),
                                .white.opacity(isSelected ? 0.10 : 0.04)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                }
                .scaleEffect(isSelected ? 1 : 0.975)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(platform.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct QualityPicker: View {
    @Binding var selection: ConsoleQualityOption
    var options: [ConsoleQualityOption] = ConsoleQualityOption.allCases
    @Environment(\.localization) private var l10n

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options) { option in
                Text(l10n.title(for: option)).tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }
}


/// Card display model for the 手柄 settings page. `connected` is set for real controllers;
/// preview mode (DEBUG, `KIPDECK_MOCK_UI=1`) additionally appends mock controllers that
/// only provide a `previewMock` provider for the test window.
struct ControllerSettingsItem: Identifiable {
    struct MockPreview {
        let makeProvider: @MainActor () -> MockControllerInputProvider
    }

    let id: String
    let name: String
    let slot: UInt8
    let batteryLevel: Float?
    let connected: ConnectedController?
    let model: ControllerModel?
    let previewMock: MockPreview?
}

/// One glass card per connected controller on the 手柄 settings page. Tapping the
/// full-width button opens the embedded KipControllerTester window for that controller.
struct ControllerTesterCard: View {
    /// Fits exactly three cards per row at the main window's default width:
    /// 911 (default content width) − sidebar (226) − divider (1) − 2 × 36 padding
    /// − 2 × 16 spacing = 3 × 193.
    static let width: CGFloat = 193
    static let height: CGFloat = 220
    static let spacing: CGFloat = 16

    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    let item: ControllerSettingsItem

    var body: some View {
        VStack(spacing: 0) {
            artworkView
                .frame(maxWidth: .infinity)
                .frame(height: 104)

            Text(item.name)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.appTextPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 10)

            Text(metaText)
                .font(.system(size: 11))
                .foregroundStyle(Color.appTextSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .padding(.top, 3)

            Spacer(minLength: 10)

            Button {
                if let connected = item.connected {
                    model.showControllerTester(for: connected)
                } else if item.previewMock != nil {
                    model.showPreviewControllerTester(for: item)
                }
            } label: {
                Text(l10n.t("测试手柄"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var metaText: String {
        let player = l10n.f("玩家 %@", String(Int(item.slot) + 1))
        guard let battery = item.batteryLevel else { return player }
        return "\(player) · \(Int((battery * 100).rounded()))%"
    }

    @ViewBuilder
    private var artworkView: some View {
        if let image = artworkImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 38))
                .foregroundStyle(Color.appTextTertiary)
        }
    }

    private var artworkImage: NSImage? {
        guard let model = item.model else { return nil }
        return ControllerArt.Kind.artwork(for: model).image()
    }
}
