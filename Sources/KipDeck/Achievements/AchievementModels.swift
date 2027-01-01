import Foundation

/// One achievement row shown in the achievements window.
struct GameAchievement: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    var symbolName: String = "trophy.fill"
    let isSecret: Bool
    let isUnlocked: Bool
    var unlockedAt: Date? = nil
    let gamerscore: Int
    var progressCurrent: Int? = nil
    var progressTarget: Int? = nil
    var iconURL: URL? = nil
    /// `true` when the achievement belongs to the base game group that counts
    /// toward the title's Mythic completion; `nil` when unknown (Xbox 360).
    var countsTowardMythic: Bool? = nil
    /// Percentage of players who unlocked this achievement, when available.
    var rarityPercentage: Double? = nil
}

/// One game (title) with its achievement summary and full achievement list.
struct AchievementGame: Identifiable, Hashable {
    let id: String
    let title: String
    var coverAsset: String? = nil
    var heroAsset: String? = nil
    var playtime: String? = nil
    let developer: String
    let releaseYear: String
    let platformBadge: String
    /// Every platform tag the title supports, e.g. ["XBOX SERIES X|S", "XBOX ON PC"].
    var platformBadges: [String]? = nil
    var lastPlayed: Date? = nil
    var isMythic: Bool = false
    let achievements: [GameAchievement]
    var coverURL: URL? = nil
    var heroURL: URL? = nil

    var displayBadges: [String] {
        if let platformBadges, !platformBadges.isEmpty { return platformBadges }
        return [platformBadge]
    }

    var unlockedCount: Int {
        achievements.filter(\.isUnlocked).count
    }

    var totalCount: Int {
        achievements.count
    }

    var unlockedGamerscore: Int {
        achievements.filter(\.isUnlocked).reduce(0) { $0 + $1.gamerscore }
    }

    var totalGamerscore: Int {
        achievements.reduce(0) { $0 + $1.gamerscore }
    }

    var progress: Double {
        if totalGamerscore > 0 {
            return Double(unlockedGamerscore) / Double(totalGamerscore)
        }
        return totalCount > 0 ? Double(unlockedCount) / Double(totalCount) : 0
    }

    var mythicTotalCount: Int {
        achievements.filter { $0.countsTowardMythic ?? true }.count
    }

    var mythicUnlockedCount: Int {
        achievements.filter { ($0.countsTowardMythic ?? true) && $0.isUnlocked }.count
    }

    var mythicProgress: Double {
        let total = mythicTotalCount
        return total > 0 ? Double(mythicUnlockedCount) / Double(total) : 0
    }

    /// Whether the title's Mythic emblem should be shown next to its name.
    var showsMythicBadge: Bool {
        isMythic || (mythicTotalCount > 0 && mythicUnlockedCount >= mythicTotalCount)
    }
}
