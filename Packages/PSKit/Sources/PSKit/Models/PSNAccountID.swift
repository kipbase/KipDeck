import Foundation

/// The 8-byte PSN Account ID used when registering a PS5 or PS4 (7.0+).
///
/// Sony exposes a numeric `user_id` in the PSN token-info response. Remote Play
/// expects that number encoded as 8 little-endian bytes and then Base64-encoded.
public struct PSNAccountID: Hashable, Sendable, Codable, CustomStringConvertible {
    /// Canonical Base64 representation of the 8 little-endian bytes.
    public let base64: String

    public init?(base64: String) {
        guard let data = Data(base64Encoded: base64), data.count == 8 else {
            return nil
        }
        self.base64 = data.base64EncodedString()
    }

    public init?(userID: UInt64) {
        var littleEndian = userID.littleEndian
        let data = withUnsafeBytes(of: &littleEndian) { Data($0) }
        guard data.count == 8 else { return nil }
        self.base64 = data.base64EncodedString()
    }

    public var bytes: Data {
        Data(base64Encoded: base64) ?? Data()
    }

    /// The numeric PSN user ID, if the decoded bytes fit in 64 bits.
    public var userID: UInt64? {
        let bytes = Array(bytes)
        guard bytes.count == 8 else { return nil }
        var value: UInt64 = 0
        for (index, byte) in bytes.enumerated() {
            value |= UInt64(byte) << UInt64(index * 8)
        }
        return value
    }

    public var description: String { base64 }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        guard let id = PSNAccountID(base64: value) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "PSN Account ID must be Base64 for exactly 8 bytes"
            )
        }
        self = id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(base64)
    }
}