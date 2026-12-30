import AppKit
import StreamKit
import SwiftUI

struct StreamView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    let session: StreamSession

    @State private var showControls = true
    @State private var hideControlsTask: Task<Void, Never>?
    @State private var showControllers = false
    @State private var showStatistics = false
    @State private var showKeyboardMapping = false
    @State private var streamWindow: NSWindow?
    @State private var isHDRDisplayAvailable = false
    @State private var isConfirmingDisconnect = false

    var body: some View {
        ZStack {
            Color.black

            StreamVideoView(renderer: session.renderer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isShowingPicture {
                StreamConnectingOverlay(
                    consoleName: session.console.name,
                    phase: session.phase,
                    startupStage: session.startupStage,
                    onCancel: { session.disconnect() }
                )
            }

            if showStatistics, session.phase == .streaming {
                StreamStatisticsOverlay(
                    statistics: session.statistics,
                    usesAutomaticQuality: model.settings.xboxDefaultQuality == .automatic
                )
                .padding(.top, 16)
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if session.phase == .streaming {
                VStack {
                    if showControls {
                        controlBar
                            .padding(.top, 16)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    Spacer()
                }
            }
        }
        .background(
            WindowAccessor(key: "stream-window") { window in
                if streamWindow !== window {
                    streamWindow = window
                }
                refreshHDRDisplayAvailability()
            }
        )
        .sheet(isPresented: $showKeyboardMapping) {
            KeyboardMappingViewer(bindings: model.settings.keyboardKeyBindings)
        }
        .alert(l10n.t("断开串流？"), isPresented: $isConfirmingDisconnect) {
            Button(l10n.t("取消"), role: .cancel) {}
            Button(l10n.t("断开"), role: .destructive) {
                session.disconnect()
            }
        } message: {
            Text(l10n.t("确定要断开当前串流吗？"))
        }
        .background(
            StreamKeyboardCaptureView(
                controllerHub: model.controllerHub,
                bindings: model.settings.keyboardKeyBindings,
                isEnabled: model.settings.keyboardMappingEnabled
            )
        )
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            guard let window = notification.object as? NSWindow, window === streamWindow else { return }
            refreshHDRDisplayAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshHDRDisplayAvailability()
        }
        .onContinuousHover { phase in
            if case .active = phase {
                revealControls()
            }
        }
        .onKeyPress(.escape) {
            if session.phase == .streaming {
                isConfirmingDisconnect = true
            } else {
                session.disconnect()
            }
            return .handled
        }
        .onAppear {
            revealControls()
        }
        .onDisappear {
            hideControlsTask?.cancel()
        }
        .animation(.easeOut(duration: 0.18), value: showControls)
        .animation(.easeOut(duration: 0.15), value: showStatistics)
    }

    private var isShowingPicture: Bool {
        session.phase == .streaming && session.hasFirstFrame
    }

    private func refreshHDRDisplayAvailability() {
        let available = HDRDisplaySupport.supportsHDR(streamWindow?.screen)
        if isHDRDisplayAvailable != available {
            isHDRDisplayAvailable = available
        }
        session.setHDRDisplayAvailable(available, using: model.settings)
    }

    // MARK: - Overlay bar

    private var controlBar: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(Color(red: 0.22, green: 0.90, blue: 0.45))
                .frame(width: 9, height: 9)
                .shadow(color: Color(red: 0.22, green: 0.90, blue: 0.45).opacity(0.85), radius: 5)

            Text(session.modelName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)

            Button {
                model.controllerHub.checkControllers()
                showControllers.toggle()
            } label: {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 36, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.13))
                    )
            }
            .buttonStyle(.plain)
            .help(l10n.t("手柄状态"))
            .popover(isPresented: $showControllers, arrowEdge: .bottom) {
                controllersPopover
            }

            pictureMenu

            Button {
                showStatistics.toggle()
            } label: {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(showStatistics ? 1 : 0.92))
                    .frame(width: 36, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(showStatistics ? 0.24 : 0.13))
                    )
            }
            .buttonStyle(.plain)
            .help(showStatistics ? l10n.t("隐藏统计信息") : l10n.t("显示统计信息"))

            Button {
                isConfirmingDisconnect = true
            } label: {
                Text(l10n.t("断开串流"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .background(Capsule().fill(Color.appRed))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        )
        .environment(\.colorScheme, .dark)
    }

    private var pictureMenu: some View {
        Menu {
            Toggle(l10n.t("MetalFX 超分辨率"), isOn: metalFXUpscalingBinding)
            Toggle(l10n.t("HDR 色调映射"), isOn: hdrToneMappingBinding)
                .disabled(!isHDRDisplayAvailable)
            Picker(l10n.t("锐化"), selection: sharpeningLevelBinding) {
                ForEach(SharpeningLevel.allCases) { level in
                    Text(l10n.title(for: level)).tag(level)
                }
            }
            Toggle(l10n.t("帧生成（实验性）"), isOn: frameGenerationBinding)
                .disabled(!FrameGenerationSupport.isSupported)
        } label: {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 36, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.13))
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(l10n.t("调整画面"))
    }

    private var metalFXUpscalingBinding: Binding<Bool> {
        Binding(
            get: { model.settings.metalFXUpscalingEnabled },
            set: { newValue in
                model.settings.metalFXUpscalingEnabled = newValue
                session.applyEnhancements(from: model.settings)
            }
        )
    }

    private var hdrToneMappingBinding: Binding<Bool> {
        Binding(
            get: { model.settings.hdrToneMappingEnabled && isHDRDisplayAvailable },
            set: { newValue in
                model.settings.hdrToneMappingEnabled = newValue
                session.applyEnhancements(from: model.settings)
            }
        )
    }

    private var sharpeningLevelBinding: Binding<SharpeningLevel> {
        Binding(
            get: { SharpeningLevel(strength: model.settings.sharpening) },
            set: { level in
                model.settings.sharpening = level.rawValue
                session.applyEnhancements(from: model.settings)
            }
        )
    }

    private var frameGenerationBinding: Binding<Bool> {
        Binding(
            get: { model.settings.frameGenerationEnabled && FrameGenerationSupport.isSupported },
            set: { newValue in
                model.settings.frameGenerationEnabled = newValue
                session.applyEnhancements(from: model.settings)
            }
        )
    }

    private var controllersPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t("手柄"))
                .font(.system(size: 13, weight: .semibold))

            if model.controllerHub.connectedControllers.isEmpty {
                Text(l10n.t("未检测到手柄。连接 XBOX 手柄后会自动生效。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.controllerHub.connectedControllers) { controller in
                    HStack(spacing: 8) {
                        Image(systemName: "gamecontroller.fill")
                        Text(controller.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Text(l10n.f("玩家 %@", String(Int(controller.slot) + 1)))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        if let battery = controller.batteryLevel {
                            Text("\(Int((battery * 100).rounded()))%")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                Toggle(
                    l10n.t("震动反馈"),
                    isOn: Binding(
                        get: { model.settings.rumbleEnabled },
                        set: { model.settings.rumbleEnabled = $0 }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(.appGreen)

                Spacer(minLength: 8)

                Button(l10n.t("查看键盘映射")) {
                    showControllers = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        showKeyboardMapping = true
                    }
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.mini)
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    // MARK: - Controls visibility

    private func revealControls() {
        guard session.phase == .streaming else { return }

        showControls = true
        hideControlsTask?.cancel()
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            showControls = false
        }
    }
}