import AppKit
import PSKit
import StreamKit
import SwiftUI

struct PSStreamView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    let playback: PSStreamPlayback

    @State private var showControls = true
    @State private var hideControlsTask: Task<Void, Never>?
    @State private var showStatistics = false
    @State private var showControllers = false
    @State private var showAudio = false
    @State private var audioDevices: [AudioOutputDevice] = []
    @State private var streamWindow: NSWindow?
    @State private var isHDRDisplayAvailable = false
    @State private var isConfirmingDisconnect = false
    @State private var powerOffConsoleOnDisconnect = false

    var body: some View {
        ZStack {
            Color.black

            StreamVideoView(renderer: playback.renderer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !playback.hasFirstFrame, playback.recoveryState == nil {
                PSConnectingOverlay(
                    consoleName: playback.console.name,
                    stage: playback.setupStage,
                    onCancel: { playback.disconnect() }
                )
            }

            if let recoveryState = playback.recoveryState {
                PSStreamRecoveryOverlay(
                    consoleName: playback.console.name,
                    state: recoveryState,
                    onRetry: { playback.retry() },
                    onExit: { playback.disconnect() }
                )
            }

            if showStatistics, playback.hasFirstFrame, playback.recoveryState == nil {
                PSStreamStatisticsOverlay(
                    statistics: playback.statistics,
                    generatedFramesPerSecond: playback.generatedFramesPerSecond,
                    displayLatencyMs: playback.displayLatencyMs
                )
                    .padding(.top, 16)
                    .padding(.leading, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if playback.hasFirstFrame, playback.recoveryState == nil {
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
            WindowAccessor(key: "ps-stream-window") { window in
                if streamWindow !== window {
                    streamWindow = window
                }
                refreshHDRDisplayAvailability()
            }
        )
        .sheet(isPresented: $isConfirmingDisconnect, onDismiss: {
            powerOffConsoleOnDisconnect = false
        }) {
            PSDisconnectConfirmationSheet(
                powerOffConsole: $powerOffConsoleOnDisconnect,
                onCancel: { isConfirmingDisconnect = false },
                onConfirm: {
                    let powerOffConsole = powerOffConsoleOnDisconnect
                    isConfirmingDisconnect = false
                    playback.disconnect(powerOffConsole: powerOffConsole)
                }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            guard let window = notification.object as? NSWindow, window === streamWindow else { return }
            refreshHDRDisplayAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshHDRDisplayAvailability()
        }
        .onKeyPress(.escape) {
            if playback.hasFirstFrame, playback.recoveryState == nil {
                requestDisconnect()
            } else {
                playback.disconnect()
            }
            return .handled
        }
        .onContinuousHover { phase in
            if case .active = phase {
                revealControls()
            }
        }
        .onAppear {
            refreshHDRDisplayAvailability()
            revealControls()
        }
        .onChange(of: model.settings.playStationHDRToneMappingEnabled) { _, _ in
            playback.applyEnhancements(from: model.settings)
        }
        .onDisappear {
            hideControlsTask?.cancel()
        }
        .onChange(of: playback.hasFirstFrame) { _, hasFirstFrame in
            if hasFirstFrame {
                revealControls()
            }
        }
        .onChange(of: playback.recoveryState) { _, recoveryState in
            if recoveryState == nil {
                revealControls()
            }
        }
        .onChange(of: showControllers) { _, isPresented in
            if isPresented {
                hideControlsTask?.cancel()
                showControls = true
            } else {
                revealControls()
            }
        }
        .onChange(of: showAudio) { _, isPresented in
            if isPresented {
                hideControlsTask?.cancel()
                showControls = true
            } else {
                revealControls()
            }
        }
        .animation(.easeOut(duration: 0.18), value: showControls)
        .animation(.easeOut(duration: 0.15), value: showStatistics)
    }

    private func requestDisconnect() {
        powerOffConsoleOnDisconnect = false
        isConfirmingDisconnect = true
    }

    private func refreshHDRDisplayAvailability() {
        let available = HDRDisplaySupport.supportsHDR(streamWindow?.screen)
        if isHDRDisplayAvailable != available {
            isHDRDisplayAvailable = available
        }
        playback.setHDRDisplayAvailable(available, using: model.settings)
    }

    // MARK: - Overlay bar

    private var controlBar: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(Color(red: 0.22, green: 0.90, blue: 0.45))
                .frame(width: 9, height: 9)
                .shadow(color: Color(red: 0.22, green: 0.90, blue: 0.45).opacity(0.85), radius: 5)

            Text(playback.console.name)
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
                audioDevices = AudioOutputDevices.all()
                showAudio.toggle()
            } label: {
                Image(systemName: model.settings.playStationVolume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(showAudio ? 1 : 0.92))
                    .frame(width: 36, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(showAudio ? 0.24 : 0.13))
                    )
            }
            .buttonStyle(.plain)
            .help(l10n.t("音频设置"))
            .popover(isPresented: $showAudio, arrowEdge: .bottom) {
                audioPopover
            }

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
                requestDisconnect()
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
            Toggle(l10n.t("HDR 色调映射"), isOn: playStationHDRToneMappingBinding)
                .disabled(playback.videoCodec != .h264 || !isHDRDisplayAvailable)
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
                playback.applyEnhancements(from: model.settings)
            }
        )
    }

    private var playStationHDRToneMappingBinding: Binding<Bool> {
        Binding(
            get: {
                model.settings.playStationHDRToneMappingEnabled
                    && isHDRDisplayAvailable
                    && playback.videoCodec == .h264
            },
            set: { newValue in
                model.settings.playStationHDRToneMappingEnabled = newValue
                playback.applyEnhancements(from: model.settings)
            }
        )
    }

    private var sharpeningLevelBinding: Binding<SharpeningLevel> {
        Binding(
            get: { SharpeningLevel(strength: model.settings.sharpening) },
            set: { level in
                model.settings.sharpening = level.rawValue
                playback.applyEnhancements(from: model.settings)
            }
        )
    }

    private var frameGenerationBinding: Binding<Bool> {
        Binding(
            get: { model.settings.frameGenerationEnabled && FrameGenerationSupport.isSupported },
            set: { newValue in
                model.settings.frameGenerationEnabled = newValue
                playback.applyEnhancements(from: model.settings)
            }
        )
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { model.settings.playStationVolume },
            set: { newValue in
                model.settings.playStationVolume = newValue
                playback.setVolume(newValue)
            }
        )
    }

    private var audioOutputDeviceBinding: Binding<String> {
        Binding(
            get: { model.settings.playStationAudioOutputDeviceUID },
            set: { newValue in
                model.settings.playStationAudioOutputDeviceUID = newValue
                playback.setAudioOutputDevice(uid: newValue.isEmpty ? nil : newValue)
            }
        )
    }

    private var audioPopoverDevices: [AudioOutputDevice] {
        let selectedUID = model.settings.playStationAudioOutputDeviceUID
        if !selectedUID.isEmpty, !audioDevices.contains(where: { $0.uid == selectedUID }) {
            return audioDevices + [AudioOutputDevice(id: 0, uid: selectedUID, name: l10n.t("不可用的音频设备"))]
        }
        return audioDevices
    }

    private var audioPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l10n.t("音频"))
                .font(.system(size: 13, weight: .semibold))

            HStack(spacing: 8) {
                Image(systemName: model.settings.playStationVolume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                Slider(value: volumeBinding, in: 0...1)
                    .controlSize(.small)

                Text("\(Int((model.settings.playStationVolume * 100).rounded()))%")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }

            Divider()

            Text(l10n.t("音频输出"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Picker(l10n.t("音频输出"), selection: audioOutputDeviceBinding) {
                Text(l10n.t("系统默认")).tag("")
                ForEach(audioPopoverDevices) { device in
                    Text(device.name).tag(device.uid)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { audioDevices = AudioOutputDevices.all() }
    }

    private var controllersPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t("手柄"))
                .font(.system(size: 13, weight: .semibold))

            if model.controllerHub.connectedControllers.isEmpty {
                Text(l10n.t("未检测到手柄。连接手柄到 Mac 后会自动生效。"))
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

            Toggle(
                l10n.t("震动反馈"),
                isOn: Binding(
                    get: { model.settings.rumbleEnabled },
                    set: { newValue in
                        model.settings.rumbleEnabled = newValue
                        model.setPlaybackRumbleEnabled(newValue)
                    }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(.appGreen)
        }
        .padding(14)
        .frame(width: 260)
        .onAppear { model.controllerHub.checkControllers() }
    }

    // MARK: - Controls visibility

    private func revealControls() {
        guard playback.hasFirstFrame else { return }

        showControls = true
        hideControlsTask?.cancel()
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, !showControllers, !showAudio else { return }
            showControls = false
        }
    }
}

/// Native confirmation sheet for leaving a PlayStation stream. The optional
/// checkbox asks the console to enter Rest Mode before the session is torn down.
private struct PSDisconnectConfirmationSheet: View {
    @Environment(\.localization) private var l10n
    @Binding var powerOffConsole: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("断开串流？"))
                .font(.headline)

            Text(l10n.t("确定要断开当前串流吗？"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle(l10n.t("断开后让主机进入待机"), isOn: $powerOffConsole)
                .toggleStyle(.checkbox)

            HStack(spacing: 12) {
                Spacer()
                Button(l10n.t("取消"), role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(l10n.t("断开"), role: .destructive, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 320)
        .presentationSizing(.fitted)
    }
}

/// Shown over the last stream frame while an interrupted session is reconnecting,
/// or after automatic recovery is exhausted so the user can retry or exit.
private struct PSStreamRecoveryOverlay: View {
    let consoleName: String
    let state: PSStreamRecoveryState
    let onRetry: () -> Void
    let onExit: () -> Void

    @Environment(\.localization) private var l10n

    var body: some View {
        VStack(spacing: 14) {
            switch state {
            case .reconnecting(let attempt, let total):
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)

                Text(l10n.f("正在重新连接 %@…", consoleName))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)

                Text(l10n.t("连接中断，正在尝试恢复串流"))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)

                if attempt > 0 {
                    Text(l10n.f("第 %@ / %@ 次尝试", String(attempt), String(total)))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .monospacedDigit()
                }

                Button(action: onExit) {
                    Text(l10n.t("退出串流"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 22)
                        .frame(height: 34)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)

            case .failed(let message, let canRetry):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))

                Text(l10n.t("串流已中断"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)

                Text(l10n.t(message))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    if canRetry {
                        Button(action: onRetry) {
                            Text(l10n.t("重新连接"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 22)
                                .frame(height: 34)
                                .background(Capsule().fill(Color.appPlayStationBlueBright))
                        }
                        .buttonStyle(.plain)
                    }

                    Button(action: onExit) {
                        Text(l10n.t("退出串流"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 22)
                            .frame(height: 34)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
        }
        .frame(minWidth: 300, maxWidth: 420)
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.90))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 24, y: 12)
        .environment(\.colorScheme, .dark)
    }
}

/// PlayStation-specific connection overlay. Unity/ESTABLISHMENT stages here follow
/// PS Remote Play (session init → ctrl → switch ack → Takion UDP → BANG/StreamInfo),
/// unlike the Xbox WebRTC stage list.
private struct PSConnectingOverlay: View {
    let consoleName: String
    let stage: PSStreamSetupStage
    let onCancel: () -> Void

    @Environment(\.localization) private var l10n

    private let stages = PSStreamSetupStage.allCases

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)

            Text(l10n.f("正在连接 %@…", consoleName))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)

            Text(l10n.t("正在与 PlayStation 主机建立远程游玩会话"))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 9) {
                ForEach(stages, id: \.self) { item in
                    let state = state(for: item)
                    HStack(spacing: 10) {
                        PSStepDot(state: state)
                        Text(title(for: item))
                            .font(.system(size: 12, weight: state == .active ? .semibold : .regular))
                            .foregroundStyle(textColor(for: state))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 220, alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.top, 4)
            .transaction { $0.disablesAnimations = true }

            Button(action: onCancel) {
                Text(l10n.t("取消"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 22)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(minWidth: 300)
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.64))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 24, y: 12)
        .environment(\.colorScheme, .dark)
    }

    private func state(for item: PSStreamSetupStage) -> PSStepState {
        if item.rawValue < stage.rawValue { return .completed }
        if item.rawValue == stage.rawValue { return .active }
        return .pending
    }

    private func title(for item: PSStreamSetupStage) -> String {
        switch item {
        case .preparingSession: l10n.t("初始化远程会话")
        case .controlChannel: l10n.t("建立控制通道")
        case .takionHandshake: l10n.t("Takion 传输握手")
        case .streamSetup: l10n.t("交换串流密钥")
        case .waitingForFirstFrame: l10n.t("等待首帧画面")
        case .streaming: l10n.t("接收画面")
        }
    }

    private func textColor(for state: PSStepState) -> Color {
        switch state {
        case .pending: .white.opacity(0.34)
        case .active: .white.opacity(0.96)
        case .completed: .white.opacity(0.70)
        }
    }
}

private enum PSStepState {
    case pending
    case active
    case completed
}

private struct PSStepDot: View {
    let state: PSStepState

    var body: some View {
        Group {
            switch state {
            case .pending:
                Circle()
                    .fill(Color.appProgressPending)
                    .frame(width: 6.5, height: 6.5)
            case .completed:
                Circle()
                    .fill(Color.appProgressDone)
                    .frame(width: 8, height: 8)
                    .shadow(color: Color.appProgressDone.opacity(0.35), radius: 3)
            case .active:
                // Static glowing dot: no phaseAnimator/layout animation so it
                // cannot fly in from the left when the overlay first appears.
                Circle()
                    .fill(Color.appProgressActive)
                    .frame(width: 9, height: 9)
                    .shadow(color: Color.appProgressActive.opacity(0.65), radius: 5)
            }
        }
        .frame(width: 10, height: 10)
    }
}
