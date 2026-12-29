import Foundation

/// PlayStation local-network discovery ("SRCH"/"WAKEUP") packet formatting and response parsing.
public enum PSDiscoveryProtocol {
    public static let ps5Port: UInt16 = 9302
    public static let ps4Port: UInt16 = 987
    public static let ps5ProtocolVersion = "00030010"
    public static let ps4ProtocolVersion = "00020020"

    public enum Command: Sendable, Equatable {
        case search
        case wakeup(userCredential: UInt64)
    }

    /// Builds a discovery datagram. The returned data includes the terminating NUL byte,
    /// matching the PlayStation discovery protocol used by consoles on the LAN.
    public static func packet(model: PSConsoleModel, command: Command) -> Data {
        let version = model == .playStation5 ? ps5ProtocolVersion : ps4ProtocolVersion
        switch command {
        case .search:
            return Data("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:\(version)\n\0".utf8)
        case .wakeup(let credential):
            let string = """
            WAKEUP * HTTP/1.1
            client-type:vr
            auth-type:R
            model:w
            app-type:r
            user-credential:\(credential)
            device-discovery-protocol-version:\(version)
            \0
            """
            return Data(string.utf8)
        }
    }

    /// Builds the UDP search packet used during PIN registration search ("SRC3" for PS5).
    public static func registrationSearchPacket(model: PSConsoleModel) -> Data {
        model == .playStation5 ? Data("SRC3\0".utf8) : Data("SRC2\0".utf8)
    }

    public static func registrationSearchResponsePrefix(model: PSConsoleModel) -> String {
        model == .playStation5 ? "RES3" : "RES2"
    }

    /// Default UDP port used by the console registration search/response exchange.
    public static let registrationSearchPort: UInt16 = 9295
}

/// Parsed PlayStation discovery response.
public struct PSDiscoveryResponse: Sendable, Equatable {
    public enum State: String, Sendable, Equatable {
        case ready
        case standby
        case unknown
    }

    public var state: State
    public var hostAddress: String
    public var hostRequestPort: UInt16?
    public var systemVersion: String?
    public var discoveryProtocolVersion: String?
    public var hostName: String?
    public var hostType: String?
    public var hostID: String?
    public var runningAppTitleID: String?
    public var runningAppName: String?

    public init(
        state: State,
        hostAddress: String,
        hostRequestPort: UInt16? = nil,
        systemVersion: String? = nil,
        discoveryProtocolVersion: String? = nil,
        hostName: String? = nil,
        hostType: String? = nil,
        hostID: String? = nil,
        runningAppTitleID: String? = nil,
        runningAppName: String? = nil
    ) {
        self.state = state
        self.hostAddress = hostAddress
        self.hostRequestPort = hostRequestPort
        self.systemVersion = systemVersion
        self.discoveryProtocolVersion = discoveryProtocolVersion
        self.hostName = hostName
        self.hostType = hostType
        self.hostID = hostID
        self.runningAppTitleID = runningAppTitleID
        self.runningAppName = runningAppName
    }

    /// Parses a discovery response such as `HTTP/1.1 200 OK` followed by `key: value` lines.
    public static func parse(data: Data, remoteAddress: String) -> PSDiscoveryResponse? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        guard let statusLine = lines.first,
              statusLine.hasPrefix("HTTP/1.1 ") else {
            return nil
        }

        let statusParts = statusLine.split(separator: " ", omittingEmptySubsequences: true)
        guard statusParts.count >= 2, let statusCode = Int(statusParts[1]) else {
            return nil
        }

        let state: State
        switch statusCode {
        case 200: state = .ready
        case 620: state = .standby
        default: state = .unknown
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            headers[key] = value
        }

        return PSDiscoveryResponse(
            state: state,
            hostAddress: remoteAddress,
            hostRequestPort: headers["host-request-port"].flatMap { UInt16($0) },
            systemVersion: headers["system-version"],
            discoveryProtocolVersion: headers["device-discovery-protocol-version"],
            hostName: headers["host-name"],
            hostType: headers["host-type"],
            hostID: headers["host-id"],
            runningAppTitleID: headers["running-app-titleid"],
            runningAppName: headers["running-app-name"]
        )
    }

    /// Converts the discovery response to the model used by KipDeck.
    public func discoveredConsole() -> PSDiscoveredConsole {
        let isPS5 = discoveryProtocolVersion == PSDiscoveryProtocol.ps5ProtocolVersion
        let defaultName = isPS5 ? "PlayStation 5" : "PlayStation 4"
        let name = hostName.flatMap { $0.isEmpty ? nil : $0 } ?? defaultName
        let normalizedMAC = hostID.flatMap(Self.normalizeMAC)
        return PSDiscoveredConsole(
            name: name,
            hostAddress: hostAddress,
            macAddress: normalizedMAC,
            model: isPS5 ? .playStation5 : .playStation4,
            duid: nil
        )
    }

    private static func normalizeMAC(_ raw: String) -> String? {
        let hex = raw.filter { $0.isHexDigit }.uppercased()
        guard hex.count == 12 else { return nil }
        let pairs = stride(from: 0, to: 12, by: 2).map { offset -> String in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            let end = hex.index(start, offsetBy: 2)
            return String(hex[start..<end])
        }
        return pairs.joined(separator: ":")
    }
}