import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case streaming
    case controller
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "通用"
        case .streaming: "串流"
        case .controller: "手柄"
        case .about: "关于"
        }
    }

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
    let tab: SettingsTab

    @State private var streamingPlatform: StreamingPlatform = .xbox
    @State private var isShowingResetConfirmation = false
    @State private var isShowingKeyboardMapping = false
    @State private var hasHDRDisplay = HDRDisplaySupport.anyScreenSupportsHDR

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(tab.title)
                    .font(.system(size: 28, weight: .bold))

                Spacer()

                if tab != .about {
                    Button {
                        isShowingResetConfirmation = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise")
                            Text("恢复默认设置")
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
        .alert("恢复默认设置？", isPresented: $isShowingResetConfirmation) {
            Button("取消", role: .cancel) {}
            Button("恢复默认", role: .destructive) {
                resetCurrentPage()
            }
        } message: {
            Text("将把「\(tab.title)」页面的设置恢复为默认值，不会影响其他页面。")
        }
        .onAppear {
            refreshHDRDisplayAvailability()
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

    private var frameGenerationBinding: Binding<Bool> {
        Binding(
            get: { model.settings.frameGenerationEnabled && FrameGenerationSupport.isSupported },
            set: { model.settings.frameGenerationEnabled = $0 }
        )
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
            Text("外观")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.horizontal, 4)

            SettingsCard {
                SettingsRow(label: "应用语言", isModified: settings.isLanguageModified) {
                    Picker("", selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.title).tag(language)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                SettingsDivider()
                SettingsRow(label: "主题", isModified: settings.isThemeModified) {
                    Picker("", selection: $settings.theme) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        }

        SettingsCard {
            SettingsRow(label: "串流时隐藏鼠标指针", isModified: settings.isHideCursorModified) {
                Toggle("", isOn: $settings.hideCursor)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(.appGreen)
            }
        }

        SettingsCard {
            SettingsRow(label: "退出时断开串流", isModified: settings.isDisconnectOnQuitModified) {
                Toggle("", isOn: $settings.disconnectOnQuit)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(.appGreen)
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
                    label: "MetalFX 超分辨率",
                    description: "使用 MetalFX 将串流画面放大到窗口分辨率；设备不支持时自动回退，XBOX 和 PlayStation 通用。",
                    isModified: settings.isMetalFXUpscalingModified
                ) {
                    Toggle("", isOn: $settings.metalFXUpscalingEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(.appGreen)
                }

                SettingsDivider()

                SettingsRow(
                    label: "锐化",
                    description: "找回视频压缩损失的细节。",
                    isModified: settings.isSharpeningModified
                ) {
                    HStack(spacing: 8) {
                        Text("关闭")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize()
                        Slider(value: $settings.sharpening, in: 0...1)
                            .frame(width: 170)
                        Text("高")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize()
                    }
                }

                SettingsDivider()

                SettingsRow(
                    label: "帧生成（实验性）",
                    description: "开启后会把 30/60fps 画面补到 60/120fps，具体以实际效果为准，并会增加输入延迟。",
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

        StreamingPlatformTabs(selection: $streamingPlatform)

        switch streamingPlatform {
        case .xbox:
            VStack(alignment: .leading, spacing: 8) {
                Text("编码")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.horizontal, 4)

                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsRow(label: "视频编码", isModified: settings.isXboxCodecPreferenceModified) {
                            Picker("", selection: $settings.xboxCodecPreference) {
                                ForEach(XboxCodecPreference.allCases) { option in
                                    Text(option.title).tag(option)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .fixedSize()
                        }

                        SettingsDivider()

                        SettingsRow(label: "最高码率", isModified: settings.isXboxMaxBitrateModified) {
                            Picker("", selection: $settings.xboxMaxBitrate) {
                                ForEach(ConsoleBitrateOption.allCases) { option in
                                    Text(option.title).tag(option)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                    }
                }

                Text("画质")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.horizontal, 4)

                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsRow(
                            label: "默认串流画质",
                            description: "自动：由主机根据机型和显示输出决定分辨率。XBOX Series X|S 最高 1440p（主机显示输出设为 1440p 或 4K UHD 时），XBOX One 系列最高 1080p。",
                            isModified: settings.isXboxQualityModified
                        ) {
                            QualityPicker(selection: $settings.xboxDefaultQuality)
                        }

                        SettingsDivider()

                        SettingsRow(
                            label: "HDR 色调映射",
                            description: hasHDRDisplay
                                ? "把 XBOX 的 SDR 画面映射到显示器 HDR 亮度范围，高光更亮。这是本地转换，不是原生 HDR。"
                                : "未检测到支持 HDR 的显示器，暂不可用。",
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

                SettingsCard {
                    SettingsRow(
                        label: "串流时开启主机电源",
                        description: "关闭时直接从待机状态串流，主机电源灯不亮；开启后会先彻底开机再串流，并可能唤醒显示器。",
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
            EmptyView()
        }
    }

    // MARK: - 手柄

    @ViewBuilder
    private var controllerTab: some View {
        @Bindable var settings = model.settings

        SettingsCard {
            SettingsRow(label: "震动反馈", isModified: settings.isRumbleModified) {
                Toggle("", isOn: $settings.rumbleEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(.appGreen)
            }
        }

        SettingsCard {
            SettingsRow(
                label: "开启键盘映射",
                isModified: settings.isKeyboardMappingModified
            ) {
                HStack(spacing: 10) {
                    Button("编辑映射") {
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

        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("已连接的手柄")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                    Spacer()
                    Button("刷新") {
                        model.controllerHub.checkControllers()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appAccentText)
                }

                if model.controllerHub.connectedControllers.isEmpty {
                    Text("未检测到手柄。连接 XBOX 手柄或其他受支持的手柄后会自动出现在这里。")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(model.controllerHub.connectedControllers) { controller in
                        HStack(spacing: 10) {
                            Image(systemName: "gamecontroller.fill")
                                .foregroundStyle(Color.appTextPrimary)
                            Text(controller.name)
                                .font(.system(size: 13))
                                .lineLimit(1)
                            Spacer()
                            Text("玩家 \(Int(controller.slot) + 1)")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.appTextSecondary)
                            if let battery = controller.batteryLevel {
                                Text("\(Int((battery * 100).rounded()))%")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.appTextSecondary)
                                    .monospacedDigit()
                            }
                            Button("测试振动") {
                                model.controllerHub.testRumble(slot: controller.slot)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .font(.system(size: 12))
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.vertical, 16)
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
                    Text("版本 \(AppConfig.version)")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextSecondary)
                }
            }

            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("非官方 XBOX 串流客户端，与 Microsoft、XBOX 无关。")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.appTextPrimary)

                    Text("当前版本仅支持同一 Microsoft 账号下的 XBOX 主机串流（xHome），暂不支持 XBOX Cloud Gaming（xCloud）与 PlayStation 串流。")
                    Text("串流协议与 WebRTC 传输基于 Starfold 的 XboxKit、StreamKit（MIT License）以及 LiveKit WebRTC。")
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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
                            .help("此设置已从默认值修改")
                            .accessibilityLabel("已修改")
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
    @Binding var selection: StreamingPlatform

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(StreamingPlatform.allCases) { platform in
                    tab(platform)
                }
            }
            .padding(.bottom, -1)
            .zIndex(1)

            Rectangle()
                .fill(Color.appDivider)
                .frame(height: 1)
        }
    }

    private func tab(_ platform: StreamingPlatform) -> some View {
        let isSelected = selection == platform
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 10,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 10,
            style: .continuous
        )

        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                selection = platform
            }
        } label: {
            Text(platform.title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.appTextPrimary : Color.appTextSecondary)
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .glassEffect(isSelected ? .regular.interactive() : .identity, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

private struct QualityPicker: View {
    @Binding var selection: ConsoleQualityOption

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(ConsoleQualityOption.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }
}