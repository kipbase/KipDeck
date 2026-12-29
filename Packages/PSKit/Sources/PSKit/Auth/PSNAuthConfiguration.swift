import Foundation
import Security

public enum PSNDeviceIdentifier {
    /// Generates the 24-byte client device UID used in the PSN login URL.
    /// Sony expects a fixed 8-byte prefix followed by 16 random bytes, encoded
    /// as 48 lower-case hexadecimal characters (same format as Chiaki-ng).
    public static func generate() -> String {
        var randomBytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes) != errSecSuccess {
            randomBytes = (0..<16).map { _ in UInt8.random(in: 0...255) }
        }
        let randomHex = randomBytes.map { String(format: "%02x", $0) }.joined()
        return "0000000700410080" + randomHex
    }
}

/// Sony Remote Play OAuth client configuration.
public struct PSNAuthConfiguration: Sendable, Hashable {
    public let clientID: String
    public let clientSecret: String
    public let authorizationURL: URL
    public let tokenURL: URL
    public let redirectURI: String
    public let scopes: [String]
    public let locale: String

    public init(
        clientID: String,
        clientSecret: String,
        authorizationURL: URL,
        tokenURL: URL,
        redirectURI: String,
        scopes: [String],
        locale: String = "en_US"
    ) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.authorizationURL = authorizationURL
        self.tokenURL = tokenURL
        self.redirectURI = redirectURI
        self.scopes = scopes
        self.locale = locale
    }

    /// Public OAuth client embedded in Sony's Remote Play clients.
    /// These are protocol constants, not user credentials.
    public static let remotePlay = PSNAuthConfiguration(
        clientID: "ba495a24-818c-472b-b12d-ff231c1b5745",
        clientSecret: "mvaiZkRsAsI1IBkY",
        authorizationURL: URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize")!,
        tokenURL: URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token")!,
        redirectURI: "https://remoteplay.dl.playstation.net/remoteplay/redirect",
        scopes: [
            "psn:clientapp",
            "referenceDataService:countryConfig.read",
            "pushNotification:webSocket.desktop.connect",
            "sessionManager:remotePlaySession.system.update"
        ]
    )

    public var scopeString: String {
        scopes.joined(separator: " ")
    }

    /// Builds the browser URL the user opens to sign in to PSN.
    public func makeAuthorizationURL(deviceUniqueID: String) -> URL {
        var components = URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "service_entity", value: "urn:service-entity:psn"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scopeString),
            URLQueryItem(name: "request_locale", value: locale),
            URLQueryItem(name: "ui", value: "pr"),
            URLQueryItem(name: "service_logo", value: "ps"),
            URLQueryItem(name: "layout_type", value: "popup"),
            URLQueryItem(name: "smcid", value: "remoteplay"),
            URLQueryItem(name: "prompt", value: "always"),
            URLQueryItem(name: "PlatformPrivacyWs1", value: "minimal"),
            URLQueryItem(name: "duid", value: deviceUniqueID)
        ]
        return components.url!
    }
}