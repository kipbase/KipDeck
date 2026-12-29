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

    var body: some View {
        ZStack {
            Color.black

            StreamVideoView(renderer: playback.renderer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !playback.hasFirstFrame {
                PSConnectingOverlay(
                    consoleName: playback.console.name,
                    stage: playback.setupStage,
                    onCancel: { playback.disconnect() }
                )
            }

            if showStatistics, playback.hasFirstFrame {
                PSStreamStatisticsOverlay(statistics: playback.statistics)
                    .padding(.top, 16)
                    .padding(.leading, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if playback.hasFirstFrame {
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
        .onKeyPress(.escape) {
            playback.disconnect()
            return .handled
        }
        .onContinuousHover { phase in
            if case .active = phase {
                revealControls()
            }
        }
        .onAppear {
            if model.settings.hideCursor {
                NSCursor.hide()
            }
            revealControls()
        }
        .onDisappear {
            hideControlsTask?.cancel()
            if model.settings.hideCursor {
                NSCursor.unhide()
            }
        }
        .onChange(of: playback.hasFirstFrame) { _, hasFirstFrame in
            if hasFirstFrame {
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
        .animation(.easeOut(duration: 0.18), value: showControls)
        .animation(.easeOut(duration: 0.15), value: showStatistics)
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
                playback.disconnect()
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
            guard !Task.isCancelled, !showControllers else { return }
            showControls = false
        }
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
