import Foundation

/// A PlayStation console bound to the signed-in PSN account, as reported by
/// Sony's cloud device list.
public struct PSNRemoteDevice: Hashable, Sendable, Codable {
    /// 32-byte console device unique ID, lower-case hexadecimal (64 characters).
    public let duid: String
    public let name: String
    public let platform: String
    public let remotePlayEnabled: Bool

    public init(duid: String, name: String, platform: String = "PS5", remotePlayEnabled: Bool) {
        self.duid = duid
        self.name = name
        self.platform = platform
        self.remotePlayEnabled = remotePlayEnabled
    }
}
