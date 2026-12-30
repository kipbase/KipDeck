import Darwin
import Foundation

/// Authenticated TCP control channel (`/sie/ps5/rp/sess/ctrl`) used by PS5 Remote Play.
///
/// After the HTTP upgrade the same socket carries length-prefixed control messages
/// (`uint32` big-endian length, `uint16` big-endian type, 2 reserved bytes) whose
/// payloads are encrypted with RPCrypt counters.
final class PSControlChannel: @unchecked Sendable {
    enum MessageType: UInt16 {
        case remotePlayEnded = 0x3
        case sessionID = 0x33
        case switchToStream = 0x34
        case login = 0x5
        case loginPINRequest = 0x4
        case enableDualSenseFeatures = 0x13
        case dualSenseControl = 0x11
        case gotoBed = 0x50
        case heartbeatRequest = 0xfe
        case heartbeatReply = 0x1fe
    }

    /// Chiaki `ctrl_enable_features` payloads for DualSense feature enablement.
    static let dualSenseEnablePayload = Data([0x00, 0x40, 0x00])
    static let dualSenseConnectPayload = Data([
        0xa0, 0xab, 0x51, 0xbd, 0xd1, 0x7e, 0x00, 0x00,
        0xff, 0xff, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00
    ])

    private let fd: Int32
    private let crypt: PSAuthCrypt
    private let sendLock = NSLock()
    private var localCounter: UInt64 = 5
    private var remoteCounter: UInt64 = 0
    private var buffer = Data()
    private(set) var sessionID: String?
    private(set) var streamSwitchAckReceived = false
    private(set) var serverType: UInt8?
    private var featuresEnabled = false
    private var closed = false
    private(set) var sessionIDIsFallback = false

    private init(fd: Int32, crypt: PSAuthCrypt, initialBuffer: Data) {
        self.fd = fd
        self.crypt = crypt
        self.buffer = initialBuffer
    }

    deinit {
        closeSocket()
    }

    static func connect(connectInfo: PSStreamConnectInfo, nonce: Data, timeoutMilliseconds: Int = 5_000) throws -> PSControlChannel {
        let crypt = try PSAuthCrypt(nonce: nonce, hostKey: connectInfo.registeredHost.hostKey)
        let addresses = try PSSocket.resolve(host: connectInfo.host, port: connectInfo.port, sockType: SOCK_STREAM)
        guard !addresses.isEmpty else {
            throw PSStreamError.connectionFailed("The console address could not be resolved.")
        }

        var lastError: Error = PSStreamError.connectionFailed("No usable address.")
        for address in addresses {
            var socketFD: Int32 = -1
            do {
                socketFD = try PSSocket.connectTCP(address: address, timeoutMilliseconds: timeoutMilliseconds)
                let request = try makeRequest(connectInfo: connectInfo, crypt: crypt)
                PSDebugLog.log("ctrl request regKey=\(connectInfo.registeredHost.registrationKey.map { String(format: "%02x", $0) }.joined()) hostKey=\(connectInfo.registeredHost.hostKey.map { String(format: "%02x", $0) }.joined()) request=\(String(data: request, encoding: .utf8) ?? "")")
                try PSSocket.sendAll(socketFD, data: request, timeoutMilliseconds: timeoutMilliseconds)
                let (headerData, remainder) = try PSSocket.receive(
                    until: Data("\r\n\r\n".utf8),
                    fd: socketFD,
                    maxBytes: 64 * 1024,
                    timeoutMilliseconds: timeoutMilliseconds
                )
                guard let parsed = PSRegistrationProtocol.parseHTTPResponseHead(headerData) else {
                    throw PSStreamError.protocolViolation("The console returned an invalid control response.")
                }
                guard parsed.statusCode == 200 else {
                    throw PSStreamError.connectionFailed("The console rejected the control channel (HTTP \(parsed.statusCode)).")
                }

                let channel = PSControlChannel(fd: socketFD, crypt: crypt, initialBuffer: remainder)
                if let serverTypeValue = parsed.headers["rp-server-type"] {
                    guard let encrypted = Data(base64Encoded: serverTypeValue) else {
                        throw PSStreamError.protocolViolation("Invalid RP-Server-Type header.")
                    }
                    let decrypted = try crypt.decrypt(encrypted, counter: channel.remoteCounter)
                    PSDebugLog.log("ctrl http 200 serverTypeHeader=\(serverTypeValue) decodedLen=\(encrypted.count) decrypted=\(PSDebugLog.hex(decrypted)) counter=\(channel.remoteCounter)")
                    if encrypted.count == 0x10 {
                        channel.remoteCounter += 1
                        channel.serverType = decrypted.first
                    } else {
                        PSDebugLog.log("ctrl server type unexpected length; NOT incrementing remote counter")
                    }
                } else {
                    PSDebugLog.log("ctrl http 200 without RP-Server-Type header")
                }

                try channel.waitForSessionID(timeoutMilliseconds: 10_000)
                return channel
            } catch {
                if socketFD >= 0 {
                    Darwin.close(socketFD)
                }
                lastError = error
            }
        }
        throw lastError
    }

    private static func makeRequest(connectInfo: PSStreamConnectInfo, crypt: PSAuthCrypt) throws -> Data {
        let registrationKey = connectInfo.registeredHost.registrationKey
        var did = Data([0x00, 0x18, 0x00, 0x00, 0x00, 0x07, 0x00, 0x40, 0x00, 0x80])
        for _ in 0..<16 {
            did.append(UInt8.random(in: 0...255))
        }
        did.append(Data(count: 6))

        let auth = try crypt.encrypt(registrationKey, counter: 0).base64EncodedString()
        let didBase64 = try crypt.encrypt(did, counter: 1).base64EncodedString()
        let osType = Data("Win10.0.0\0".utf8)
        let osTypeBase64 = try crypt.encrypt(osType, counter: 2).base64EncodedString()
        let bitrateBase64 = try crypt.encrypt(Data(count: 4), counter: 3).base64EncodedString()
        // 1 = H.264, little-endian uint32.
        let envType = UInt32(ProcessInfo.processInfo.environment["KIPDECK_STREAM_TYPE"] ?? "") ?? 1
        let streamingType = Data([UInt8(envType & 0xff), UInt8((envType >> 8) & 0xff), 0, 0])
        let streamingTypeBase64 = try crypt.encrypt(streamingType, counter: 4).base64EncodedString()

        let header = "GET /sie/ps5/rp/sess/ctrl HTTP/1.1\r\n"
            + "Host: \(connectInfo.host):\(connectInfo.port)\r\n"
            + "User-Agent: remoteplay Windows\r\n"
            + "Connection: keep-alive\r\n"
            + "Content-Length: 0\r\n"
            + "RP-Auth: \(auth)\r\n"
            + "RP-Version: 1.0\r\n"
            + "RP-Did: \(didBase64)\r\n"
            + "RP-ControllerType: 3\r\n"
            + "RP-ClientType: 11\r\n"
            + "RP-OSType: \(osTypeBase64)\r\n"
            + "RP-ConPath: 1\r\n"
            + "RP-PadProcNo: 3\r\n"
            + "RP-StartBitrate: \(bitrateBase64)\r\n"
            + "RP-StreamingType: \(streamingTypeBase64)\r\n"
            + "\r\n"
        return Data(header.utf8)
    }

    private func waitForSessionID(timeoutMilliseconds: Int) throws {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while sessionID == nil {
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else {
                throw PSStreamError.connectionFailed("The console did not return a Remote Play session ID in time.")
            }
            if let message = try readMessage(timeoutMilliseconds: remaining) {
                try handle(messageType: message.type, payload: message.payload)
            }
        }
    }

    /// Reads and handles one pending control message. Returns false when the read timed out
    /// without a complete message (the connection is still alive).
    func pumpIncoming(timeoutMilliseconds: Int = 1_000) throws -> Bool {
        guard let message = try readMessage(timeoutMilliseconds: timeoutMilliseconds) else {
            return false
        }
        try handle(messageType: message.type, payload: message.payload)
        return true
    }

    func waitForStreamSwitchAck(timeoutMilliseconds: Int = 10_000) throws {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while !streamSwitchAckReceived {
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else {
                throw PSStreamError.connectionFailed("The console did not acknowledge switching to the stream connection in time.")
            }
            if let message = try readMessage(timeoutMilliseconds: remaining) {
                try handle(messageType: message.type, payload: message.payload)
            }
        }
    }

    private func handle(messageType: UInt16, payload: Data) throws {
        PSDebugLog.log("ctrl recv type=\(String(format: "0x%x", messageType)) payloadLen=\(payload.count) payload=\(PSDebugLog.hex(payload)) remoteCounter=\(remoteCounter)")
        switch MessageType(rawValue: messageType) {
        case .remotePlayEnded:
            throw PSStreamError.remotePlayEnded
        case .switchToStream:
            streamSwitchAckReceived = true
        case .sessionID:
            // Chiaki skips the leading size byte and, if the payload is missing or does not
            // look like a console session ID, falls back to a local timestamp + random string
            // instead of failing the whole control connection.
            if let valid = Self.validSessionID(from: payload) {
                sessionID = valid
                sessionIDIsFallback = false
                PSDebugLog.log("ctrl session id valid=\(valid) payload=\(PSDebugLog.hex(payload))")
            } else {
                sessionID = Self.makeFallbackSessionID()
                sessionIDIsFallback = true
                PSDebugLog.log("ctrl session id INVALID -> fallback=\(sessionID ?? "") payload=\(PSDebugLog.hex(payload)) remoteCounterNow=\(remoteCounter)")
            }
            enableFeatures()
        case .heartbeatRequest:
            try send(messageType: MessageType.heartbeatReply.rawValue, payload: Data())
        case .loginPINRequest:
            throw PSStreamError.authenticationRequired
        case .login:
            if let state = payload.first, state != 0 {
                throw PSStreamError.authenticationRequired
            }
        default:
            break
        }
    }

    /// Mirrors Chiaki's `ctrl_enable_features`: enable DualSense features, then
    /// send the microphone and display device messages PS5 expects before it
    /// will send the switch-to-stream acknowledgment.
    private func enableFeatures() {
        guard !featuresEnabled else { return }
        featuresEnabled = true
        try? send(messageType: MessageType.enableDualSenseFeatures.rawValue, payload: Self.dualSenseEnablePayload)
        try? send(messageType: MessageType.dualSenseControl.rawValue, payload: Self.dualSenseConnectPayload)
        let micToggle = Data([0, 1, 1, 89])
        try? send(messageType: 0x36, payload: micToggle)
        try? send(messageType: 0x36, payload: micToggle)
        try? send(messageType: 0x910, payload: Data(count: 4))
    }

    private static func validSessionID(from payload: Data) -> String? {
        guard payload.count >= 25 else { return nil }
        let idData = payload.dropFirst()
        guard idData.count >= 24, idData.count < 80,
              let id = String(data: idData, encoding: .utf8),
              id.allSatisfy(\.isASCII), id.allSatisfy({ $0.isLetter || $0.isNumber }) else {
            return nil
        }
        return id
    }

    private static func makeFallbackSessionID() -> String {
        let seconds = String(Int(Date().timeIntervalSince1970))
        let random = Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        return seconds + random
    }

    /// Encrypts the LaunchSpec JSON with the session RPCrypt (counter 0), matching Chiaki.
    func encryptLaunchSpec(_ data: Data) throws -> Data {
        try crypt.encrypt(data, counter: 0)
    }

    /// Asks the console to enter Rest Mode. Mirrors Chiaki's `chiaki_ctrl_goto_bed`:
    /// control message 0x50 with an empty payload.
    func sendGotoBed() throws {
        try send(messageType: MessageType.gotoBed.rawValue, payload: Data())
    }

    func send(messageType: UInt16, payload: Data) throws {
        sendLock.lock()
        defer { sendLock.unlock() }

        var encrypted = Data()
        if !payload.isEmpty {
            encrypted = try crypt.encrypt(payload, counter: localCounter)
            localCounter += 1
        }
        var header = Data()
        var length = UInt32(encrypted.count).bigEndian
        var type = messageType.bigEndian
        var reserved: UInt16 = 0
        withUnsafeBytes(of: &length) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: &type) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: &reserved) { header.append(contentsOf: $0) }
        var packet = header
        packet.append(encrypted)
        PSDebugLog.log("ctrl send type=\(String(format: "0x%x", messageType)) payloadLen=\(payload.count) localCounterUsed=\(localCounter)")
        try PSSocket.sendAll(fd, data: packet, timeoutMilliseconds: 5_000)
    }

    func readMessage(timeoutMilliseconds: Int) throws -> (type: UInt16, payload: Data)? {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while true {
            if buffer.count >= 8 {
                let payloadSize = Int(Self.readUInt32BE(buffer, offset: 0))
                guard payloadSize <= 1024 * 1024 else {
                    throw PSStreamError.protocolViolation("The console sent an oversized control message.")
                }
                if buffer.count >= 8 + payloadSize {
                    let type = Self.readUInt16BE(buffer, offset: 4)
                    let start = buffer.startIndex + 8
                    let payload = Data(buffer[start..<start + payloadSize])
                    buffer.removeFirst(8 + payloadSize)
                    return try decode(type: type, payload: payload)
                }
            }
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else {
                if buffer.isEmpty {
                    return nil
                }
                throw PSSocketError.timeout
            }
            do {
                try readMore(timeoutMilliseconds: remaining)
            } catch PSSocketError.timeout {
                if buffer.isEmpty {
                    return nil
                }
            }
        }
    }

    private func decode(type: UInt16, payload: Data) throws -> (type: UInt16, payload: Data) {
        if payload.isEmpty {
            return (type, payload)
        }
        let decrypted = try crypt.decrypt(payload, counter: remoteCounter)
        remoteCounter += 1
        return (type, decrypted)
    }

    private func readMore(timeoutMilliseconds: Int) throws {
        try PSSocket.wait(fd, events: Int16(POLLIN), timeoutMilliseconds: timeoutMilliseconds)
        var chunk = [UInt8](repeating: 0, count: 4096)
        let received = chunk.withUnsafeMutableBytes { bytes in
            Darwin.recv(fd, bytes.baseAddress, bytes.count, 0)
        }
        if received > 0 {
            buffer.append(chunk, count: received)
            return
        }
        if received == 0 {
            throw PSSocketError.connectionClosed
        }
        if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
            return
        }
        throw PSSocketError.system(PSSocket.errorString())
    }

    private static func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        let start = data.startIndex + offset
        return (UInt32(data[start]) << 24)
            | (UInt32(data[start + 1]) << 16)
            | (UInt32(data[start + 2]) << 8)
            | UInt32(data[start + 3])
    }

    private static func readUInt16BE(_ data: Data, offset: Int) -> UInt16 {
        let start = data.startIndex + offset
        return (UInt16(data[start]) << 8) | UInt16(data[start + 1])
    }

    func closeSocket() {
        guard !closed else { return }
        closed = true
        Darwin.close(fd)
    }
}
