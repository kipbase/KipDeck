import Foundation

/// Public profile information for a PSN account.
public struct PSNProfile: Codable, Hashable, Sendable {
    public var onlineID: String?
    public var avatarURL: URL?

    public init(onlineID: String? = nil, avatarURL: URL? = nil) {
        self.onlineID = onlineID
        self.avatarURL = avatarURL
    }
}