import SwiftUI
import XboxKit

struct LoginView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.appLoginGradientTop, Color.appLoginGradientBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                Image("XboxGlyph")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 86, height: 86)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.appGreen, Color.appLogoHighlight],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 132, height: 132)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .shadow(color: Color.appShadow, radius: 24, y: 12)

                Text("连接你的 XBOX")
                    .font(.system(size: 30, weight: .bold))
                    .padding(.top, 30)

                Text("使用 Microsoft 账号登录，获取你的主机列表")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.top, 10)

                signInArea
                    .padding(.top, 30)

                Spacer()

                Text("\(AppConfig.displayName) \(AppConfig.version) · 非官方客户端")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appTextMuted)
                    .padding(.bottom, 22)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var signInArea: some View {
        switch model.signInPhase {
        case .waiting(let prompt):
            DeviceCodePanel(prompt: prompt)
        case .starting:
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.small)
                Text("正在获取登录代码…")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appTextSecondary)
            }
            .frame(width: 380, height: 150)
        case .idle, .failed:
            VStack(spacing: 0) {
                Button {
                    model.clearSignInFailure()
                    model.beginSignIn()
                } label: {
                    HStack(spacing: 10) {
                        MicrosoftGlyph()
                        Text("使用 Microsoft 账号登录")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.appTextPrimary)
                    }
                    .frame(width: 340, height: 50)
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                if case .failed(let message) = model.signInPhase {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appErrorText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                        .padding(.top, 12)
                }

                Text("将打开浏览器完成授权，登录后自动返回应用")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextTertiary)
                    .padding(.top, 14)

                if !model.savedAccounts.isEmpty {
                    savedAccounts
                        .padding(.top, 26)
                }
            }
        }
    }

    private var savedAccounts: some View {
        VStack(spacing: 8) {
            Text("或继续使用已保存的账号")
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextTertiary)

            ForEach(model.savedAccounts, id: \.xuid) { account in
                Button {
                    Task { await model.signIn(as: account) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color.appTextSecondary)
                        Text(model.savedGamertags[account.xuid] ?? account.xuid)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.appTextPrimary)
                    }
                    .frame(width: 340, height: 40)
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct MicrosoftGlyph: View {
    var body: some View {
        VStack(spacing: 1.5) {
            HStack(spacing: 1.5) {
                Rectangle().fill(Color(red: 0.95, green: 0.31, blue: 0.13))
                Rectangle().fill(Color(red: 0.50, green: 0.73, blue: 0.0))
            }
            HStack(spacing: 1.5) {
                Rectangle().fill(Color(red: 0.0, green: 0.64, blue: 0.94))
                Rectangle().fill(Color(red: 1.0, green: 0.73, blue: 0.0))
            }
        }
        .frame(width: 18, height: 18)
    }
}

private struct DeviceCodePanel: View {
    @Environment(AppModel.self) private var model
    let prompt: DeviceCodePrompt

    var body: some View {
        VStack(spacing: 16) {
            Text("在浏览器中打开并输入以下代码")
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextSecondary)

            Text(prompt.userCode)
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .tracking(4)
                .foregroundStyle(Color.appTextPrimary)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.appFill)
                )
                .textSelection(.enabled)

            HStack(spacing: 10) {
                Button {
                    model.openVerificationPage(for: prompt)
                } label: {
                    Text("重新打开浏览器")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 168, height: 36)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.appGreen.opacity(0.92)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    model.cancelSignIn()
                } label: {
                    Text("取消")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 110, height: 36)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.appFill))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.appStroke))
                        .foregroundStyle(Color.appTextPrimary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("等待浏览器完成授权…")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        .padding(26)
        .frame(width: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}