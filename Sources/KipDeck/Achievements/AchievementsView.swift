import AppKit
import SwiftUI

// MARK: - Image preview

private enum AchievementPreviewKind: Sendable {
    case icon
    case cover
    case hero
}

private struct AchievementPreviewItem: Identifiable {
    let id = UUID()
    let url: URL
    let kind: AchievementPreviewKind
    let name: String
}

private struct AchievementPreviewActionKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (URL, AchievementPreviewKind, String) -> Void = { _, _, _ in }
}

private extension EnvironmentValues {
    var showAchievementPreview: @MainActor @Sendable (URL, AchievementPreviewKind, String) -> Void {
        get { self[AchievementPreviewActionKey.self] }
        set { self[AchievementPreviewActionKey.self] = newValue }
    }
}

/// Strips the CDN resize/format parameters so the original artwork is fetched.
private func originalResolutionURL(_ url: URL) -> URL {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
    components.queryItems = components.queryItems?.filter {
        !["w", "h", "mode", "format", "q"].contains($0.name)
    }
    return components.url ?? url
}

// MARK: - Filters

enum AchievementGameFilter: String, CaseIterable, Identifiable {
    case all
    case inProgress
    case completed
    case mythic

    var id: String { rawValue }

    func title(_ l10n: AppLocalization) -> String {
        switch self {
        case .all: l10n.t("全部")
        case .inProgress: l10n.t("进行中")
        case .completed: l10n.t("已完成")
        case .mythic: l10n.t("神话")
        }
    }
}

enum AchievementStatusFilter: String, CaseIterable, Identifiable {
    case all
    case unlocked
    case locked

    var id: String { rawValue }

    func title(_ l10n: AppLocalization) -> String {
        switch self {
        case .all: l10n.t("全部")
        case .unlocked: l10n.t("已解锁")
        case .locked: l10n.t("未解锁")
        }
    }
}

/// Filters achievements by whether they belong to the base game (the set
/// required for the title's Mythic completion) or to add-ons.
enum AchievementScopeFilter: String, CaseIterable, Identifiable {
    case all
    case mythic
    case nonMythic

    var id: String { rawValue }

    func title(_ l10n: AppLocalization) -> String {
        switch self {
        case .all: l10n.t("全部")
        case .mythic: l10n.t("神话成就")
        case .nonMythic: l10n.t("非神话成就")
        }
    }
}

// MARK: - Root view

/// Two-pane achievements window: game list on the left, selected game's
/// achievements on the right. Design prototype backed by mock data.
struct AchievementsView: View {
    let accountName: String
    let accountAvatarURL: URL?
    let accountGamerscore: Int
    let games: [AchievementGame]

    @Environment(\.localization) private var l10n
    @State private var selectedGameID: String?
    @State private var searchText = ""
    @State private var gameFilter: AchievementGameFilter = .all
    @State private var statusFilter: AchievementStatusFilter = .all
    @State private var scopeFilter: AchievementScopeFilter = .all
    @State private var previewItem: AchievementPreviewItem?

    private var filteredGames: [AchievementGame] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return games.filter { game in
            switch gameFilter {
            case .all:
                break
            case .inProgress:
                if game.progress >= 1 { return false }
            case .completed:
                if game.progress < 1 { return false }
            case .mythic:
                if !game.isMythic { return false }
            }
            return query.isEmpty || game.title.localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedGame: AchievementGame? {
        let id = selectedGameID ?? games.first?.id
        return games.first { $0.id == id }
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 320)
                Rectangle()
                    .fill(Color.appDivider)
                    .frame(width: 1)
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .environment(\.showAchievementPreview) { url, kind, name in
                withAnimation(.easeOut(duration: 0.16)) {
                    previewItem = AchievementPreviewItem(url: url, kind: kind, name: name)
                }
            }

            if let previewItem {
                AchievementImageLightbox(item: previewItem) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        self.previewItem = nil
                    }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .background(AppAmbientBackground())
        .frame(minWidth: 920, minHeight: 600)
        .onAppear {
            if selectedGameID == nil {
                selectedGameID = games.first?.id
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            accountHeader
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 14)

            searchField
                .padding(.horizontal, 12)

            Picker("", selection: $gameFilter) {
                ForEach(AchievementGameFilter.allCases) { filter in
                    Text(filter.title(l10n)).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.top, 10)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(filteredGames) { game in
                        GameListRow(game: game, isSelected: game.id == selectedGame?.id) {
                            selectedGameID = game.id
                        }
                    }
                    if filteredGames.isEmpty {
                        Text(l10n.t("没有匹配的游戏"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appTextTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 28)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .padding(.top, 10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.appSidebar)
    }

    private var accountHeader: some View {
        HStack(spacing: 10) {
            AccountAvatar(url: accountAvatarURL, size: 40, fallbackText: accountName)
            VStack(alignment: .leading, spacing: 2) {
                Text(accountName)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Image("GamerscoreBadge")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 11, height: 11)
                    Text("\(accountGamerscore.formatted()) · \(l10n.t("XBOX 成就"))")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.appTextSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.appTextTertiary)
            TextField(l10n.t("搜索游戏"), text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.appTextPrimary)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.appFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.appStroke, lineWidth: 1)
        )
    }

    // MARK: Detail pane

    @ViewBuilder
    private var detailPane: some View {
        if let game = selectedGame {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    GameHeroHeader(game: game)
                    VStack(alignment: .leading, spacing: 14) {
                        controlsRow(for: game)
                        achievementsList(for: game)
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "trophy")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(Color.appTextMuted)
                Text(l10n.t("选择左侧的游戏查看成就"))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appTextSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func controlsRow(for game: AchievementGame) -> some View {
        let visibleCount = filteredAchievements(for: game).count
        return HStack(spacing: 12) {
            Picker("", selection: $statusFilter) {
                ForEach(AchievementStatusFilter.allCases) { filter in
                    Text(filter.title(l10n)).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()

            Spacer(minLength: 8)

            Text(l10n.f("%@ / %@ 项", "\(visibleCount)", "\(scopedAchievements(for: game).count)"))
                .font(.system(size: 11))
                .foregroundStyle(Color.appTextTertiary)

            Menu {
                ForEach(AchievementScopeFilter.allCases) { filter in
                    Button {
                        scopeFilter = filter
                    } label: {
                        if scopeFilter == filter {
                            Label(filter.title(l10n), systemImage: "checkmark")
                        } else {
                            Text(filter.title(l10n))
                        }
                    }
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(scopeFilter == .all ? Color.appTextSecondary : Color.appAccentText)
                    .frame(width: 26, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(l10n.t("筛选成就"))
        }
    }

    private func scopedAchievements(for game: AchievementGame) -> [GameAchievement] {
        switch scopeFilter {
        case .all:
            game.achievements
        case .mythic:
            game.achievements.filter { $0.countsTowardMythic ?? true }
        case .nonMythic:
            game.achievements.filter { !($0.countsTowardMythic ?? true) }
        }
    }

    private func filteredAchievements(for game: AchievementGame) -> [GameAchievement] {
        let scoped = scopedAchievements(for: game)
        switch statusFilter {
        case .all:
            return scoped
        case .unlocked:
            return scoped.filter(\.isUnlocked)
        case .locked:
            return scoped.filter { !$0.isUnlocked }
        }
    }

    @ViewBuilder
    private func achievementsList(for game: AchievementGame) -> some View {
        let items = filteredAchievements(for: game)
        if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "trophy")
                    .font(.system(size: 24))
                    .foregroundStyle(Color.appTextMuted)
                Text(l10n.t("没有符合条件的成就"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.appTextSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else {
            LazyVStack(spacing: 8) {
                ForEach(items) { item in
                    AchievementRow(item: item)
                        // Achievement ids repeat across games (e.g. "1", "2"),
                        // so include the title id to keep row state separate.
                        .id("\(game.id)-\(item.id)")
                }
            }
        }
    }
}

// MARK: - Sidebar row

private struct GameListRow: View {
    let game: AchievementGame
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.localization) private var l10n
    @Environment(\.showAchievementPreview) private var showPreview
    @State private var isCoverHovered = false

    /// Only the selected game's cover advertises (and opens) the lightbox;
    /// other covers behave like the rest of the row and select the game.
    private var showsCoverGlow: Bool {
        isSelected && isCoverHovered
    }

    var body: some View {
        HStack(spacing: 12) {
            // Xbox box art is 2:3 portrait; show it uncropped and let the
            // row grow to fit it.
            GameCoverView(assetName: game.coverAsset, url: game.coverURL, cornerRadius: 6)
                .frame(width: 58, height: 87)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.appXboxGreen.opacity(showsCoverGlow ? 0.9 : 0), lineWidth: 1.5)
                )
                .shadow(color: Color.appXboxGreen.opacity(showsCoverGlow ? 0.7 : 0), radius: showsCoverGlow ? 9 : 0)
                .scaleEffect(showsCoverGlow ? 1.03 : 1)
                .animation(.easeOut(duration: 0.16), value: showsCoverGlow)
                .onHover { isCoverHovered = $0 }
                .onTapGesture {
                    if isSelected, let url = game.coverURL {
                        showPreview(originalResolutionURL(url), .cover, game.title)
                    } else {
                        action()
                    }
                }
                .help(isSelected ? l10n.t("查看大图") : game.title)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    if game.showsMythicBadge {
                        Image("MythicBadge")
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 16, height: 16)
                    }
                    Text(game.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(Int((game.progress * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(game.progress >= 1 ? Color.appAccentText : Color.appTextSecondary)
                }

                AchievementProgressBar(progress: game.progress, height: 3)

                Text("\(game.unlockedCount)/\(game.totalCount) \(l10n.t("成就")) · \(game.unlockedGamerscore)/\(game.totalGamerscore) G")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.appTextSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .glassEffect(
            isSelected
                ? .regular.tint(Color.appSelectionGlass).interactive()
                : .identity,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .onTapGesture(perform: action)
    }
}

// MARK: - Hero header

private struct GameHeroHeader: View {
    let game: AchievementGame

    @Environment(\.localization) private var l10n
    @Environment(\.showAchievementPreview) private var showPreview

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .bottomLeading) {
                heroImage
                    .frame(width: size.width, height: size.height)
                    .clipped()

                LinearGradient(
                    stops: [
                        .init(color: Color.appBackground.opacity(0.0), location: 0.0),
                        .init(color: Color.appBackground.opacity(0.0), location: 0.30),
                        .init(color: Color.appBackground.opacity(0.14), location: 0.50),
                        .init(color: Color.appBackground.opacity(0.58), location: 0.66),
                        .init(color: Color.appBackground.opacity(0.90), location: 0.82),
                        .init(color: Color.appBackground, location: 0.94),
                        .init(color: Color.appBackground, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 9) {
                        if game.showsMythicBadge {
                            Image("MythicBadge")
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 30, height: 30)
                                .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                        }
                        Text(game.title)
                            .font(.system(size: 29, weight: .bold))
                            .foregroundStyle(Color.appTextPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }

                    Text("\(game.developer) · \(game.releaseYear)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.appTextSecondary)
                        .lineLimit(1)

                    progressBlock
                        .padding(.top, 4)
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 10)
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 10) {
                    if let url = game.heroURL ?? game.coverURL {
                        Button {
                            showPreview(originalResolutionURL(url), .hero, game.title)
                        } label: {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(l10n.t("查看大图"))
                    }

                    Button {
                        // Design prototype: wired to the real refresh action later.
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(l10n.t("刷新成就"))
                }
                .padding(.top, 16)
                .padding(.trailing, 22)
            }
        }
        // Original 16:9 key art fills the full width of the detail column.
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
    }

    @ViewBuilder
    private var heroImage: some View {
        if let asset = game.heroAsset {
            Image(asset)
                .resizable()
                .scaledToFill()
        } else if let url = game.heroURL ?? game.coverURL {
            CachedRemoteImage(url: url) { image in
                image
                    .resizable()
                    .scaledToFill()
            } placeholder: {
                heroPlaceholder
            }
        } else if let asset = game.coverAsset {
            Image(asset)
                .resizable()
                .scaledToFill()
        } else {
            heroPlaceholder
        }
    }

    private var heroPlaceholder: some View {
        LinearGradient(
            colors: [Color.appFillStrong, Color.appFill],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var progressBlock: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 24
            let width = max(proxy.size.width - spacing, 0)
            HStack(alignment: .top, spacing: spacing) {
                overallProgressBlock
                    .frame(width: width * 0.6, alignment: .leading)
                mythicProgressBlock
                    .frame(width: width * 0.4, alignment: .leading)
            }
        }
        .frame(height: 52)
    }

    // Overall achievement progress (left, 3/5 width).
    private var overallProgressBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                HStack(spacing: 4) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.appAccentText)
                    Text(l10n.f("%@ / %@ 成就", "\(game.unlockedCount)", "\(game.totalCount)"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                }
                Text("\(game.unlockedGamerscore) / \(game.totalGamerscore) G")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.appTextSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(Int((game.progress * 100).rounded()))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(game.progress >= 1 ? Color.appAccentText : Color.appTextSecondary)
            }

            AchievementProgressBar(progress: game.progress, height: 5)

            HStack(spacing: 14) {
                if let playtime = game.playtime {
                    Label(l10n.f("游戏时间 %@", playtime), systemImage: "clock")
                        .lineLimit(1)
                }
                if let lastPlayed = game.lastPlayed {
                    Label(l10n.f("上次游玩：%@", achievementDateText(lastPlayed, l10n)), systemImage: "calendar")
                        .lineLimit(1)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.appTextTertiary)
            .padding(.top, 1)
        }
    }

    // Mythic (base-game) completion progress (right, 2/5 width).
    private var mythicProgressBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.appMythicGold)
                    Text(l10n.f("神话成就 %@ / %@", "\(game.mythicUnlockedCount)", "\(game.mythicTotalCount)"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                }
                Spacer(minLength: 4)
                Text("\(Int((game.mythicProgress * 100).rounded()))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(game.mythicProgress >= 1 ? Color.appMythicGold : Color.appTextSecondary)
            }

            AchievementProgressBar(progress: game.mythicProgress, height: 5, tint: Color.appMythicGold)
        }
    }
}

// MARK: - Achievement row

private struct AchievementRow: View {
    let item: GameAchievement

    @Environment(\.localization) private var l10n
    @Environment(\.showAchievementPreview) private var showPreview
    @State private var isIconHovered = false
    /// Secret locked achievements stay blurred until tapped; the reveal is
    /// intentionally session-local and resets when the row is recreated.
    @State private var isSecretRevealed = false

    private var hidesSecret: Bool {
        item.isSecret && !item.isUnlocked && !isSecretRevealed
    }

    private var showsIconGlow: Bool {
        isIconHovered && !hidesSecret
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            iconTile
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.appXboxGreen.opacity(showsIconGlow ? 0.9 : 0), lineWidth: 1.5)
                )
                .shadow(color: Color.appXboxGreen.opacity(showsIconGlow ? 0.7 : 0), radius: showsIconGlow ? 9 : 0)
                .scaleEffect(showsIconGlow ? 1.04 : 1)
                .animation(.easeOut(duration: 0.16), value: showsIconGlow)
                .onHover { isIconHovered = $0 }
                .onTapGesture {
                    if hidesSecret {
                        revealSecret()
                    } else if let url = item.iconURL {
                        showPreview(originalResolutionURL(url), .icon, item.name)
                    }
                }
                .help(hidesSecret ? l10n.t("点击显示此成就") : l10n.t("查看大图"))

            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(displayName)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(item.isUnlocked ? Color.appTextPrimary : Color.appTextSecondary)
                    if hidesSecret {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color.appTextTertiary)
                    }
                }

                Text(displayDetail)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if let current = item.progressCurrent,
                   let target = item.progressTarget,
                   !item.isUnlocked,
                   target > 0 {
                    HStack(spacing: 8) {
                        AchievementProgressBar(
                            progress: Double(current) / Double(target),
                            height: 3
                        )
                        .frame(width: 120)
                        Text("\(current) / \(target)")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.appTextTertiary)
                    }
                    .padding(.top, 1)
                }

                if item.isUnlocked, let date = item.unlockedAt {
                    Label(l10n.f("解锁于 %@", achievementDateText(date, l10n)), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.appAccentText)
                        .padding(.top, 1)
                }
            }
            .frame(minHeight: 73.5, alignment: .topLeading)

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 13) {
                HStack(spacing: 2) {
                    Text("\(item.gamerscore)")
                    Image("GamerscoreBadge")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 14, height: 14)
                }
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(item.isUnlocked ? Color.appAccentText : Color.appTextTertiary)
                Image(systemName: item.isUnlocked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(item.isUnlocked ? Color.appAccentText : Color.appTextMuted)
                if let rarity = item.rarityPercentage {
                    Text(l10n.f("%@%% 的玩家已将此解除锁定", formatRarity(rarity)))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.appTextTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .frame(minHeight: 73.5, alignment: .topTrailing)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 12)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            if hidesSecret { revealSecret() }
        }
    }

    private func formatRarity(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private func revealSecret() {
        withAnimation(.easeOut(duration: 0.18)) {
            isSecretRevealed = true
        }
    }

    private var displayName: String {
        hidesSecret ? l10n.t("秘密成就") : item.name
    }

    private var displayDetail: String {
        if hidesSecret {
            return l10n.t("点击显示此成就")
        }
        if item.isSecret, !item.isUnlocked, item.detail.isEmpty {
            return l10n.t("继续游玩以解锁这个秘密成就。")
        }
        return item.detail
    }

    @ViewBuilder
    private var iconTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(item.isUnlocked ? Color.appFillStrong : Color.appFill)
            if let iconURL = item.iconURL {
                CachedRemoteImage(url: iconURL) { image in
                    image
                        .resizable()
                        .scaledToFit()
                        .saturation(item.isUnlocked ? 1 : 0)
                        .opacity(item.isUnlocked ? 1 : 0.45)
                        .blur(radius: hidesSecret ? 6 : 0)
                } placeholder: {
                    fallbackIcon
                }
            } else {
                fallbackIcon
                    .blur(radius: hidesSecret ? 4 : 0)
            }
            if hidesSecret {
                Image(systemName: "lock.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        // Xbox achievement icons are 16:9 landscape artwork; show full art
        // at its native aspect ratio instead of cropping to a square.
        .frame(width: 130.5, height: 73.5)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var fallbackIcon: some View {
        Image(systemName: item.symbolName)
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(item.isUnlocked ? Color.appAccentText : Color.appTextMuted)
    }
}

// MARK: - Image lightbox

private struct AchievementImageLightbox: View {
    let item: AchievementPreviewItem
    let dismiss: () -> Void

    @Environment(\.localization) private var l10n
    @State private var image: NSImage?
    @State private var imageData: Data?
    @State private var loadFailed = false
    @State private var saveState: SaveState = .idle

    private enum SaveState {
        case idle
        case saved
        case failed
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            panel
                .overlay(alignment: .topTrailing) {
                    Button(action: dismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.appTextPrimary)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .offset(x: 10, y: -10)
                    .help(l10n.t("关闭"))
                }
                .overlay(alignment: .bottomTrailing) {
                    downloadButton
                        .padding(22)
                }
        }
        .task(id: item.id) {
            await loadOriginal()
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private var panel: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 460, maxHeight: 460)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if loadFailed {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.appTextTertiary)
                    Text(l10n.t("原图加载失败"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextSecondary)
                }
                .frame(width: 260, height: 150)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(l10n.t("正在加载原图…"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appTextSecondary)
                }
                .frame(width: 260, height: 170)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.appSidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.appStroke, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }

    @ViewBuilder
    private var downloadButton: some View {
        if imageData != nil {
            Button {
                saveImage()
            } label: {
                Image(systemName: saveState == .saved ? "checkmark" : "arrow.down.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(saveState == .failed ? Color.appErrorText : Color.appTextPrimary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(saveState == .saved)
            .help(saveState == .failed ? l10n.t("保存失败") : l10n.t("保存图片…"))
        }
    }

    private func loadOriginal() async {
        var request = URLRequest(url: item.url)
        request.timeoutInterval = 60
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let nsImage = NSImage(data: data) else {
            loadFailed = true
            return
        }
        imageData = data
        image = nsImage
    }

    private func saveImage() {
        guard let data = imageData else { return }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        let base = sanitizedFileName(item.name.isEmpty ? "Xbox Image" : item.name)
        let ext = imageFileExtension(for: data)

        let panel = NSSavePanel()
        panel.directoryURL = downloads
        panel.nameFieldStringValue = "\(base).\(ext)"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let target = panel.url else { return }

        do {
            try data.write(to: target, options: .atomic)
            saveState = .saved
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if saveState == .saved { saveState = .idle }
            }
        } catch {
            saveState = .failed
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                if saveState == .failed { saveState = .idle }
            }
        }
    }

    private func sanitizedFileName(_ raw: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:\0")
        let cleaned = raw.components(separatedBy: illegal).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Xbox Image" : String(cleaned.prefix(80))
    }

    private func imageFileExtension(for data: Data) -> String {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if data.starts(with: [0xFF, 0xD8]) { return "jpg" }
        if data.starts(with: Array("GIF8".utf8)) { return "gif" }
        if data.count >= 12, data.subdata(in: 8..<12) == Data("WEBP".utf8) { return "webp" }
        return "png"
    }
}

// MARK: - Shared pieces

/// Shows artwork from the local image cache when available, otherwise loads it
/// remotely with `AsyncImage` (which uses the shared URL cache).
private struct CachedRemoteImage<Content: View, Placeholder: View>: View {
    let url: URL
    private let content: (Image) -> Content
    private let placeholder: () -> Placeholder

    @State private var downloaded: (url: URL, image: NSImage)?

    init(
        url: URL,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        Group {
            if let cached = AchievementImageStore.cachedImage(for: url) {
                content(Image(nsImage: cached))
            } else if let downloaded, downloaded.url == url {
                content(Image(nsImage: downloaded.image))
            } else {
                placeholder()
                    .task(id: url) {
                        await downloadIfNeeded()
                    }
            }
        }
    }

    /// Pulls the image on demand and writes it to the on-disk store so later
    /// launches render it offline.
    private func downloadIfNeeded() async {
        if let downloaded, downloaded.url == url { return }
        guard !AchievementImageStore.hasFile(for: url) else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let image = NSImage(data: data) else { return }
        AchievementImageStore.store(data: data, for: url)
        downloaded = (url, image)
    }
}

private struct GameCoverView: View {
    let assetName: String?
    var url: URL? = nil
    var cornerRadius: CGFloat = 10

    var body: some View {
        // Artwork lives in an overlay so the card's proposed frame (e.g. a
        // fixed 46x46 square) clips it, regardless of the source aspect ratio.
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.appFillStrong)
            .overlay {
                if let assetName {
                    Image(assetName)
                        .resizable()
                        .scaledToFill()
                } else if let url {
                    CachedRemoteImage(url: url) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        placeholder
                    }
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.appStroke, lineWidth: 1)
            )
    }

    private var placeholder: some View {
        Image(systemName: "gamecontroller.fill")
            .font(.system(size: 18))
            .foregroundStyle(Color.appTextMuted)
    }
}

private struct AchievementProgressBar: View {
    let progress: Double
    var height: CGFloat = 4
    var tint: Color = Color.appAccentText

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.appFillStrong)
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * CGFloat(min(max(progress, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

private func achievementDateText(_ date: Date, _ l10n: AppLocalization) -> String {
    date.formatted(.dateTime.year().month().day().locale(l10n.locale))
}
