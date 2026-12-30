import Foundation

/// Removes account identifiers, credentials, network addresses, and other
/// sensitive values from diagnostic text before it is written to disk or exported.
enum DiagnosticSanitizer {
    private static let jsonSensitiveValuePattern =
        #"(?i)("(?:[^"\\\r\n]*(?:token|secret|password|passwd|pin|key|auth|session|cookie|nonce|signature|account|xuid|duid|onlineid|gamertag|email|host|mac|serial|customdata|data1|data2|user|uid|name|psnid|npid|deviceid|consoleid|memberid|screen)[^"\\\r\n]*)"\s*:\s*)("(?:\\.|[^"\\])*"|[^,}\]\r\n]+)"#

    /// High-confidence opaque payload fields are redacted even when the logged
    /// JSON preview is truncated mid-string (e.g. PSN session messages).
    private static let opaqueJSONValuePattern =
        #"(?i)("(?:payload|sessionMessage|customData1|data1|data2)"\s*:\s*)(?:"(?:\\.|[^"\\\r\n])*(?:"|$)|\{[^\r\n]*)"#

    private static let plainSensitiveKeys =
        #"regKey|hostKey|handshakeKey|token|access_token|refresh_token|id_token|auth|authorization|password|passwd|pin|sessionKey|bangSession|ctrlSession|accountId|account_id|xuid|duid|deviceUniqueID|deviceUniqueId|onlineId|onlineID|gamertag|email|customData1|data1|data2|clientSecret|secret|signature|nonce|RP-Auth|RP-Did|RP-OSType|RP-StreamingType|RP-Registkey|RP-RegistKey|Np-AccountId|serverTypeHeader"#

    private static let plainSensitiveColonPattern =
        #"(?i)\b("# + plainSensitiveKeys + #")\s*:\s*(?:"[^"\r\n]*"|'[^'\r\n]*'|[^\s,;\]}\r\n]+)"#

    private static let plainSensitiveEqualsPattern =
        #"(?i)\b("# + plainSensitiveKeys + #")\s*=\s*(?:"[^"\r\n]*"|'[^'\r\n]*'|[^\s,;\]}\r\n]+)"#

    private static let sensitiveHeaderPattern =
        #"(?im)\b(RP-Auth|RP-Did|RP-OSType|RP-StreamingType|RP-Registkey|RP-RegistKey|RP-Server-Type|Authorization|Proxy-Authorization|Cookie|Set-Cookie)\s*:\s*[^\r\n]*"#

    private static let rules: [(NSRegularExpression, String)] = {
        let specifications: [(String, String, NSRegularExpression.Options)] = [
            // User home paths (before Base64 matching, which would otherwise swallow path segments).
            (#"(?i)(/Users/|/home/)([^/\s]+)"#, "$1<user>", []),
            (#"(?i)([A-Z]:\\Users\\)([^\\\s]+)"#, "$1<user>", []),
            // Truncated/opaque payload string values.
            (opaqueJSONValuePattern, #"$1"<redacted>""#, []),
            // JSON-like key/value pairs, including Swift dictionary descriptions in logs.
            (jsonSensitiveValuePattern, #"$1"<redacted>""#, []),
            // Sensitive HTTP headers (case-insensitive, multiline).
            (sensitiveHeaderPattern, "$1: <redacted>", []),
            // key: value pairs in plain logs.
            (plainSensitiveColonPattern, "$1: <redacted>", []),
            // key=value pairs in plain logs.
            (plainSensitiveEqualsPattern, "$1=<redacted>", []),
            // Bearer tokens.
            (#"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer <redacted>", []),
            // URL query values.
            (#"([?&][A-Za-z0-9_%.-]+=)[^&\s"'<>\]]+"#, "$1<redacted>", []),
            // URL authorities.
            (#"(?i)\b((?:https?|wss?|ftp)://)[^/\s"'<>]+"#, "$1<host>", []),
            // Local hostnames.
            (#"(?i)\b[A-Za-z0-9-]+\.local\b"#, "<host>", []),
            // Email addresses.
            (#"(?i)\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#, "<email>", []),
            // MAC addresses (before IPv6 matching).
            (#"(?i)\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b"#, "<mac>", []),
            // IPv4 addresses.
            (#"\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}\b"#, "<ip>", []),
            // IPv6 addresses with enough groups to avoid matching clock times.
            (#"(?i)\b(?:[0-9a-f]{1,4}:){3,7}[0-9a-f]{1,4}\b"#, "<ip>", []),
            // UUIDs and session identifiers.
            (#"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#, "<uuid>", []),
            // Long numeric identifiers (XUIDs / PSN account IDs), keeping epoch timestamps intact.
            (#"(?<!\d)\d{15,20}(?!\d)"#, "<id>", []),
            // Long hexadecimal blobs (keys, nonces, encrypted payloads).
            (#"(?i)\b[0-9a-f]{24,}\b"#, "<hex>", []),
            // Remote-play session IDs in PSN debug logs.
            (#"(?i)(session created )([^,\s]+)"#, "$1<session>", []),
            // Long Base64/Base64URL blobs.
            (#"\b[A-Za-z0-9+/_-]{32,}={0,2}(?![A-Za-z0-9+/=_-])"#, "<base64>", []),
        ]
        return specifications.compactMap { pattern, replacement, options in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
                return nil
            }
            return (regex, replacement)
        }
    }()

    static func sanitize(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        var text = input
        let fullRange = { (text as NSString).range(of: text) }
        for (regex, replacement) in rules {
            let range = fullRange()
            guard range.location != NSNotFound else { break }
            text = regex.stringByReplacingMatches(
                in: text,
                options: [],
                range: range,
                withTemplate: replacement
            )
        }
        return text
    }
}