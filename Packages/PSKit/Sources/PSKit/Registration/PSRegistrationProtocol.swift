import Foundation

public enum PSRegistrationError: Error, Equatable, Sendable, LocalizedError {
    case invalidPIN
    case invalidConsolePIN
    case unsupportedModel(PSConsoleModel)
    case searchFailed(String)
    case connectionFailed(String)
    case timedOut
    case invalidResponse(String)
    case serverRejected(code: Int, reason: String?)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidPIN:
            return "The console PIN must be exactly 8 digits."
        case .invalidConsolePIN:
            return "The console login PIN must be 4 digits."
        case .unsupportedModel(let model):
            return "Local PIN registration is not implemented for \(model.rawValue) yet."
        case .searchFailed(let message):
            return "Could not find the console for registration: \(message)"
        case .connectionFailed(let message):
            return "Could not connect to the console for registration: \(message)"
        case .timedOut:
            return "The console did not respond to registration in time."
        case .invalidResponse(let message):
            return "The console returned an invalid registration response: \(message)"
        case .serverRejected(let code, let reason):
            let suffix = reason.map { " (\($0))" } ?? ""
            return "The console rejected registration with HTTP \(code)\(suffix)."
        case .cancelled:
            return "Registration was cancelled."
        }
    }
}

/// Pure wire-format implementation for PS5 local PIN registration.
enum PSRegistrationProtocol {
    static let pathPS5 = "/sie/ps5/rp/sess/rgst"
    static let clientTypePS5 = "dabfa2ec873de5839bee8d3f4c0239c4282c07c25c6077a2931afcf0adc0d34f"
    static let rpVersionPS5 = "1.0"
    static let payloadPrefixLength = 0x1E0

    static func requestHeader(hostHeader: String, payloadLength: Int) -> Data {
        // Remote Play's registration endpoint uses this HTTP-like framing.
        let header = "POST \(pathPS5) HTTP/1.1\r\n HTTP/1.1\r\n"
            + "HOST: \(hostHeader)\r\n"
            + "User-Agent: remoteplay Windows\r\n"
            + "Connection: close\r\n"
            + "Content-Length: \(payloadLength)\r\n"
            + "RP-Version: \(rpVersionPS5)\r\n"
            + "\r\n"
        return Data(header.utf8)
    }

    static func makePayload(
        accountID: PSNAccountID,
        pin: UInt32,
        ambassador: Data = PSRegistrationProtocol.randomAmbassador()
    ) throws -> (payload: Data, crypt: PSRPCrypt) {
        var payload = [UInt8](repeating: 0x41, count: payloadPrefixLength)
        let key0Offset = Int(payload[0x18D] & 0x1F)
        let key1Offset = Int(payload[0] >> 3)

        let crypt = try PSRPCrypt(
            ambassador: ambassador,
            pin: pin,
            key0Offset: key0Offset,
            key1Offset: key1Offset
        )
        let aeropause = try crypt.aeropause(key1Offset: key1Offset)
        let aeropauseBytes = [UInt8](aeropause)
        payload.replaceSubrange(0xC7..<0xCF, with: aeropauseBytes[8..<16])
        payload.replaceSubrange(0x191..<0x199, with: aeropauseBytes[0..<8])

        let innerHeader = "Client-Type: \(clientTypePS5)\r\n"
            + "Np-AccountId: \(accountID.base64)\r\n"
        let encrypted = try crypt.encrypt(Data(innerHeader.utf8), counter: 0)
        payload.append(contentsOf: encrypted)

        return (Data(payload), crypt)
    }

    /// Builds the encrypted registration payload used over a PSN hole-punching
    /// RUDP connection. The console supplies `customData1`, `data1` and `data2`
    /// during session negotiation; no console PIN is involved.
    static func makePSNPayload(
        accountID: PSNAccountID,
        customData1: Data,
        data1: Data,
        data2: Data,
        ambassador: Data = PSRegistrationProtocol.randomAmbassador()
    ) throws -> (payload: Data, crypt: PSRPCrypt) {
        var payload = [UInt8](repeating: 0x41, count: payloadPrefixLength)
        let key0Offset = Int(payload[0x18D] & 0x1F)
        let key1Offset = Int(payload[0] >> 3)

        let crypt = try PSRPCrypt(
            psnAmbassador: ambassador,
            key0Offset: key0Offset,
            customData1: customData1,
            data1: data1,
            data2: data2
        )
        let aeropauseBytes = [UInt8](try crypt.aeropausePSN(key1Offset: key1Offset))
        payload.replaceSubrange(0xC7..<0xCF, with: aeropauseBytes[8..<16])
        payload.replaceSubrange(0x191..<0x199, with: aeropauseBytes[0..<8])

        let innerHeader = "Client-Type: \(clientTypePS5)\r\n"
            + "Np-AccountId: \(accountID.base64)\r\n"
        let encrypted = try crypt.encrypt(Data(innerHeader.utf8), counter: 0)
        payload.append(contentsOf: encrypted)
        return (Data(payload), crypt)
    }

    /// Splits an HTTP response into its head and body.
    static func splitHTTPResponse(_ data: Data) -> (head: Data, body: Data)? {
        let delimiter = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: delimiter) else { return nil }
        let head = data[..<range.lowerBound]
        let body = data[range.upperBound...]
        return (Data(head), Data(body))
    }

    static func parseHTTPResponseHead(_ data: Data) -> (statusCode: Int, headers: [String: String])? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let statusLine = lines.first else { return nil }
        let statusParts = statusLine.split(separator: " ", omittingEmptySubsequences: true)
        guard let first = statusParts.first, first.hasPrefix("HTTP/1."), statusParts.count >= 2,
              let code = Int(statusParts[1]) else {
            return nil
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            headers[key] = value
        }
        return (code, headers)
    }

    static func parseResponse(
        statusCode: Int,
        headers: [String: String],
        body: Data,
        crypt: PSRPCrypt,
        consolePin: UInt32
    ) throws -> PSRegisteredHost {
        guard statusCode == 200 else {
            let reasonValue = headers["rp-application-reason"]
            let reason = reasonValue.map { describeReason($0) }
            throw PSRegistrationError.serverRejected(code: statusCode, reason: reason)
        }

        let decrypted = try crypt.decrypt(body, counter: 0)
        guard let text = String(data: decrypted, encoding: .utf8) ?? String(data: decrypted, encoding: .isoLatin1) else {
            throw PSRegistrationError.invalidResponse("Response payload is not text.")
        }

        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let lineString = String(line)
            guard let colon = lineString.firstIndex(of: ":") else { continue }
            let key = lineString[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = lineString[lineString.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            fields[key] = value
        }

        guard let registKeyHex = fields["ps5-registkey"],
              let registKey = parseHex(registKeyHex, maxBytes: 16),
              !registKey.isEmpty else {
            throw PSRegistrationError.invalidResponse("Missing or invalid PS5-RegistKey.")
        }
        guard let hostKeyHex = fields["rp-key"], let hostKey = parseHex(hostKeyHex, maxBytes: 16), hostKey.count == 16 else {
            throw PSRegistrationError.invalidResponse("Missing or invalid RP-Key.")
        }
        guard let macHex = fields["ps5-mac"], let macBytes = parseHex(macHex, maxBytes: 6), macBytes.count == 6 else {
            throw PSRegistrationError.invalidResponse("Missing or invalid PS5-Mac.")
        }
        guard let keyTypeValue = fields["rp-keytype"], let keyType = parseUInt32(keyTypeValue) else {
            throw PSRegistrationError.invalidResponse("Missing or invalid RP-KeyType.")
        }

        var paddedRegistKey = Data(count: 16)
        paddedRegistKey.replaceSubrange(0..<registKey.count, with: registKey)
        let mac = macBytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        let nickname = fields["ps5-nickname"].flatMap { $0.isEmpty ? nil : $0 } ?? "PS5"

        return PSRegisteredHost(
            serverMAC: mac,
            serverNickname: nickname,
            registrationKey: paddedRegistKey,
            keyType: keyType,
            hostKey: hostKey,
            consolePin: consolePin,
            rpVersion: rpVersionPS5
        )
    }

    static func describeReason(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespaces)
        let parsed: UInt32?
        if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
            parsed = UInt32(trimmed.dropFirst(2), radix: 16)
        } else if let decimal = UInt32(trimmed) {
            parsed = decimal
        } else {
            parsed = UInt32(trimmed, radix: 16)
        }
        switch parsed {
        case 0x80108B09: return "registration failed; check the PIN"
        case 0x80108B02: return "invalid PSN account ID"
        case 0x80108B10: return "Remote Play is already in use"
        case 0x80108B11: return "RP-Version mismatch"
        case 0x80108B15: return "Remote Play crashed on the console"
        default: return "reason \(trimmed)"
        }
    }

    static func parseHex(_ string: String, maxBytes: Int) -> Data? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count.isMultiple(of: 2), trimmed.count <= maxBytes * 2 else {
            return nil
        }
        var data = Data(capacity: trimmed.count / 2)
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let next = trimmed.index(index, offsetBy: 2)
            guard let byte = UInt8(trimmed[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    static func parseUInt32(_ string: String) -> UInt32? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
            return UInt32(trimmed.dropFirst(2), radix: 16)
        }
        return UInt32(trimmed)
    }

    static func randomAmbassador() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: UInt8.min...UInt8.max)
        }
        return Data(bytes)
    }
}