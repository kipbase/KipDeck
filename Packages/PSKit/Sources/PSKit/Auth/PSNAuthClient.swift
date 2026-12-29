import Foundation

public enum PSNAuthError: Error, Equatable, Sendable, LocalizedError {
    case invalidRedirect(PSNRedirectParseError)
    case invalidResponse
    case http(statusCode: Int, message: String)
    case missingField(String)
    case invalidUserID(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRedirect(let error):
            return error.errorDescription
        case .invalidResponse:
            return "The PSN server returned an unexpected response."
        case .http(let statusCode, let message):
            return "PSN request failed (\(statusCode)): \(message)"
        case .missingField(let field):
            return "The PSN response is missing \(field)."
        case .invalidUserID(let value):
            return "The PSN response contained an invalid user ID: \(value)"
        }
    }
}

public struct PSNAuthResult: Sendable, Hashable {
    public let accountID: PSNAccountID
    public let userID: UInt64
    public let tokens: PSNTokenSet

    public init(accountID: PSNAccountID, userID: UInt64, tokens: PSNTokenSet) {
        self.accountID = accountID
        self.userID = userID
        self.tokens = tokens
    }
}

/// Talks to Sony's PSN OAuth endpoints.
///
/// The client is stateless: callers own persistence (see `PSAccountStore`).
public struct PSNAuthClient: Sendable {
    public let configuration: PSNAuthConfiguration
    private let transport: any PSHTTPTransport

    public init(
        configuration: PSNAuthConfiguration = .remotePlay,
        transport: any PSHTTPTransport = URLSessionPSHTTPTransport()
    ) {
        self.configuration = configuration
        self.transport = transport
    }

    public func makeAuthorizationURL(deviceUniqueID: String = PSNDeviceIdentifier.generate()) -> URL {
        configuration.makeAuthorizationURL(deviceUniqueID: deviceUniqueID)
    }

    /// Completes the OAuth authorization-code flow from the pasted redirect URL.
    public func signIn(
        redirectInput: String,
        deviceUniqueID: String,
        now: Date = .now
    ) async throws -> PSNAuthResult {
        let code: String
        do {
            code = try PSNRedirectParser.parseCode(from: redirectInput)
        } catch let error as PSNRedirectParseError {
            throw PSNAuthError.invalidRedirect(error)
        }

        let tokens = try await exchangeAuthorizationCode(code, now: now)
        let userID = try await fetchUserID(accessToken: tokens.accessToken)
        guard let accountID = PSNAccountID(userID: userID) else {
            throw PSNAuthError.invalidUserID(String(userID))
        }
        return PSNAuthResult(accountID: accountID, userID: userID, tokens: tokens)
    }

    /// Exchanges an OAuth authorization code for access and refresh tokens.
    public func exchangeAuthorizationCode(_ code: String, now: Date = .now) async throws -> PSNTokenSet {
        let fields = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("scope", configuration.scopeString),
            ("redirect_uri", configuration.redirectURI)
        ]
        let response = try await sendTokenRequest(fields: fields)
        return try makeTokenSet(from: response, previousRefreshToken: nil, now: now)
    }

    /// Refreshes the access token. Keeps the previous refresh token when Sony omits a new one.
    public func refresh(_ current: PSNTokenSet, now: Date = .now) async throws -> PSNTokenSet {
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            throw PSNAuthError.missingField("refresh_token")
        }
        let fields = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("scope", configuration.scopeString),
            ("redirect_uri", configuration.redirectURI)
        ]
        let response = try await sendTokenRequest(fields: fields)
        return try makeTokenSet(from: response, previousRefreshToken: refreshToken, now: now)
    }

    /// Fetches the numeric PSN `user_id` associated with an access token.
    public func fetchUserID(accessToken: String) async throws -> UInt64 {
        let url = configuration.tokenURL.appendingPathComponent(accessToken)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue(basicAuthorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let response = try await transport.send(request)
        try validate(response)
        let object = try jsonObject(from: response.data)
        guard let rawUserID = object["user_id"] else {
            throw PSNAuthError.missingField("user_id")
        }
        let stringValue: String
        if let value = rawUserID as? String {
            stringValue = value
        } else if let value = rawUserID as? NSNumber {
            stringValue = value.stringValue
        } else {
            throw PSNAuthError.invalidUserID(String(describing: rawUserID))
        }
        guard let userID = UInt64(stringValue) else {
            throw PSNAuthError.invalidUserID(stringValue)
        }
        return userID
    }

    /// Fetches the 8-byte Base64 PSN Account ID for the given access token.
    public func fetchAccountID(accessToken: String) async throws -> PSNAccountID {
        let userID = try await fetchUserID(accessToken: accessToken)
        guard let accountID = PSNAccountID(userID: userID) else {
            throw PSNAuthError.invalidUserID(String(userID))
        }
        return accountID
    }

    /// Fetches the signed-in user's online ID and avatar from PSN.
    public func fetchProfile(accessToken: String) async throws -> PSNProfile {
        var components = URLComponents(
            string: "https://us-prof.np.community.playstation.net/userProfile/v1/users/me/profile2"
        )!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "onlineId,avatarUrls")
        ]
        guard let url = components.url else {
            throw PSNAuthError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let response = try await transport.send(request)
        try validate(response)
        return try Self.parseProfile(data: response.data)
    }

    /// Fetches PS5 consoles linked to the signed-in PSN account.
    ///
    /// This powers the same "remote host" listing used by Remote Play clients.
    /// Consoles only appear here after they have been signed in with a PSN
    /// account; `remotePlayEnabled` reflects whether Remote Play is turned on.
    public func fetchRemoteDevices(
        accessToken: String,
        platform: String = "PS5"
    ) async throws -> [PSNRemoteDevice] {
        var components = URLComponents(
            string: "https://web.np.playstation.com/api/cloudAssistedNavigation/v2/users/me/clients"
        )!
        components.queryItems = [
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "includeFields", value: "device"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "offset", value: "0")
        ]
        guard let url = components.url else {
            throw PSNAuthError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("jp", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let response = try await transport.send(request)
        try validate(response)
        return try Self.parseRemoteDevices(data: response.data, platform: platform)
    }

    static func parseRemoteDevices(data: Data, platform: String = "PS5") throws -> [PSNRemoteDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PSNAuthError.invalidResponse
        }
        guard let clients = root["clients"] as? [[String: Any]] else {
            throw PSNAuthError.missingField("clients")
        }

        return clients.compactMap { client in
            guard let duid = client["duid"] as? String, !duid.isEmpty,
                  let device = client["device"] as? [String: Any],
                  let name = device["name"] as? String else {
                return nil
            }
            let enabledFeatures = device["enabledFeatures"] as? [String] ?? []
            let remotePlayEnabled = enabledFeatures.contains("remotePlay")
            return PSNRemoteDevice(
                duid: duid.lowercased(),
                name: name,
                platform: platform,
                remotePlayEnabled: remotePlayEnabled
            )
        }
    }

    static func parseProfile(data: Data) throws -> PSNProfile {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PSNAuthError.invalidResponse
        }
        let profile = (root["profile"] as? [String: Any]) ?? root
        let rawOnlineID = (profile["onlineId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let onlineID = rawOnlineID?.isEmpty == false ? rawOnlineID : nil
        let avatarURL = parseAvatarURL(from: profile["avatarUrls"])
            ?? parseAvatarURL(from: profile["avatarUrl"])
        return PSNProfile(onlineID: onlineID, avatarURL: avatarURL)
    }

    private static func parseAvatarURL(from value: Any?) -> URL? {
        if let raw = value as? String, let url = URL(string: raw) {
            return url
        }

        if let dictionary = value as? [String: String] {
            for size in ["XL", "L", "M", "S"] {
                if let raw = dictionary[size], let url = URL(string: raw) {
                    return url
                }
            }
            if let raw = dictionary.values.first, let url = URL(string: raw) {
                return url
            }
        }

        if let array = value as? [[String: Any]] {
            for size in ["XL", "L", "M", "S"] {
                if let item = array.first(where: {
                    ($0["size"] as? String)?.uppercased() == size
                }), let raw = item["url"] as? String, let url = URL(string: raw) {
                    return url
                }
            }
            for item in array.reversed() {
                if let raw = item["url"] as? String, let url = URL(string: raw) {
                    return url
                }
            }
        }

        return nil
    }

    // MARK: - Requests and decoding

    private var basicAuthorizationHeader: String {
        let raw = "\(configuration.clientID):\(configuration.clientSecret)"
        let data = Data(raw.utf8).base64EncodedString()
        return "Basic \(data)"
    }

    private func sendTokenRequest(fields: [(String, String)]) async throws -> Data {
        var request = URLRequest(url: configuration.tokenURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(basicAuthorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = formEncoded(fields).data(using: .utf8)

        let response = try await transport.send(request)
        try validate(response)
        return response.data
    }

    private func makeTokenSet(
        from data: Data,
        previousRefreshToken: String?,
        now: Date
    ) throws -> PSNTokenSet {
        let object = try jsonObject(from: data)
        guard let accessToken = object["access_token"] as? String, !accessToken.isEmpty else {
            throw PSNAuthError.missingField("access_token")
        }
        let refreshToken = (object["refresh_token"] as? String) ?? previousRefreshToken
        let expiresIn: TimeInterval
        if let value = object["expires_in"] as? NSNumber {
            expiresIn = value.doubleValue
        } else if let value = object["expires_in"] as? String, let parsed = TimeInterval(value) {
            expiresIn = parsed
        } else {
            throw PSNAuthError.missingField("expires_in")
        }
        return PSNTokenSet(
            accessToken: accessToken,
            refreshToken: refreshToken,
            tokenType: object["token_type"] as? String,
            scope: object["scope"] as? String,
            obtainedAt: now,
            expiresAt: now.addingTimeInterval(expiresIn)
        )
    }

    private func validate(_ response: PSHTTPResponse) throws {
        guard (200..<300).contains(response.statusCode) else {
            throw PSNAuthError.http(
                statusCode: response.statusCode,
                message: errorMessage(from: response.data)
            )
        }
    }

    private func errorMessage(from data: Data) -> String {
        if let object = try? jsonObject(from: data) {
            if let description = object["error_description"] as? String {
                return description
            }
            if let error = object["error"] as? String {
                return error
            }
            if let message = object["message"] as? String {
                return message
            }
        }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (text?.isEmpty == false ? text! : "Unknown error")
    }

    private func jsonObject(from data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PSNAuthError.invalidResponse
        }
        return object
    }

    private func formEncoded(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        return fields
            .map { field in
                let name = field.0.addingPercentEncoding(withAllowedCharacters: allowed) ?? field.0
                let value = field.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? field.1
                return "\(name)=\(value)"
            }
            .joined(separator: "&")
    }
}