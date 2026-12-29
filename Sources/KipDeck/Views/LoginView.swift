import SwiftUI
import XboxKit

enum LoginPlatform: String, CaseIterable {
    case xbox = "xbox"
    case playStation = "playstation"
}

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n

    @State private var selectedPlatform: LoginPlatform?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.appLoginGradientTop, Color.appLoginGradientBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            GeometryReader { proxy in
                ZStack {
                    HStack(spacing: 0) {
                        platformPane(.xbox, totalWidth: proxy.size.width, height: proxy.size.height)
                        platformPane(.playStation, totalWidth: proxy.size.width, height: proxy.size.height)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)

                    if selectedPlatform == nil {
                        centerDivider
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                    }
                }
            }

            if let selected = selectedPlatform {
                backButton(for: selected)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 24)
                    .padding(.top, 18)
                    .transition(.opacity)
            } else if model.canReturnToMainFromLogin {
                backToMainButton
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 24)
                    .padding(.top, 18)
                    .transition(.opacity)
            }
        }
        .onAppear {
            applyDebugSelectionIfNeeded()
        }
    }

    private var centerDivider: some View {
        LinearGradient(
            stops: [
                .init(color: Color.appDivider.opacity(0), location: 0),
                .init(color: Color.appDivider, location: 0.14),
                .init(color: Color.appDivider, location: 0.86),
                .init(color: Color.appDivider.opacity(0), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(width: 1)
    }

    private func platformPane(
        _ platform: LoginPlatform,
        totalWidth: CGFloat,
        height: CGFloat
    ) -> some View {
        let isSelected = selectedPlatform == platform
        let isCollapsed = selectedPlatform != nil && !isSelected
        let width = paneWidth(for: platform, totalWidth: totalWidth)

        return ZStack {
            PlatformPaneBackdrop(platform: platform)

            Group {
                if isSelected {
                    detailContent(for: platform)
                        .transition(.opacity)
                } else {
                    PlatformChoiceContent(platform: platform) {
                        select(platform)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: width, height: height)
        .clipped()
        .opacity(isCollapsed ? 0 : 1)
        .allowsHitTesting(!isCollapsed)
    }

    private func paneWidth(for platform: LoginPlatform, totalWidth: CGFloat) -> CGFloat {
        guard let selectedPlatform else {
            return max(0, totalWidth / 2)
        }
        return selectedPlatform == platform ? totalWidth : 0
    }

    @ViewBuilder
    private func detailContent(for platform: LoginPlatform) -> some View {
        switch platform {
        case .xbox:
            XboxDetailContent()
        case .playStation:
            PlayStationDetailContent()
        }
    }

    private func backButton(for platform: LoginPlatform) -> some View {
        Button {
            if platform == .xbox {
                model.cancelSignIn()
            } else {
                model.cancelPlayStationSignIn()
            }
            withAnimation(.snappy(duration: 0.28, extraBounce: 0.02)) {
                selectedPlatform = nil
            }
        } label: {
            backButtonLabel
        }
        .buttonStyle(.plain)
        .help(l10n.t("返回平台选择"))
    }

    private var backToMainButton: some View {
        Button {
            model.cancelAddingAccount()
        } label: {
            backButtonLabel
        }
        .buttonStyle(.plain)
        .help(l10n.t("返回主界面"))
    }

    private var backButtonLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left")
                .font(.system(size: 12, weight: .semibold))
            Text(l10n.t("返回"))
                .font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(Color.appTextPrimary)
        .padding(.horizontal, 13)
        .frame(height: 32)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private func select(_ platform: LoginPlatform) {
        withAnimation(.snappy(duration: 0.30, extraBounce: 0.02)) {
            selectedPlatform = platform
        }
    }

    private func applyDebugSelectionIfNeeded() {
        #if DEBUG
        guard selectedPlatform == nil,
              let raw = ProcessInfo.processInfo.environment["KIPDECK_MOCK_LOGIN_PLATFORM"],
              let platform = LoginPlatform(rawValue: raw) else {
            return
        }
        selectedPlatform = platform
        #endif
    }
}

extension LoginPlatform {
    var accentColor: Color {
        switch self {
        case .xbox: Color.appXboxGreenBright
        case .playStation: Color.appPlayStationBlueBright
        }
    }

    var buttonTint: Color {
        switch self {
        case .xbox: Color.appGreen.opacity(0.20)
        case .playStation: Color.appPlayStationBlueBright.opacity(0.20)
        }
    }

    var ambientColor: Color {
        switch self {
        case .xbox: Color.appAmbientGreen
        case .playStation: Color.appAmbientBlue
        }
    }

    var badgeGlyphSize: CGFloat {
        switch self {
        case .xbox: 86
        case .playStation: 92
        }
    }

    var buttonGlyphSize: CGFloat {
        switch self {
        case .xbox: 18
        case .playStation: 19
        }
    }

    var glyphGradient: LinearGradient {
        switch self {
        case .xbox:
            LinearGradient(
                colors: [Color.appGreen, Color.appLogoHighlight],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .playStation:
            LinearGradient(
                colors: [Color.appPlayStationBlueBright, Color.appPlayStationBlue],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var titleKey: String {
        switch self {
        case .xbox: "连接你的 XBOX"
        case .playStation: "连接你的 PlayStation"
        }
    }

    var subtitleKey: String {
        switch self {
        case .xbox: "使用 Microsoft 账号登录，获取你的主机列表"
        case .playStation: "使用 PSN 账号登录，管理你的 PlayStation 主机"
        }
    }

    var choiceButtonTitleKey: String {
        switch self {
        case .xbox: "登录 XBOX"
        case .playStation: "登录 PlayStation"
        }
    }
}

private struct PlatformPaneBackdrop: View {
    let platform: LoginPlatform

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.appLoginGradientTop, Color.appLoginGradientBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                colors: [platform.accentColor.opacity(0.10), .clear],
                startPoint: .top,
                endPoint: .bottom
            )

            GeometryReader { proxy in
                Circle()
                    .fill(platform.ambientColor)
                    .frame(width: 480, height: 480)
                    .blur(radius: 160)
                    .position(
                        x: proxy.size.width / 2,
                        y: proxy.size.height * 0.38
                    )
            }
        }
    }
}

private struct PlatformGlyph: View {
    let platform: LoginPlatform
    var size: CGFloat

    var body: some View {
        Group {
            switch platform {
            case .xbox:
                Image("XboxGlyph")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(platform.glyphGradient)
            case .playStation:
                Image(systemName: "playstation.logo")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(platform.glyphGradient)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct PlatformLogoBadge: View {
    let platform: LoginPlatform

    var body: some View {
        PlatformGlyph(platform: platform, size: platform.badgeGlyphSize)
            .frame(width: 132, height: 132)
            .background(
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.appLogoTileTop, Color.appLogoTileBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(Color.appLogoStroke, lineWidth: 1)
            )
            .shadow(color: Color.appShadow, radius: 24, y: 12)
    }
}

private struct PlatformChoiceContent: View {
    @Environment(\.localization) private var l10n
    let platform: LoginPlatform
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            PlatformLogoBadge(platform: platform)

            Text(l10n.t(platform.titleKey))
                .font(.system(size: 30, weight: .bold))
                .padding(.top, 28)

            Text(l10n.t(platform.subtitleKey))
                .font(.system(size: 14))
                .foregroundStyle(Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 10)

            Button(action: action) {
                HStack(spacing: 10) {
                    PlatformGlyph(platform: platform, size: platform.buttonGlyphSize)
                    Text(l10n.t(platform.choiceButtonTitleKey))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                }
                .frame(width: 320, height: 50)
                .glassEffect(
                    .regular.tint(platform.buttonTint).interactive(),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 30)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct XboxDetailContent: View {
    @Environment(\.localization) private var l10n

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            PlatformLogoBadge(platform: .xbox)

            Text(l10n.t("连接你的 XBOX"))
                .font(.system(size: 30, weight: .bold))
                .padding(.top, 30)

            Text(l10n.t("使用 Microsoft 账号登录，获取你的主机列表"))
                .font(.system(size: 14))
                .foregroundStyle(Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 10)

            XboxSignInArea()
                .padding(.top, 30)

            Spacer()

            LoginFooter()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct XboxSignInArea: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n

    var body: some View {
        switch model.signInPhase {
        case .waiting(let prompt):
            DeviceCodePanel(prompt: prompt)
        case .starting:
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.small)
                Text(l10n.t("正在获取登录代码…"))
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
                        Text(l10n.t("使用 Microsoft 账号登录"))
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

                Text(l10n.t("将打开浏览器完成授权，登录后自动返回应用"))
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
            Text(l10n.t("或继续使用已保存的账号"))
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

private struct PlayStationDetailContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n

    @State private var redirectInput = ""
    @FocusState private var isInputFocused: Bool

    private var isSigningIn: Bool {
        if case .signingIn = model.psSignInPhase {
            return true
        }
        return false
    }

    private var canSubmit: Bool {
        !redirectInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSigningIn
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            PlatformLogoBadge(platform: .playStation)

            Text(l10n.t("连接你的 PlayStation"))
                .font(.system(size: 30, weight: .bold))
                .padding(.top, 30)

            Text(l10n.t("使用 PSN 账号登录，管理你的 PlayStation 主机"))
                .font(.system(size: 14))
                .foregroundStyle(Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 10)

            signInCard
                .padding(.top, 30)

            Spacer()

            LoginFooter()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var signInCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.t("1. 打开 PSN 登录页面"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)

                Button {
                    model.openPlayStationLoginPage()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "globe")
                            .font(.system(size: 13, weight: .semibold))
                        Text(l10n.t("打开 PSN 登录页面"))
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .glassEffect(
                        .regular.tint(Color.appPlayStationBlueBright.opacity(0.16)).interactive(),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)

                Text(l10n.t("在浏览器中登录你的 PSN 账号。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.appTextTertiary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.t("2. 粘贴登录后的链接"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)

                HStack(alignment: .top, spacing: 8) {
                    TextField(l10n.t("粘贴登录后的回调链接"), text: $redirectInput, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.appTextPrimary)
                        .lineLimit(1...3)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.appFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.appStroke, lineWidth: 1)
                        )
                        .focused($isInputFocused)
                        .onSubmit {
                            submitIfPossible()
                        }
                        .onChange(of: redirectInput) { _, _ in
                            model.clearPlayStationSignInFailure()
                        }

                    Button {
                        pasteFromClipboard()
                    } label: {
                        Text(l10n.t("粘贴"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.appTextPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.appFillStrong)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.appStroke, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSigningIn)
                }

                Text(l10n.t("登录完成后浏览器会跳转到 remoteplay.dl.playstation.net。复制地址栏中的完整链接粘贴到上面。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.appTextTertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if case .failed(let message) = model.psSignInPhase {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appErrorText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                submit()
            } label: {
                HStack(spacing: 8) {
                    if isSigningIn {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(isSigningIn ? l10n.t("正在完成 PSN 登录…") : l10n.t("完成登录"))
                        .font(.system(size: 14.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.appPlayStationBlueBright, Color.appPlayStationBlue],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .opacity(canSubmit ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit)
        }
        .padding(24)
        .frame(width: 460)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func pasteFromClipboard() {
        if let string = NSPasteboard.general.string(forType: .string), !string.isEmpty {
            redirectInput = string
            model.clearPlayStationSignInFailure()
        }
    }

    private func submitIfPossible() {
        guard canSubmit else { return }
        submit()
    }

    private func submit() {
        isInputFocused = false
        model.beginPlayStationSignIn(redirectInput: redirectInput)
    }
}

private struct LoginFooter: View {
    @Environment(\.localization) private var l10n

    var body: some View {
        Text(l10n.f("%@ %@ · 非官方客户端", AppConfig.displayName, AppConfig.version))
            .font(.system(size: 11))
            .foregroundStyle(Color.appTextMuted)
            .padding(.bottom, 22)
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
    @Environment(\.localization) private var l10n
    let prompt: DeviceCodePrompt

    var body: some View {
        VStack(spacing: 16) {
            Text(l10n.t("在浏览器中打开并输入以下代码"))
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
                    Text(l10n.t("重新打开浏览器"))
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 168, height: 36)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.appGreen.opacity(0.92)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    model.cancelSignIn()
                } label: {
                    Text(l10n.t("取消"))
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
                Text(l10n.t("等待浏览器完成授权…"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        .padding(26)
        .frame(width: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}