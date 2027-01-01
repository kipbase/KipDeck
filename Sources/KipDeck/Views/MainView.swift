import SwiftUI

enum SidebarPage: Hashable {
    case consoles
    case settings(SettingsTab)
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    @State private var page: SidebarPage = MainView.initialPage

    private static var initialPage: SidebarPage {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["KIPDECK_MOCK_PAGE"] {
        case "settings-general": return .settings(.general)
        case "settings-streaming": return .settings(.streaming)
        case "settings-controller": return .settings(.controller)
        case "settings-about": return .settings(.about)
        default: return .consoles
        }
        #else
        return .consoles
        #endif
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 226)
            Rectangle()
                .fill(Color.appDivider)
                .frame(width: 1)
            detail
        }
        .background(AppAmbientBackground())
        .alert(
            l10n.t("串流已结束"),
            isPresented: Binding(
                get: { model.streamError != nil },
                set: { if !$0 { model.dismissStreamError() } }
            )
        ) {
            Button(l10n.t("好")) { model.dismissStreamError() }
        } message: {
            Text(model.streamError ?? "")
        }
        .alert(
            l10n.t("退出 PlayStation 账号？"),
            isPresented: Binding(
                get: { model.isConfirmingPlayStationSignOut },
                set: { if !$0 { model.cancelPlayStationSignOut() } }
            )
        ) {
            Button(l10n.t("取消"), role: .cancel) {
                model.cancelPlayStationSignOut()
            }
            Button(l10n.t("退出并删除主机"), role: .destructive) {
                model.confirmPlayStationSignOut()
            }
        } message: {
            Text(l10n.t("退出后会同时删除该账号绑定的 PlayStation 主机配置，且无法恢复。"))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 4) {
                SidebarRow(
                    icon: "gamecontroller.fill",
                    title: l10n.t("主机"),
                    isSelected: page == .consoles,
                    assetIcon: "MonitorGlyph"
                ) {
                    page = .consoles
                }
                .padding(.top, 16)

                Text(l10n.t("设置"))
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(Color.appTextMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.top, 18)
                    .padding(.bottom, 4)

                ForEach(SettingsTab.allCases) { tab in
                    SidebarRow(
                        icon: tab.icon,
                        title: l10n.title(for: tab),
                        isSelected: page == .settings(tab)
                    ) {
                        page = .settings(tab)
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            accountFooter
                .alert(
                    l10n.t("退出 XBOX 账号？"),
                    isPresented: Binding(
                        get: { model.isConfirmingXboxSignOut },
                        set: { if !$0 { model.cancelXboxSignOut() } }
                    )
                ) {
                    Button(l10n.t("取消"), role: .cancel) {
                        model.cancelXboxSignOut()
                    }
                    Button(l10n.t("退出登录"), role: .destructive) {
                        model.confirmXboxSignOut()
                    }
                } message: {
                    Text(l10n.t("退出后会删除该账号在本机的登录凭据，需要重新登录才能串流。"))
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
                .padding(.top, 10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.appSidebar)
    }

    private var accountFooter: some View {
        VStack(spacing: 10) {
            AccountSectionCard(
                platform: .xbox,
                accounts: model.xboxLinkedAccounts,
                onSelect: { account in
                    Task { await model.selectXboxAccount(id: account.id) }
                },
                onSignOut: model.requestXboxSignOut,
                onShowAchievements: { account in
                    model.showAchievements(for: account)
                }
            )
            AccountSectionCard(
                platform: .playstation,
                accounts: model.playStationLinkedAccounts,
                onSelect: { account in
                    Task { await model.selectPlayStationAccount(idBase64: account.id) }
                },
                onSignOut: model.requestPlayStationSignOut
            )
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch page {
        case .consoles:
            ConsolesView()
        case .settings(let tab):
            SettingsView(tab: tab)
        }
    }
}

private struct AccountSectionCard: View {
    let platform: StreamingPlatform
    let accounts: [LinkedAccount]
    var onSelect: ((LinkedAccount) -> Void)? = nil
    var onSignOut: (() -> Void)? = nil
    var onShowAchievements: ((LinkedAccount) -> Void)? = nil

    @Environment(\.localization) private var l10n

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(sectionTitle)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(
                            LinearGradient(
                                colors: platform.gradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    )
                    .shadow(color: platform.accentColor.opacity(0.35), radius: 4, y: 1)
                Spacer(minLength: 0)
            }

            if accounts.isEmpty {
                Text(l10n.t("暂无账号"))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appTextTertiary)
                    .padding(.horizontal, 2)
                    .padding(.vertical, 3)
            } else {
                VStack(spacing: 3) {
                    ForEach(accounts) { account in
                        accountRow(account)
                    }
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(
                    LinearGradient(
                        colors: [
                            platform.accentColor.opacity(0.24),
                            platform.accentColor.opacity(0.10)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .shadow(color: platform.accentColor.opacity(0.16), radius: 10, y: 3)
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        platform.accentColor.opacity(0.46),
                        platform.accentColor.opacity(0.16)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        }
    }

    private var sectionTitle: String {
        switch platform {
        case .xbox: l10n.t("XBOX 账号")
        case .playstation: l10n.t("PlayStation 账号")
        }
    }

    private func accountRow(_ account: LinkedAccount) -> some View {
        HStack(spacing: 8) {
            if let onShowAchievements {
                Button {
                    onShowAchievements(account)
                } label: {
                    AccountAvatar(url: account.avatarURL, size: 28, fallbackText: account.displayName)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(l10n.t("查看成就"))
            } else {
                AccountAvatar(url: account.avatarURL, size: 28, fallbackText: account.displayName)
            }

            Button {
                guard !account.isCurrent, let onSelect else { return }
                onSelect(account)
            } label: {
                HStack(spacing: 8) {
                    Text(account.displayName)
                        .font(.system(size: 13, weight: account.isCurrent ? .semibold : .medium))
                        .foregroundStyle(Color.appTextPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if account.isCurrent {
                        Text(l10n.t("当前"))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(platform.accentColor))
                    }

                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(account.isCurrent ? l10n.t("当前账号") : l10n.t("切换账号"))

            if account.isCurrent, let onSignOut {
                Button(action: onSignOut) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.appTextSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(l10n.t("退出登录"))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background {
            if account.isCurrent {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.appTextPrimary.opacity(0.06))
            }
        }
    }
}

struct AccountAvatar: View {
    let url: URL?
    var size: CGFloat = 34
    var fallbackText: String? = nil

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.appFillStrong)

            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.appStroke, lineWidth: 1))
    }

    @ViewBuilder
    private var fallback: some View {
        if let fallbackText, let initial = fallbackText.first {
            Text(String(initial).uppercased())
                .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.appTextPrimary)
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: size * 0.44))
                .foregroundStyle(Color.appTextPrimary)
        }
    }
}

struct SidebarRow: View {
    let icon: String
    let title: String
    let isSelected: Bool
    var assetIcon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let assetIcon {
                    Image(assetIcon)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 20)
                }
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(isSelected ? Color.appTextPrimary : Color.appTextSecondary)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .glassEffect(
                isSelected
                    ? .regular.tint(Color.appSelectionGlass).interactive()
                    : .identity,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}