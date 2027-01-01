import Foundation

/// Persisted snapshot of an account's Xbox achievements so the UI can be opened
/// repeatedly without calling Xbox Live every time.
struct AchievementCache: Codable, Sendable {
    var version: Int = 2
    var fetchedAt: Date
    var account: Account
    var games: [Game]

    struct Account: Codable, Sendable {
        var xuid: String
        var gamertag: String
        var gamerscore: Int?
        var avatarURL: URL?
    }

    struct Game: Codable, Sendable {
        var titleId: String
        var name: String
        var developer: String?
        var publisher: String?
        var releaseYear: String?
        var platformBadge: String
        /// All platform tags supported by the title (derived from `devices`).
        var platformBadges: [String]?
        var coverURL: URL?
        var heroURL: URL?
        var lastPlayed: Date?
        var playtimeMinutes: Int?
        /// Whether every original (base game) achievement is unlocked; taken
        /// from TitleHub's `achievement.isMythic`.
        var isMythic: Bool?
        var achievements: [Achievement]
    }

    struct Achievement: Codable, Sendable {
        var id: String
        var name: String
        var detail: String
        var isSecret: Bool
        var isUnlocked: Bool
        var unlockedAt: Date?
        var gamerscore: Int
        var iconURL: URL?
        var progressCurrent: Int?
        var progressTarget: Int?
        /// Base-game membership from achievements API contract v6.
        var countsTowardMythic: Bool?
        /// Share of players who unlocked this achievement (contract v6 rarity).
        var rarityPercentage: Double?
    }

    /// Maps the cached snapshot onto the view models used by the achievements window.
    var uiGames: [AchievementGame] {
        games.map { game in
            AchievementGame(
                id: game.titleId,
                title: game.name,
                playtime: Self.playtimeText(minutes: game.playtimeMinutes),
                developer: game.developer?.isEmpty == false ? game.developer! : "—",
                releaseYear: game.releaseYear ?? "",
                platformBadge: game.platformBadge,
                platformBadges: game.platformBadges,
                lastPlayed: game.lastPlayed,
                isMythic: game.isMythic ?? false,
                achievements: game.achievements.map { item in
                    GameAchievement(
                        id: item.id,
                        name: item.name,
                        detail: item.detail,
                        symbolName: "trophy.fill",
                        isSecret: item.isSecret,
                        isUnlocked: item.isUnlocked,
                        unlockedAt: item.unlockedAt,
                        gamerscore: item.gamerscore,
                        progressCurrent: item.progressCurrent,
                        progressTarget: item.progressTarget,
                        iconURL: item.iconURL,
                        countsTowardMythic: item.countsTowardMythic,
                        rarityPercentage: item.rarityPercentage
                    )
                },
                coverURL: game.coverURL,
                heroURL: game.heroURL
            )
        }
    }

    private static func playtimeText(minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours >= 1 {
            return remainder > 0 ? "\(hours) 小时 \(remainder) 分钟" : "\(hours) 小时"
        }
        return "\(remainder) 分钟"
    }
}

/// Reads and writes the achievements cache in Application Support.
enum AchievementCacheStore {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("KipDeck", isDirectory: true)
            .appendingPathComponent("achievements-cache.json")
    }

    static func load() -> AchievementCache? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AchievementCache.self, from: data)
    }

    static func save(_ cache: AchievementCache) throws {
        let url = fileURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(cache).write(to: url, options: .atomic)
    }
}
