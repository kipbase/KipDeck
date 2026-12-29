import Foundation

/// A PlayStation console found on the local network.
public struct PSDiscoveredConsole: Hashable, Sendable, Codable {
    public var name: String
    public var hostAddress: String
    public var macAddress: String?
    public var model: PSConsoleModel
    public var duid: String?

    public init(
        name: String,
        hostAddress: String,
        macAddress: String? = nil,
        model: PSConsoleModel = .playStation5,
        duid: String? = nil
    ) {
        self.name = name
        self.hostAddress = hostAddress
        self.macAddress = macAddress
        self.model = model
        self.duid = duid
    }
}

public protocol PSConsoleDiscovering: Sendable {
    func discover(timeout: Duration) async throws -> [PSDiscoveredConsole]
}

/// Parameters for the local 8-digit PIN registration flow.
public struct PSRegistrationRequest: Sendable, Hashable {
    public var model: PSConsoleModel
    public var host: String
    /// Eight-digit Remote Play PIN shown on the console.
    public var pin: String
    /// Optional four-digit console login PIN used to unlock the user profile.
    public var consolePin: String?
    public var psnAccountID: PSNAccountID
    /// Used for PS4 firmware older than 7.0.
    public var psnOnlineID: String?

    public init(
        model: PSConsoleModel,
        host: String,
        pin: String,
        consolePin: String? = nil,
        psnAccountID: PSNAccountID,
        psnOnlineID: String? = nil
    ) {
        self.model = model
        self.host = host
        self.pin = pin
        self.consolePin = consolePin
        self.psnAccountID = psnAccountID
        self.psnOnlineID = psnOnlineID
    }
}

public protocol PSRegistrationServicing: Sendable {
    func register(_ request: PSRegistrationRequest) async throws -> PSRegisteredHost
}