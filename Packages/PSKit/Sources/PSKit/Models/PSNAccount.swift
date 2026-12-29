import Foundation

/// OAuth tokens obtained from Sony's PSN authorization service.
public struct PSNTokenSet: Codable, Hashable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var tokenType: String?
    public var scope: String?
    public var obtainedAt: Date
    public var expiresAt: Date

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        tokenType: String? = nil,
        scope: String? = nil,
        obtainedAt: Date,
        expiresAt: Date
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.scope = scope
        self.obtainedAt = obtainedAt
        self.expiresAt = expiresAt
    }

    public func isExpired(at date: Date = .now, leeway: TimeInterval = 60) -> Bool {
        date.addingTimeInterval(leeway) >= expiresAt
    }
}

/// A signed-in PSN account.
public struct PSNAccount: Codable, Hashable, Sendable, Identifiable {
    public let id: PSNAccountID
    public var onlineID: String?
    public var avatarURL: URL?
    public var tokens: PSNTokenSet
    /// Device unique ID used by PSN remote play. Preserve it across token refreshes.
    public var deviceUniqueID: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: PSNAccountID,
        onlineID: String? = nil,
        avatarURL: URL? = nil,
        tokens: PSNTokenSet,
        deviceUniqueID: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.onlineID = onlineID
        self.avatarURL = avatarURL
        self.tokens = tokens
        self.deviceUniqueID = deviceUniqueID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var displayName: String {
        if let onlineID, !onlineID.isEmpty { return onlineID }
        return String(id.base64.prefix(8))
    }
}