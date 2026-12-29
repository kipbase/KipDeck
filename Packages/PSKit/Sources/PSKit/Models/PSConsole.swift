import Foundation

public enum PSConsoleModel: String, Codable, Hashable, Sendable, CaseIterable {
    case playStation5
    case playStation4
    case playStation4Pro
}

/// Credentials returned by a PS5/PS4 registration (local PIN pairing).
///
/// These values are long-lived secrets: they belong in the Keychain and must not
/// be written to UserDefaults or logs.
public struct PSRegisteredHost: Codable, Hashable, Sendable {
    public var serverMAC: String
    public var serverNickname: String
    /// 16-byte `rp_regist_key`, padded with zeroes if needed by the protocol.
    public var registrationKey: Data
    public var keyType: UInt32
    /// 16-byte `rp_key`.
    public var hostKey: Data
    public var consolePin: UInt32
    public var rpVersion: String?

    public init(
        serverMAC: String,
        serverNickname: String,
        registrationKey: Data,
        keyType: UInt32,
        hostKey: Data,
        consolePin: UInt32 = 0,
        rpVersion: String? = nil
    ) {
        self.serverMAC = serverMAC
        self.serverNickname = serverNickname
        self.registrationKey = registrationKey
        self.keyType = keyType
        self.hostKey = hostKey
        self.consolePin = consolePin
        self.rpVersion = rpVersion
    }

    public var hasExpectedKeyLengths: Bool {
        registrationKey.count == 16 && hostKey.count == 16
    }
}

public struct PSConsole: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let accountID: PSNAccountID
    public var name: String
    public var model: PSConsoleModel
    /// PSN device unique ID, when known from PSN device discovery.
    public var duid: String?
    public var hostAddress: String?
    public var macAddress: String?
    public var registeredHost: PSRegisteredHost?
    public var lastConnectedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        accountID: PSNAccountID,
        name: String,
        model: PSConsoleModel = .playStation5,
        duid: String? = nil,
        hostAddress: String? = nil,
        macAddress: String? = nil,
        registeredHost: PSRegisteredHost? = nil,
        lastConnectedAt: Date? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.accountID = accountID
        self.name = name
        self.model = model
        self.duid = duid
        self.hostAddress = hostAddress
        self.macAddress = macAddress
        self.registeredHost = registeredHost
        self.lastConnectedAt = lastConnectedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var isRegistered: Bool {
        registeredHost != nil
    }
}