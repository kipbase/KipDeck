import Foundation

enum AppConfig {
    static let displayName = "KipDeck"
    static let version = "0.1.0"

    /// Microsoft OAuth client ID used for the device-code sign-in flow.
    static var microsoftClientID: String {
        Bundle.main.object(forInfoDictionaryKey: "KipbaseMicrosoftClientID") as? String ?? ""
    }

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.kipbase.KipDeck"
    }
}