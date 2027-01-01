import Foundation

/// One achievement row shown in the achievements window.
///
/// Design-prototype model. When the standalone `KipAchievements` package lands,
/// these models move into `KipAchievementsCore` and the fields are fed by the
/// Xbox Live achievements / titlehub endpoints.
struct GameAchievement: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    let symbolName: String
    let isSecret: Bool
    let isUnlocked: Bool
    let unlockedAt: String?
    let gamerscore: Int
    var progressCurrent: Int?
    var progressTarget: Int?
}

/// One game (title) with its achievement summary and full achievement list.
struct AchievementGame: Identifiable, Hashable {
    let id: String
    let title: String
    let coverAsset: String?
    let heroAsset: String?
    let playtime: String?
    let developer: String
    let releaseYear: String
    let platformBadge: String
    let lastPlayed: String?
    let achievements: [GameAchievement]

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
}
