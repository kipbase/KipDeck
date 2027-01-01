import Foundation
import XboxKit

/// One-shot fetcher for real Xbox achievements data (profile + title history +
/// per-title achievement lists). Produces the `AchievementCache` snapshot the
/// achievements window renders.
struct XboxAchievementFetcher: Sendable {
    let account: XboxAccount
    let httpClient: HTTPClient
    var log: @Sendable (String) -> Void = { _ in }

    /// Upper bound of titles we pull achievement details for in one run.
    private let maxDetailTitles = 250

    func fetch() async throws -> AchievementCache {
        let client = XboxLiveClient(account: account, httpClient: httpClient)
        let profile = try await client.profile()
        log("profile \(profile.gamertag) gamerscore=\(profile.gamerscore ?? -1) xuidMatch=\(profile.xuid == account.xuid)")

        let titles = try await fetchTitleHistory(client: client)
        // Include every title that exposes an achievement summary, even with
        // zero progress, so games that were only briefly played still show up.
        let withAchievements = titles.filter { title in
            guard let summary = title.achievement else { return false }
            return (summary.totalGamerscore ?? 0) > 0
                || (summary.totalAchievements ?? 0) > 0
                || (summary.currentGamerscore ?? 0) > 0
                || (summary.currentAchievements ?? 0) > 0
                || (summary.progressPercentage ?? 0) > 0
        }
        log("title history: \(titles.count) titles, \(withAchievements.count) with achievements")

        let xuid = account.xuid
        // Resume: keep games already present in the cached snapshot so a retry
        // after a rate limit doesn't refetch everything.
        var games: [AchievementCache.Game] = []
        var cachedIDs = Set<String>()
        var needsRarityBackfill = false
        if ProcessInfo.processInfo.environment["KIPDECK_ACHIEVEMENTS_FULL_REFRESH"] != "1",
           let cache = AchievementCacheStore.load(),
           cache.account.xuid == xuid {
            games = cache.games
            cachedIDs = Set(cache.games.map(\.titleId))
            needsRarityBackfill = cache.version < 2
            log("resume: \(games.count) cached games")
        }
        // Cached snapshots from before contract v6 lack the base-game flag;
        // refetch those titles once so the Mythic filter has data.
        let gamesMissingGroups = Set(
            games
                .filter { game in game.achievements.contains { $0.countsTowardMythic == nil } }
                .map(\.titleId)
        )
        let xbox360IDs = Set(
            withAchievements
                .filter { ($0.devices ?? []).contains("Xbox360") }
                .map(\.titleId)
        )
        let gamesMissingRarity = needsRarityBackfill ? Set(
            games
                .filter { game in
                    !xbox360IDs.contains(game.titleId)
                        && game.achievements.contains { $0.rarityPercentage == nil }
                }
                .map(\.titleId)
        ) : Set<String>()
        let staleIDs = gamesMissingGroups.union(gamesMissingRarity)
        if !staleIDs.isEmpty {
            games.removeAll { staleIDs.contains($0.titleId) }
        }
        let candidates = withAchievements
            .prefix(maxDetailTitles)
            .filter { !cachedIDs.contains($0.titleId) || staleIDs.contains($0.titleId) }
        let batchSize = 3
        var index = 0
        while index < candidates.count {
            let slice = Array(candidates[index..<min(index + batchSize, candidates.count)])
            index += batchSize
            let log = self.log
            let fetched = await withTaskGroup(of: AchievementCache.Game?.self) { group in
                for title in slice {
                    group.addTask {
                        await Self.makeGame(title: title, xuid: xuid, client: client, log: log)
                    }
                }
                var result: [AchievementCache.Game] = []
                for await game in group {
                    if let game { result.append(game) }
                }
                return result
            }
            games.append(contentsOf: fetched)
            log("fetched \(min(index, candidates.count))/\(candidates.count) titles")
        }

        games.sort { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }

        // Refresh the mythic flag from the title history for cached games too.
        let mythicByTitle = Dictionary(
            titles.compactMap { title in title.achievement.map { (title.titleId, $0.isMythic ?? false) } },
            uniquingKeysWith: { first, _ in first }
        )
        for index in games.indices {
            if let flag = mythicByTitle[games[index].titleId] {
                games[index].isMythic = flag
            }
        }
        let badgesByTitle = Dictionary(
            titles.compactMap { title in title.devices.map { (title.titleId, Self.platformBadges(devices: $0)) } },
            uniquingKeysWith: { first, _ in first }
        )
        for index in games.indices {
            if let badges = badgesByTitle[games[index].titleId] {
                games[index].platformBadges = badges
                games[index].platformBadge = badges.first ?? games[index].platformBadge
            }
        }

        // Playtime comes from the userstats batch endpoint (MinutesPlayed).
        let titleIds = Array(withAchievements.prefix(maxDetailTitles)).map(\.titleId)
        let playtimes = await Self.fetchPlaytime(titleIds: titleIds, xuid: xuid, client: client, log: log)
        for index in games.indices {
            if let minutes = playtimes[games[index].titleId] {
                games[index].playtimeMinutes = minutes
            }
        }
        log("playtime: \(playtimes.count) of \(titleIds.count) titles report minutes")

        // Pull cover/hero artwork into the local cache so the window opens
        // offline. Achievement icons are fetched on demand by the views.
        var imageURLs: [URL] = []
        var seenImages = Set<URL>()
        for game in games {
            let urls = [game.heroURL, game.coverURL].compactMap { $0 }
            for url in urls where seenImages.insert(url).inserted {
                imageURLs.append(url)
            }
        }
        let imageSummary = await AchievementImageStore.download(urls: imageURLs, log: log)
        log("images: downloaded \(imageSummary.downloaded), skipped \(imageSummary.skipped), failed \(imageSummary.failed) of \(imageURLs.count)")

        let avatarURL = profile.pictureURL.flatMap { Self.sizedAvatarURL($0, size: 128) } ?? profile.pictureURL
        return AchievementCache(
            fetchedAt: Date(),
            account: .init(
                xuid: xuid,
                gamertag: profile.gamertag,
                gamerscore: profile.gamerscore,
                avatarURL: avatarURL
            ),
            games: games
        )
    }

    // MARK: - Title history

    private func fetchTitleHistory(client: XboxLiveClient) async throws -> [TitleEntry] {
        let headers = try await client.webHeaders(contractVersion: 2)
        let url = URL(
            string: "https://titlehub.xboxlive.com/users/xuid(\(account.xuid))/titles/titlehistory/decoration/achievement,detail,image,scid?maxItems=500"
        )!
        let raw = try await Self.getData(url: url, headers: headers)
        if ProcessInfo.processInfo.environment["KIPDECK_ACHIEVEMENTS_RAW_DUMP"] == "1" {
            try? raw.write(to: URL(fileURLWithPath: "/tmp/ach_raw_titlehistory.json"))
        }
        let response = try JSONDecoder().decode(TitleHistoryResponse.self, from: raw)
        return response.titles
    }

    // MARK: - Playtime

    /// `POST userstats.xboxlive.com/batch` with `MinutesPlayed` per title id.
    /// Accepts up to ~100 titles per call, so the whole library takes two.
    private static func fetchPlaytime(
        titleIds: [String],
        xuid: String,
        client: XboxLiveClient,
        log: @escaping @Sendable (String) -> Void
    ) async -> [String: Int] {
        var result: [String: Int] = [:]
        guard !titleIds.isEmpty else { return result }
        do {
            var headers = try await client.webHeaders(contractVersion: 2)
            headers["Content-Type"] = "application/json"
            var start = 0
            while start < titleIds.count {
                let chunk = Array(titleIds[start..<min(start + 100, titleIds.count)])
                start += 100
                let body: [String: Any] = [
                    "arrangebyfield": "xuid",
                    "xuids": [xuid],
                    "stats": chunk.map { ["name": "MinutesPlayed", "titleId": $0] },
                ]
                let payload = try JSONSerialization.data(withJSONObject: body)
                var request = URLRequest(url: URL(string: "https://userstats.xboxlive.com/batch")!)
                request.httpMethod = "POST"
                request.httpBody = payload
                request.timeoutInterval = 30
                for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                    log("playtime batch HTTP \(code): \(String(decoding: data.prefix(200), as: UTF8.self))")
                    continue
                }
                let decoded = try JSONDecoder().decode(UserStatsResponse.self, from: data)
                for list in decoded.statlistscollection ?? [] {
                    for stat in list.stats ?? [] {
                        if let titleId = stat.titleid, let minutes = stat.value.flatMap(Int.init) {
                            result[titleId] = minutes
                        }
                    }
                }
            }
        } catch {
            log("playtime failed: \(error.localizedDescription)")
        }
        return result
    }

    private struct UserStatsResponse: Decodable {
        let statlistscollection: [StatList]?

        struct StatList: Decodable {
            let stats: [Stat]?
        }

        struct Stat: Decodable {
            let titleid: String?
            let value: String?
        }
    }

    // MARK: - Per-title achievements

    private static func makeGame(
        title: TitleEntry,
        xuid: String,
        client: XboxLiveClient,
        log: @escaping @Sendable (String) -> Void
    ) async -> AchievementCache.Game? {
        let titleId = title.titleId
        let name = title.name ?? titleId
        let isXbox360 = (title.devices ?? []).contains("Xbox360")
        do {
            let items: [AchievementCache.Achievement]
            if isXbox360 {
                // Xbox 360 titles now participate in the modern achievements
                // service (including Mythic groups), so try contract v6 first
                // and fall back to the legacy catalog endpoint only on failure.
                var modern: [AchievementCache.Achievement] = []
                do {
                    let modernId = title.modernTitleId ?? titleId
                    modern = try await fetchModernAchievements(titleId: modernId, xuid: xuid, client: client)
                } catch {
                    log("360 modern failed \(name) [\(titleId)]: \(error.localizedDescription); falling back to legacy")
                }
                if modern.isEmpty {
                    items = try await fetchXbox360Achievements(titleId: titleId, xuid: xuid, client: client)
                } else {
                    items = modern
                }
            } else {
                items = try await fetchModernAchievements(titleId: titleId, xuid: xuid, client: client)
            }
            guard !items.isEmpty else {
                log("skip \(name) [\(titleId)]: no achievements returned")
                return nil
            }
            return AchievementCache.Game(
                titleId: titleId,
                name: name,
                developer: title.detail?.developerName,
                publisher: title.detail?.publisherName,
                releaseYear: releaseYear(from: title.detail?.releaseDate),
                platformBadge: platformBadge(devices: title.devices),
                platformBadges: platformBadges(devices: title.devices),
                coverURL: coverURL(for: title),
                heroURL: heroURL(for: title),
                lastPlayed: Self.parseDate(title.titleHistory?.lastTimePlayed),
                playtimeMinutes: nil,
                isMythic: title.achievement?.isMythic ?? false,
                achievements: items
            )
        } catch {
            log("failed \(name) [\(titleId)]: \(error.localizedDescription)")
            return nil
        }
    }

    private static func fetchModernAchievements(
        titleId: String,
        xuid: String,
        client: XboxLiveClient
    ) async throws -> [AchievementCache.Achievement] {
        let url = URL(
            string: "https://achievements.xboxlive.com/users/xuid(\(xuid))/achievements?titleId=\(titleId)&maxItems=1000"
        )!
        // Contract v6 adds per-achievement `groupIds` and the top-level
        // `completion` groups (BaseGame vs add-ons) needed by the Mythic
        // achievement filter. Fall back to v2 for titles that reject it.
        var raw: Data
        do {
            let headers = try await client.webHeaders(contractVersion: 6)
            raw = try await getData(url: url, headers: headers)
        } catch {
            let headers = try await client.webHeaders(contractVersion: 2)
            raw = try await getData(url: url, headers: headers)
        }
        if ProcessInfo.processInfo.environment["KIPDECK_ACHIEVEMENTS_RAW_DUMP"] == "1" {
            try? raw.write(to: URL(fileURLWithPath: "/tmp/ach_raw_\(titleId).json"))
        }
        let response = try JSONDecoder().decode(AchievementsResponse.self, from: raw)
        let hasGroups = response.completion != nil
        let baseGameIDs = Self.baseGameAchievementIDs(from: response)
        return (response.achievements ?? [])
            .map { Self.parseModernAchievement($0, hasGroups: hasGroups, baseGameIDs: baseGameIDs) }
            .sorted { $0.gamerscore > $1.gamerscore }
    }

    private static func baseGameAchievementIDs(from response: AchievementsResponse) -> Set<String> {
        var ids = Set<String>()
        for completion in response.completion ?? [] {
            guard let groups = completion.groups else { continue }
            for group in groups.values where group.groupType == "BaseGame" {
                ids.formUnion(group.achievementIds ?? [])
            }
        }
        return ids
    }

    private static func parseModernAchievement(
        _ item: AchievementsResponse.Item,
        hasGroups: Bool,
        baseGameIDs: Set<String>
    ) -> AchievementCache.Achievement {
        let countsTowardMythic: Bool?
        if hasGroups {
            countsTowardMythic = baseGameIDs.contains(item.id)
        } else if let groupIds = item.groupIds {
            countsTowardMythic = groupIds.contains("0")
        } else {
            countsTowardMythic = nil
        }
        let unlocked = item.progressState == "Achieved"
            || item.progression?.achievementState == "Achieved"
        let secret = item.isSecret ?? false
        let reward = item.rewards?.first { $0.type == "Gamerscore" }?.value.flatMap(Int.init) ?? 0
        let requirement = item.progression?.requirements?.first { $0.target != nil && $0.current != nil }
        let progressCurrent = requirement?.current.flatMap(Int.init)
        let progressTarget = requirement?.target.flatMap(Int.init)
        let icon = item.mediaAssets?.first { $0.type == "Icon" }?.url ?? item.mediaAssets?.first?.url
        let description = secret && !unlocked
            ? (item.lockedDescription ?? item.description ?? "")
            : (item.description ?? "")
        return AchievementCache.Achievement(
            id: item.id,
            name: item.name ?? "",
            detail: description,
            isSecret: secret,
            isUnlocked: unlocked,
            unlockedAt: parseDate(item.progression?.timeUnlocked),
            gamerscore: reward,
            iconURL: icon.flatMap(xboxHTTPSURL).map { resizedImageURL($0, width: 320, height: 320, format: "png") },
            progressCurrent: unlocked ? nil : progressCurrent,
            progressTarget: unlocked ? nil : progressTarget,
            countsTowardMythic: countsTowardMythic,
            rarityPercentage: item.rarity?.currentPercentage
        )
    }

    private static func fetchXbox360Achievements(
        titleId: String,
        xuid: String,
        client: XboxLiveClient
    ) async throws -> [AchievementCache.Achievement] {
        let headers = try await client.webHeaders(contractVersion: 1)
        let catalogURL = URL(
            string: "https://achievements.xboxlive.com/users/xuid(\(xuid))/titleachievements?titleId=\(titleId)&maxItems=1000"
        )!
        let catalogRaw = try await getData(url: catalogURL, headers: headers)
        if ProcessInfo.processInfo.environment["KIPDECK_ACHIEVEMENTS_RAW_DUMP"] == "1" {
            try? catalogRaw.write(to: URL(fileURLWithPath: "/tmp/ach_raw_360_\(titleId).json"))
        }
        let catalog = try JSONDecoder().decode(Achievements360Response.self, from: catalogRaw)

        // The catalog endpoint does not always carry the player's unlock state,
        // so merge in the earned subset when available.
        var earnedByID: [String: (date: Date?, unlocked: Bool)] = [:]
        let earnedURL = URL(
            string: "https://achievements.xboxlive.com/users/xuid(\(xuid))/achievements?titleId=\(titleId)"
        )!
        if let earned = try? await get(AchievementsResponse.self, url: earnedURL, headers: headers) {
            for item in earned.achievements ?? [] {
                let unlocked = item.progressState == "Achieved"
                    || item.progression?.achievementState == "Achieved"
                earnedByID[item.id] = (parseDate(item.progression?.timeUnlocked), unlocked)
            }
        }

        // Legacy 360 responses carry no BaseGame/Add-on grouping. Approximate
        // the base game as the leading achievements that add up to 1000 G;
        // anything past that is treated as add-on content for Mythic progress.
        let catalogItems = catalog.achievements ?? []
        var baseGameIDs = Set<String>()
        var runningScore = 0
        var baseGameFinished = false
        for item in catalogItems {
            let score = item.gamerscore ?? 0
            if baseGameFinished || runningScore + score > 1000 {
                baseGameFinished = true
                continue
            }
            runningScore += score
            if let itemID = item.id {
                baseGameIDs.insert(String(itemID))
            }
            if runningScore == 1000 {
                baseGameFinished = true
            }
        }

        return catalogItems.map { item in
            let id = item.id.map(String.init) ?? UUID().uuidString
            let earned = earnedByID[id]
            let unlocked = item.unlocked ?? earned?.unlocked ?? false
            let timeUnlocked = parseDate(item.timeUnlocked) ?? earned?.date
            let secret = item.isSecret ?? false
            let description = secret && !unlocked
                ? (item.lockedDescription ?? item.description ?? "")
                : (item.description ?? "")
            // Xbox 360 tiles are addressed by the title id and image id in
            // hexadecimal: /global/t.<titleIdHex>/ach/0/<imageIdHex>.
            let iconURL: URL? = item.imageId.flatMap { imageId -> URL? in
                guard let numericTitleId = UInt32(titleId) else { return nil }
                let titleHex = String(numericTitleId, radix: 16)
                let imageHex = String(imageId, radix: 16)
                return URL(string: "https://image-ssl.xboxlive.com/global/t.\(titleHex)/ach/0/\(imageHex)")
            }
            return AchievementCache.Achievement(
                id: id,
                name: item.name ?? "",
                detail: description,
                isSecret: secret,
                isUnlocked: unlocked,
                unlockedAt: timeUnlocked,
                gamerscore: item.gamerscore ?? 0,
                iconURL: iconURL,
                progressCurrent: nil,
                progressTarget: nil,
                countsTowardMythic: baseGameIDs.contains(id),
                rarityPercentage: nil
            )
        }
    }

    // MARK: - Networking

    private static func get<T: Decodable>(
        _ type: T.Type,
        url: URL,
        headers: [String: String]
    ) async throws -> T {
        let data = try await getData(url: url, headers: headers)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func getData(url: URL, headers: [String: String]) async throws -> Data {
        let (data, http) = try await rateLimitedData(url: url, headers: headers)
        guard (200..<300).contains(http.statusCode) else {
            let snippet = String(decoding: data.prefix(300), as: UTF8.self)
            throw NSError(
                domain: "XboxAchievementFetcher",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(url.path): \(snippet)"]
            )
        }
        return data
    }

    /// Xbox Live allows roughly 150 achievement requests per 5 minutes. Pace
    /// request starts and back off on HTTP 429 instead of hammering the API.
    private static let pacer = RequestPacer(minInterval: 2.1)

    private static func rateLimitedData(url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        var lastResponse: (Data, HTTPURLResponse)?
        for attempt in 0..<5 {
            await pacer.waitTurn()
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            for (name, value) in headers {
                request.setValue(value, forHTTPHeaderField: name)
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            lastResponse = (data, http)
            guard http.statusCode == 429 else { break }
            let retryAfter = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "")
                ?? Double(http.value(forHTTPHeaderField: "x-ms-retry-after-ms") ?? "").map { $0 / 1000 }
                ?? 20
            let delay = min(max(retryAfter, 5), 90) + Double(attempt)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        guard let lastResponse else { throw URLError(.badServerResponse) }
        return lastResponse
    }

    // MARK: - Mapping helpers

    private static func platformBadge(devices: [String]?) -> String {
        platformBadges(devices: devices).first ?? "XBOX"
    }

    private static func platformBadges(devices: [String]?) -> [String] {
        let devices = devices ?? []
        var badges: [String] = []
        if devices.contains("XboxSeries") { badges.append("XBOX SERIES X|S") }
        if devices.contains("XboxOne") { badges.append("XBOX ONE") }
        if devices.contains("Xbox360") { badges.append("XBOX 360") }
        if devices.contains("PC") || devices.contains("Win32") { badges.append("XBOX ON PC") }
        if devices.contains("Mobile") { badges.append("XBOX MOBILE") }
        return badges.isEmpty ? ["XBOX"] : badges
    }

    private static func releaseYear(from raw: String?) -> String? {
        guard let raw, raw.count >= 4 else { return nil }
        let year = raw.prefix(4)
        guard year.allSatisfy(\.isNumber), let value = Int(year) else { return nil }
        // TitleHub uses placeholder dates like 9998-12-30 for unknown releases.
        let maxYear = Calendar(identifier: .gregorian).component(.year, from: Date()) + 2
        return (1970...maxYear).contains(value) ? String(year) : nil
    }

    private static func coverURL(for title: TitleEntry) -> URL? {
        let priority = ["Poster", "BoxArt", "BrandedKeyArt", "Screenshot", "TitledHeroArt"]
        return imageURL(for: title, priority: priority)
            .map { resizedImageURL($0, width: 320, height: 480, format: "jpg") }
    }

    private static func heroURL(for title: TitleEntry) -> URL? {
        let priority = ["SuperHeroArt", "TitledHeroArt", "BrandedKeyArt", "Screenshot", "Poster", "BoxArt"]
        return imageURL(for: title, priority: priority)
            .map { resizedImageURL($0, width: 1600, height: 900, format: "jpg") }
    }

    /// Asks the Microsoft image CDNs for a right-sized rendition instead of the
    /// multi-megabyte original. Safe to apply twice (existing size params are
    /// replaced).
    private static func resizedImageURL(_ url: URL, width: Int, height: Int, format: String) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (components.queryItems ?? []).filter { !["w", "h", "mode", "format", "q"].contains($0.name) }
        if components.host == "store-images.s-microsoft.com" {
            items.append(contentsOf: [
                URLQueryItem(name: "w", value: "\(width)"),
                URLQueryItem(name: "h", value: "\(height)"),
                URLQueryItem(name: "mode", value: "crop"),
                URLQueryItem(name: "format", value: format),
            ])
        } else {
            items.append(contentsOf: [
                URLQueryItem(name: "format", value: format),
                URLQueryItem(name: "w", value: "\(width)"),
                URLQueryItem(name: "h", value: "\(height)"),
            ])
        }
        components.queryItems = items
        return components.url ?? url
    }

    private static func imageURL(for title: TitleEntry, priority: [String]) -> URL? {
        for type in priority {
            if let url = title.images?.first(where: { $0.type == type })?.url, let parsed = xboxHTTPSURL(url) {
                return parsed
            }
        }
        return title.displayImage.flatMap(xboxHTTPSURL)
    }

    private static func xboxHTTPSURL(_ text: String) -> URL? {
        guard var components = URLComponents(string: text) else { return nil }
        if components.scheme == "http" {
            components.scheme = "https"
            if components.host == "images-eds.xboxlive.com" {
                components.host = "images-eds-ssl.xboxlive.com"
            }
        }
        return components.url
    }

    private static func sizedAvatarURL(_ url: URL, size: Int) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "format" || $0.name == "w" || $0.name == "h" }
        items.append(contentsOf: [
            URLQueryItem(name: "format", value: "png"),
            URLQueryItem(name: "w", value: String(size)),
            URLQueryItem(name: "h", value: String(size)),
        ])
        components.queryItems = items
        return components.url
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        // Locked achievements report .NET's DateTime.MinValue here.
        if raw.hasPrefix("0001-01-01") { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }

        // Some Xbox timestamps carry 7 fractional digits; trim to 3.
        if let dot = raw.firstIndex(of: "."), let z = raw.lastIndex(of: "Z"), dot < z {
            let digits = raw[raw.index(after: dot)..<z]
            if digits.count > 3, digits.allSatisfy(\.isNumber) {
                let trimmed = raw[..<raw.index(after: dot)] + digits.prefix(3) + raw[z...]
                if let date = fractional.date(from: String(trimmed)) { return date }
            }
        }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

// MARK: - Response models

private struct TitleHistoryResponse: Decodable {
    let titles: [TitleEntry]
}

private struct TitleEntry: Decodable {
    struct Image: Decodable {
        let url: String?
        let type: String?
    }

    struct AchievementSummary: Decodable {
        let currentAchievements: Int?
        let totalAchievements: Int?
        let currentGamerscore: Int?
        let totalGamerscore: Int?
        let progressPercentage: Int?
        let isMythic: Bool?
    }

    struct TitleHistory: Decodable {
        let lastTimePlayed: String?
    }

    struct Detail: Decodable {
        let developerName: String?
        let publisherName: String?
        let releaseDate: String?
    }

    let titleId: String
    let modernTitleId: String?
    let name: String?
    let devices: [String]?
    let displayImage: String?
    let images: [Image]?
    let achievement: AchievementSummary?
    let titleHistory: TitleHistory?
    let detail: Detail?
}

private struct AchievementsResponse: Decodable {
    struct Completion: Decodable {
        struct Group: Decodable {
            let groupType: String?
            let achievementIds: [String]?
        }

        let groups: [String: Group]?
    }

    struct Item: Decodable {
        struct Progression: Decodable {
            struct Requirement: Decodable {
                let id: String?
                let current: String?
                let target: String?
                let operationType: String?
                let valueType: String?
            }

            let achievementState: String?
            let timeUnlocked: String?
            let requirements: [Requirement]?
        }

        struct Reward: Decodable {
            let value: String?
            let type: String?
            let valueType: String?
        }

        struct MediaAsset: Decodable {
            let name: String?
            let type: String?
            let url: String?
        }

        struct Rarity: Decodable {
            let currentPercentage: Double?
        }

        let id: String
        let name: String?
        let description: String?
        let lockedDescription: String?
        let isSecret: Bool?
        let progressState: String?
        let progression: Progression?
        let rewards: [Reward]?
        let mediaAssets: [MediaAsset]?
        let isRevoked: Bool?
        let achievementType: String?
        let groupIds: [String]?
        let rarity: Rarity?
    }

    let completion: [Completion]?
    let achievements: [Item]?
}

private struct Achievements360Response: Decodable {
    struct Item: Decodable {
        let id: Int?
        let name: String?
        let description: String?
        let lockedDescription: String?
        let isSecret: Bool?
        let gamerscore: Int?
        let unlocked: Bool?
        let timeUnlocked: String?
        let imageId: Int?
        let isRevoked: Bool?
    }

    let achievements: [Item]?
}

/// Serializes request start times so consecutive calls are spaced at least
/// `minInterval` seconds apart.
private actor RequestPacer {
    let minInterval: TimeInterval
    private var lastStart = Date.distantPast

    init(minInterval: TimeInterval) {
        self.minInterval = minInterval
    }

    func waitTurn() async {
        let now = Date()
        let wait = lastStart.addingTimeInterval(minInterval).timeIntervalSince(now)
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        lastStart = Date()
    }
}
