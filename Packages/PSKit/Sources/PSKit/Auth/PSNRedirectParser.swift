import Foundation

public enum PSNRedirectParseError: Error, Equatable, Sendable, LocalizedError {
    case emptyInput
    case invalidURL
    case unexpectedRedirect
    case missingCode

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "Paste the full URL shown after signing in to PSN."
        case .invalidURL:
            return "That does not look like a valid callback URL."
        case .unexpectedRedirect:
            return "The URL is not a PlayStation Remote Play redirect."
        case .missingCode:
            return "The callback URL does not contain an authorization code."
        }
    }
}

/// Extracts the OAuth authorization code from the PSN redirect URL.
///
/// Sonly redirects to `https://remoteplay.dl.playstation.net/remoteplay/redirect?code=...`.
/// Users commonly paste either the whole URL or a `code=...` fragment copied from the address bar.
public enum PSNRedirectParser {
    public static func parseCode(from input: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PSNRedirectParseError.emptyInput }

        if trimmed.hasPrefix("code=") {
            let value = String(trimmed.dropFirst("code=".count))
            guard let code = value.split(separator: "&").first.flatMap({ String($0) }),
                  !code.isEmpty else {
                throw PSNRedirectParseError.missingCode
            }
            return code.removingPercentEncoding ?? code
        }

        guard let components = URLComponents(string: trimmed) else {
            throw PSNRedirectParseError.invalidURL
        }

        guard components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "remoteplay.dl.playstation.net",
              components.path.hasPrefix("/remoteplay/redirect") else {
            throw PSNRedirectParseError.unexpectedRedirect
        }

        guard let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            throw PSNRedirectParseError.missingCode
        }
        return code
    }
}