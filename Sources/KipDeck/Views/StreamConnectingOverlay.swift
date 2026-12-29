import StreamKit
import SwiftUI

/// Waiting screen shown while the stream session is being provisioned and connected.
struct StreamConnectingOverlay: View {
    let consoleName: String
    let phase: StreamPhase
    let startupStage: StreamStartupStage
    let onCancel: () -> Void

    @Environment(\.localization) private var l10n

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)

            Text(primaryStatusText)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)

            if let secondaryStatusText {
                Text(secondaryStatusText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }

            StartupProgressList(currentStage: startupStage)
                .padding(.top, 4)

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

    private var primaryStatusText: String {
        if phase == .streaming {
            return l10n.t("正在等待画面…")
        }
        return l10n.f("正在连接 %@…", consoleName)
    }

    private var secondaryStatusText: String? {
        if phase == .streaming {
            return l10n.t("码流已建立，正在等待第一帧画面")
        }
        if case .queued = phase {
            return l10n.t("主机正在准备串流会话，请稍候…")
        }
        switch startupStage {
        case .preparingConnection, .requestingSession:
            return l10n.t("待机的主机会先自动唤醒，可能需要约 30 秒")
        default:
            return nil
        }
    }
}

private struct StartupProgressList: View {
    let currentStage: StreamStartupStage

    @Environment(\.localization) private var l10n

    private let stages = StreamStartupStage.allCases

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(stages, id: \.self) { stage in
                let state = state(for: stage)
                HStack(spacing: 10) {
                    StartupStepDot(state: state)
                        .animation(.easeInOut(duration: 0.2), value: state)
                    Text(l10n.title(for: stage))
                        .font(.system(size: 12, weight: state == .active ? .semibold : .regular))
                        .foregroundStyle(textColor(for: state))
                        .lineLimit(1)
                }
            }
        }
        .frame(minWidth: 220, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func state(for stage: StreamStartupStage) -> StartupStepState {
        guard let currentIndex = stages.firstIndex(of: currentStage),
              let stageIndex = stages.firstIndex(of: stage)
        else {
            return .pending
        }

        if stageIndex < currentIndex {
            return .completed
        }
        if stageIndex == currentIndex {
            return .active
        }
        return .pending
    }

    private func textColor(for state: StartupStepState) -> Color {
        switch state {
        case .pending: .white.opacity(0.34)
        case .active: .white.opacity(0.96)
        case .completed: .white.opacity(0.70)
        }
    }
}

private enum StartupStepState {
    case pending
    case active
    case completed
}

private struct StartupStepDot: View {
    let state: StartupStepState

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
                Circle()
                    .fill(Color.appProgressActive)
                    .frame(width: 9, height: 9)
                    .shadow(color: Color.appProgressActive.opacity(0.65), radius: 5)
                    .phaseAnimator([false, true]) { content, phase in
                        content
                            .opacity(phase ? 0.58 : 1.0)
                            .scaleEffect(phase ? 0.88 : 1.0)
                    } animation: { _ in
                        .easeInOut(duration: 0.85)
                    }
            }
        }
        .frame(width: 10, height: 10)
    }
}