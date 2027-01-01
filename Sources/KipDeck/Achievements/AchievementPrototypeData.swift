import Foundation

/// Mock data for the achievements window design prototype (preview / mock UI mode).
///
/// Real data will come from the embedded achievements package; the cover images
/// (`AchievementCover*`) are placeholder art bundled only for this design pass.
enum AchievementPrototypeData {
    static let accountGamerscore = 12845

    static let games: [AchievementGame] = [
        AchievementGame(
            id: "mock-racing",
            title: "极速沙丘",
            coverAsset: "AchievementCoverRacing",
            heroAsset: "AchievementHeroRacing",
            playtime: "42 小时",
            developer: "DuneWorks Studio",
            releaseYear: "2024",
            platformBadge: "XBOX SERIES X|S",
            lastPlayed: mockDate(2026, 12, 30),
            achievements: makeAchievements([
                .init(name: "踏上沙海", detail: "完成你的第一场沙丘赛事。", symbol: "flag.checkered", score: 10, unlockedAt: mockDate(2026, 12, 24)),
                .init(name: "沙尘暴之子", detail: "在沙尘暴天气中赢下一场比赛。", symbol: "flame.fill", score: 20, unlockedAt: mockDate(2026, 12, 25)),
                .init(name: "首胜", detail: "赢下你的第一场比赛。", symbol: "trophy.fill", score: 15, unlockedAt: mockDate(2026, 12, 24)),
                .init(name: "极速传说", detail: "驾驶任意赛车达到 400 km/h。", symbol: "speedometer", score: 30, unlockedAt: mockDate(2026, 12, 26)),
                .init(name: "热气球巡礼", detail: "飞越全部 8 个热气球观测点。", symbol: "map.fill", score: 25, unlockedAt: mockDate(2026, 12, 28)),
                .init(name: "初次改装", detail: "为你的赛车安装第一个改装件。", symbol: "wrench.and.screwdriver.fill", score: 10, unlockedAt: mockDate(2026, 12, 25)),
                .init(name: "环线之王", detail: "在 5 条不同赛道上刷新个人最佳成绩。", symbol: "map.fill", score: 40, progress: (3, 5)),
                .init(name: "火山挑战", detail: "完成火山口山道的全部 12 场计时赛。", symbol: "bolt.fill", score: 50, progress: (7, 12)),
                .init(name: "百万里程", detail: "累计行驶 1,000 公里。", symbol: "car.fill", score: 35, progress: (640, 1000)),
                .init(name: "收藏家", detail: "收集全部 24 辆赛车。", symbol: "star.fill", score: 60),
                .init(name: "秘密成就", detail: "继续游玩以解锁这个秘密成就。", symbol: "questionmark", score: 25, secret: true),
                .init(name: "完美一天", detail: "在同一场比赛中赢下所有分段。", symbol: "sun.max.fill", score: 30),
            ])
        ),
        AchievementGame(
            id: "mock-shooter",
            title: "环界协议",
            coverAsset: "AchievementCoverShooter",
            heroAsset: "AchievementHeroShooter",
            playtime: "26 小时",
            developer: "Northstar Interactive",
            releaseYear: "2023",
            platformBadge: "XBOX SERIES X|S",
            lastPlayed: mockDate(2026, 12, 28),
            achievements: makeAchievements([
                .init(name: "唤醒环界", detail: "完成序章任务。", symbol: "power", score: 20, unlockedAt: mockDate(2026, 12, 22)),
                .init(name: "第一滴血", detail: "在战役中击败 50 名敌人。", symbol: "scope", score: 25, unlockedAt: mockDate(2026, 12, 22)),
                .init(name: "轨道降落", detail: "完成轨道空降关卡。", symbol: "arrow.down.to.line", score: 30, unlockedAt: mockDate(2026, 12, 24)),
                .init(name: "精准射手", detail: "达成 25 次爆头击杀。", symbol: "target", score: 15, unlockedAt: mockDate(2026, 12, 25)),
                .init(name: "修复核心", detail: "修复 3 个环界核心。", symbol: "gearshape.2.fill", score: 40, unlockedAt: mockDate(2026, 12, 28)),
                .init(name: "星域行者", detail: "在全部 6 个星域完成作战任务。", symbol: "globe.americas.fill", score: 45, progress: (2, 6)),
                .init(name: "武器大师", detail: "使用全部 14 种武器各完成一次击杀。", symbol: "shield.fill", score: 50, progress: (5, 14)),
                .init(name: "铁壁", detail: "在护盾耗尽前连续抵挡 10 次攻击。", symbol: "shield.lefthalf.filled", score: 30),
                .init(name: "破晓行动", detail: "完成战役的全部任务。", symbol: "sunrise.fill", score: 60),
                .init(name: "秘密成就", detail: "继续游玩以解锁这个秘密成就。", symbol: "questionmark", score: 30, secret: true),
                .init(name: "收集狂", detail: "找到全部 30 份数据日志。", symbol: "doc.text.fill", score: 45, progress: (11, 30)),
                .init(name: "无伤通关", detail: "不受任何伤害完成任意一个关卡。", symbol: "heart.fill", score: 35),
            ])
        ),
        AchievementGame(
            id: "mock-forest",
            title: "林间微光",
            coverAsset: "AchievementCoverForest",
            heroAsset: "AchievementHeroForest",
            playtime: "9 小时",
            developer: "Mosslight Games",
            releaseYear: "2022",
            platformBadge: "XBOX ONE",
            lastPlayed: mockDate(2026, 12, 18),
            achievements: makeAchievements([
                .init(name: "初次相遇", detail: "与猫头鹰长老相遇。", symbol: "bird.fill", score: 10, unlockedAt: mockDate(2026, 12, 12)),
                .init(name: "微光引路", detail: "点亮森林中的第一盏灯。", symbol: "sparkles", score: 15, unlockedAt: mockDate(2026, 12, 13)),
                .init(name: "萤火之舞", detail: "收集 20 枚萤火。", symbol: "sparkle", score: 10, unlockedAt: mockDate(2026, 12, 14)),
                .init(name: "夜之花", detail: "找到夜间开放的白花。", symbol: "leaf.fill", score: 20, unlockedAt: mockDate(2026, 12, 18)),
                .init(name: "迷雾深处", detail: "探索迷雾森林的 3 处秘境。", symbol: "cloud.fog.fill", score: 40, progress: (1, 3)),
                .init(name: "林间守护者", detail: "完成全部主线章节。", symbol: "tree.fill", score: 60),
                .init(name: "收藏家", detail: "找到全部 12 件回忆。", symbol: "photo.on.rectangle.angled", score: 35, progress: (4, 12)),
                .init(name: "秘密成就", detail: "继续游玩以解锁这个秘密成就。", symbol: "questionmark", score: 25, secret: true),
                .init(name: "鸟鸣", detail: "模仿 5 种鸟的叫声。", symbol: "music.note", score: 15, progress: (2, 5)),
            ])
        ),
        AchievementGame(
            id: "mock-pirate",
            title: "潮汐航线",
            coverAsset: "AchievementCoverPirate",
            heroAsset: "AchievementHeroPirate",
            playtime: "31 小时",
            developer: "Blue Harbor Studio",
            releaseYear: "2021",
            platformBadge: "XBOX ONE",
            lastPlayed: mockDate(2026, 11, 15),
            achievements: makeAchievements([
                .init(name: "扬帆起航", detail: "完成你的第一次出航。", symbol: "sailboat.fill", score: 10, unlockedAt: mockDate(2026, 10, 02)),
                .init(name: "碧海寻宝", detail: "找到第一张藏宝图。", symbol: "map.fill", score: 20, unlockedAt: mockDate(2026, 10, 05)),
                .init(name: "风暴中的舵手", detail: "在暴风雨中安全驾驶帆船穿过礁石区。", symbol: "wind", score: 30, unlockedAt: mockDate(2026, 10, 12)),
                .init(name: "海盗之名", detail: "击退 10 艘敌对船只。", symbol: "flag.fill", score: 40, unlockedAt: mockDate(2026, 10, 20)),
                .init(name: "藏宝图大师", detail: "集齐全部 6 张藏宝图。", symbol: "map.fill", score: 50, unlockedAt: mockDate(2026, 10, 28)),
                .init(name: "岛屿之王", detail: "占领一座属于你的岛屿。", symbol: "sun.max.fill", score: 60, unlockedAt: mockDate(2026, 11, 02)),
                .init(name: "深海秘宝", detail: "打捞起深海中的秘宝箱。", symbol: "anchor", score: 45, unlockedAt: mockDate(2026, 11, 10)),
                .init(name: "传奇船长", detail: "完成全部主线航程。", symbol: "trophy.fill", score: 100, unlockedAt: mockDate(2026, 11, 15)),
            ])
        ),
        AchievementGame(
            id: "mock-flight",
            title: "云上航迹",
            coverAsset: "AchievementCoverFlight",
            heroAsset: "AchievementHeroFlight",
            playtime: "18 小时",
            developer: "Cloudline Sim",
            releaseYear: "2025",
            platformBadge: "XBOX SERIES X|S",
            lastPlayed: mockDate(2026, 12, 26),
            achievements: makeAchievements([
                .init(name: "首次起飞", detail: "完成你的第一次起飞。", symbol: "airplane.departure", score: 10, unlockedAt: mockDate(2026, 12, 20)),
                .init(name: "云端巡航", detail: "在 10,000 米高度巡航 30 分钟。", symbol: "cloud.fill", score: 15, unlockedAt: mockDate(2026, 12, 26)),
                .init(name: "环球航线", detail: "完成全部 6 条国际航线。", symbol: "globe.europe.africa.fill", score: 50, progress: (1, 6)),
                .init(name: "完美着陆", detail: "达成 20 次完美着陆。", symbol: "airplane.arrival", score: 30, progress: (9, 20)),
                .init(name: "夜航", detail: "完成一次红眼航班。", symbol: "moon.stars.fill", score: 20),
                .init(name: "极地航线", detail: "驾驶客机飞越北极圈。", symbol: "snowflake", score: 35),
                .init(name: "安全飞行", detail: "累计安全飞行 100 小时。", symbol: "gauge.with.dots.needle.67percent", score: 45, progress: (37, 100)),
                .init(name: "机长广播", detail: "使用客舱广播 5 次。", symbol: "mic.fill", score: 10, progress: (1, 5)),
                .init(name: "秘密成就", detail: "继续游玩以解锁这个秘密成就。", symbol: "questionmark", score: 25, secret: true),
                .init(name: "全机队", detail: "依次驾驶全部 8 种机型。", symbol: "airplane", score: 60, progress: (2, 8)),
            ])
        ),
        AchievementGame(
            id: "mock-summit",
            title: "极光之巅",
            coverAsset: "AchievementCoverSummit",
            heroAsset: "AchievementHeroSummit",
            playtime: "1 小时",
            developer: "Frostpeak Works",
            releaseYear: "2024",
            platformBadge: "XBOX SERIES X|S",
            lastPlayed: mockDate(2026, 12, 29),
            achievements: makeAchievements([
                .init(name: "登顶", detail: "登上你的第一座雪峰。", symbol: "mountain.2.fill", score: 20),
                .init(name: "追光者", detail: "在高山上目睹一次极光。", symbol: "sparkles", score: 25),
                .init(name: "雪线之上", detail: "登顶 5 座不同的雪山。", symbol: "mountain.2.fill", score: 50, progress: (1, 5)),
                .init(name: "冰爪", detail: "使用冰爪攀爬 500 米。", symbol: "figure.climbing", score: 15, progress: (0, 500)),
                .init(name: "寂静之夜", detail: "在夜晚的雪地营地扎营。", symbol: "tent.fill", score: 10),
                .init(name: "暴风雪幸存者", detail: "在暴风雪中坚持到天亮。", symbol: "wind.snow", score: 40),
                .init(name: "秘密成就", detail: "继续游玩以解锁这个秘密成就。", symbol: "questionmark", score: 25, secret: true),
                .init(name: "群峰之巅", detail: "完成全部攀登路线。", symbol: "trophy.fill", score: 80),
            ])
        ),
    ]

    static func mockDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: year, month: month, day: day, hour: 12)
        ) ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: - Builders

    private struct AchievementSpec {
        let name: String
        let detail: String
        let symbol: String
        let score: Int
        var unlockedAt: Date? = nil
        var secret: Bool = false
        var progress: (current: Int, target: Int)? = nil
    }

    private static func makeAchievements(_ specs: [AchievementSpec]) -> [GameAchievement] {
        specs.enumerated().map { index, spec in
            GameAchievement(
                id: String(index + 1),
                name: spec.name,
                detail: spec.detail,
                symbolName: spec.symbol,
                isSecret: spec.secret,
                isUnlocked: spec.unlockedAt != nil,
                unlockedAt: spec.unlockedAt,
                gamerscore: spec.score,
                progressCurrent: spec.progress?.current,
                progressTarget: spec.progress?.target
            )
        }
    }
}
