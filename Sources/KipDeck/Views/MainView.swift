import SwiftUI

enum SidebarPage: Hashable {
    case consoles
    case settings(SettingsTab)
}

struct MainView: View {
    @Environment(AppModel.self) private var model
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
            "串流已结束",
            isPresented: Binding(
                get: { model.streamError != nil },
                set: { if !$0 { model.dismissStreamError() } }
            )
        ) {
            Button("好") { model.dismissStreamError() }
        } message: {
            Text(model.streamError ?? "")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 4) {
                SidebarRow(
                    icon: "gamecontroller.fill",
                    title: "主机",
                    isSelected: page == .consoles,
                    assetIcon: "MonitorGlyph"
                ) {
                    page = .consoles
                }
                .padding(.top, 16)

                Text("设置")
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
                        title: tab.title,
                        isSelected: page == .settings(tab)
                    ) {
                        page = .settings(tab)
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            accountFooter
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.appSidebar)
    }

    private var accountFooter: some View {
        HStack(spacing: 10) {
            AccountAvatar(url: model.avatarURL)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.gamertag)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                Text("Microsoft 账号")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appTextTertiary)
            }

            Spacer(minLength: 4)

            Button {
                model.signOut()
            } label: {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.appTextSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("退出登录")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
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

private struct AccountAvatar: View {
    let url: URL?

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
        .frame(width: 34, height: 34)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.appStroke, lineWidth: 1))
    }

    private var fallback: some View {
        Image(systemName: "person.fill")
            .font(.system(size: 15))
            .foregroundStyle(Color.appTextPrimary)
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