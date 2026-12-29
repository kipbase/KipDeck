import Darwin
import Foundation
import Testing
@testable import PSKit

private final class MockPS5SessionServer: @unchecked Sendable {
    let port: UInt16
    private let listenFD: Int32
    let requestBox = LockedBox<String>("")

    init(response: String) throws {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 1) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        self.port = UInt16(bigEndian: actual.sin_port)
        self.listenFD = fd

        let requestBox = self.requestBox
        DispatchQueue.global(qos: .userInitiated).async {
            var client = sockaddr_storage()
            var clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let clientFD = withUnsafeMutablePointer(to: &client) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(fd, $0, &clientLength)
                }
            }
            guard clientFD >= 0 else { return }
            defer { close(clientFD) }
            var received = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while received.range(of: Data("\r\n\r\n".utf8)) == nil {
                let count = recv(clientFD, &buffer, buffer.count, 0)
                if count <= 0 { break }
                received.append(buffer, count: count)
            }
            requestBox.set(String(data: received, encoding: .utf8) ?? "")
            _ = response.withCString { pointer in
                send(clientFD, pointer, strlen(pointer), 0)
            }
        }
    }

    deinit {
        close(listenFD)
    }
}

@Test func sessionRequestHeaderUsesRegisteredKey() {
    let key = Data([0x01, 0xAB, 0x00, 0xFF])
    let header = String(
        data: PSSessionInitiation.requestHeader(hostHeader: "192.168.1.50:9295", registrationKey: key),
        encoding: .utf8
    ) ?? ""
    #expect(header.hasPrefix("GET /sie/ps5/rp/sess/init HTTP/1.1\r\n"))
    #expect(header.contains("RP-Registkey: 01ab\r\n"))
    #expect(header.contains("Rp-Version: 1.0\r\n"))
    #expect(header.contains("Host: 192.168.1.50:9295\r\n"))
}

@Test func sessionInitiationParsesNonce() throws {
    let nonce = Data((0..<16).map { UInt8($0) })
    let response = "HTTP/1.1 200 OK\r\n"
        + "RP-Nonce: \(nonce.base64EncodedString())\r\n"
        + "RP-Server-Type: 0x2\r\n"
        + "Connection: close\r\n\r\n"
    let server = try MockPS5SessionServer(response: response)

    let result = try PSSessionInitiation.request(
        host: "127.0.0.1",
        port: server.port,
        registrationKey: Data([0xAA, 0xBB, 0xCC, 0x00, 0x11]),
        timeoutMilliseconds: 2_000
    )

    #expect(result.statusCode == 200)
    #expect(result.nonce == nonce)
    #expect(result.serverType == 2)
    let request = server.requestBox.get()
    #expect(request.contains("RP-Registkey: aabbcc\r\n"))
}

@Test func sessionInitiationReportsConsoleInUse() throws {
    let server = try MockPS5SessionServer(
        response: "HTTP/1.1 400 Bad Request\r\nRP-Application-Reason: 0x80108b10\r\n\r\n"
    )

    do {
        _ = try PSSessionInitiation.request(
            host: "127.0.0.1",
            port: server.port,
            registrationKey: Data(repeating: 0x42, count: 16),
            timeoutMilliseconds: 2_000
        )
        Issue.record("Expected session initiation to reject the session.")
    } catch let error as PSStreamError {
        #expect(error == .connectionFailed("The console rejected the session request (HTTP 400, Remote Play is already in use)."))
    }
}

private final class MockPS5StreamServer: @unchecked Sendable {
    let port: UInt16
    private let listenFD: Int32
    private let udpFD: Int32
    private let nonce: Data
    private let hostKey: Data
    private let registrationKey: Data
    let sessionID = "PS5TestSessionId0123456789ABCDEF"
    let ctrlValid = LockedBox(false)
    let udpCookieValid = LockedBox(false)

    init(nonce: Data, hostKey: Data, registrationKey: Data) throws {
        self.nonce = nonce
        self.hostKey = hostKey
        self.registrationKey = registrationKey
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 4) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        let resolvedPort = UInt16(bigEndian: actual.sin_port)
        let udp = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        if udp >= 0 {
            var udpAddress = sockaddr_in()
            udpAddress.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            udpAddress.sin_family = sa_family_t(AF_INET)
            udpAddress.sin_port = resolvedPort.bigEndian
            udpAddress.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            let boundUDP = withUnsafePointer(to: &udpAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(udp, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if boundUDP != 0 {
                close(udp)
            }
        }
        self.udpFD = udp
        self.port = resolvedPort
        self.listenFD = fd
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            serve()
        }
        if udp >= 0 {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                serveTakion()
            }
        }
    }

    deinit {
        close(listenFD)
        if udpFD >= 0 { close(udpFD) }
    }

    private func serveTakion() {
        var client = sockaddr_storage()
        var clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        var buffer = [UInt8](repeating: 0, count: 2048)
        func receive() -> [UInt8]? {
            clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let count = withUnsafeMutablePointer(to: &client) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    buffer.withUnsafeMutableBytes { bytes in
                        recvfrom(udpFD, bytes.baseAddress, bytes.count, 0, sockaddrPointer, &clientLength)
                    }
                }
            }
            guard count > 0 else { return nil }
            return Array(buffer[0..<count])
        }
        func send(_ data: Data) {
            _ = withUnsafePointer(to: &client) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    data.withUnsafeBytes { raw in
                        sendto(udpFD, raw.baseAddress, data.count, 0, sockaddrPointer, clientLength)
                    }
                }
            }
        }
        func packet(tag: UInt32, chunkType: UInt8, payload: Data, flags: UInt8 = 0) -> Data {
            var p = Data([0])
            var t = tag.bigEndian; withUnsafeBytes(of: &t) { p.append(contentsOf: $0) }
            p.append(Data(count: 4))
            var zero = UInt32(0).bigEndian; withUnsafeBytes(of: &zero) { p.append(contentsOf: $0) }
            p.append(chunkType); p.append(flags)
            var length = UInt16(payload.count + 4).bigEndian; withUnsafeBytes(of: &length) { p.append(contentsOf: $0) }
            p.append(payload)
            return p
        }
        guard let initPacket = receive(), initPacket.count == 33 else { return }
        let localTag = (UInt32(initPacket[17]) << 24) | (UInt32(initPacket[18]) << 16)
            | (UInt32(initPacket[19]) << 8) | UInt32(initPacket[20])
        let cookie = Data((0..<32).map { UInt8(0x70 + $0) })
        var ackPayload = Data()
        var tagBytes = UInt32(0x55667788).bigEndian; withUnsafeBytes(of: &tagBytes) { ackPayload.append(contentsOf: $0) }
        var rwnd = UInt32(0x18000).bigEndian; withUnsafeBytes(of: &rwnd) { ackPayload.append(contentsOf: $0) }
        for _ in 0..<2 {
            var streams = UInt16(0x64).bigEndian; withUnsafeBytes(of: &streams) { ackPayload.append(contentsOf: $0) }
        }
        withUnsafeBytes(of: &tagBytes) { ackPayload.append(contentsOf: $0) }
        ackPayload.append(cookie)
        send(packet(tag: localTag, chunkType: 2, payload: ackPayload))
        guard let cookiePacket = receive(), cookiePacket.count == 49 else { return }
        udpCookieValid.set(Data(cookiePacket[17...]) == cookie)
        send(packet(tag: localTag, chunkType: 0xb, payload: Data()))

        // Receive the BIG message (DATA chunks on channel 1).
        var bigData = Data()
        var firstChunk = true
        while true {
            guard let incoming = receive(), incoming.count > 26 else { return }
            // incoming: base(1) + header(16) + seq(4)+channel(2)+zero(2)+type(1)+body
            let flags = incoming[1 + 13]
            let payloadSize = (Int(incoming[1 + 14]) << 8) | Int(incoming[1 + 15])
            let dataHeaderSize = firstChunk ? 9 : 8
            let bodyStart = 1 + 16 + dataHeaderSize
            let bodyEnd = min(incoming.count, 1 + 16 + payloadSize - 4)
            if bodyEnd > bodyStart { bigData.append(contentsOf: incoming[bodyStart..<bodyEnd]) }
            firstChunk = false
            if flags != 0 { break }
        }
        var reader = PSProtobuf.Reader(bigData)
        var sessionKey = ""
        var launchSpecB64 = ""
        var remotePub = Data()
        var clientVersion: UInt32 = 0
        while !reader.isAtEnd {
            guard let field = try? reader.nextField() else { return }
            if field.field == 2, field.wireType == .lengthDelimited, let payload = field.value {
                var r = PSProtobuf.Reader(payload)
                while !r.isAtEnd {
                    guard let f = try? r.nextField() else { break }
                    switch (f.field, f.wireType) {
                    case (1, .varint): clientVersion = UInt32((try? PSProtobuf.readVarint(f.value ?? Data())) ?? 0)
                    case (2, .lengthDelimited): sessionKey = String(data: f.value ?? Data(), encoding: .utf8) ?? ""
                    case (3, .lengthDelimited): launchSpecB64 = String(data: f.value ?? Data(), encoding: .utf8) ?? ""
                    case (5, .lengthDelimited): remotePub = f.value ?? Data()
                    default: break
                    }
                }
            }
        }
        guard clientVersion == 12, sessionKey == sessionID, remotePub.count == 65,
              let launchSpecRaw = Data(base64Encoded: launchSpecB64) else { return }
        guard let crypt = try? PSAuthCrypt(nonce: nonce, hostKey: hostKey) else { return }
        let keyStream = (try? crypt.encrypt(Data(count: launchSpecRaw.count), counter: 0)) ?? Data()
        let plain = Data(zip(launchSpecRaw, keyStream).map { $0 ^ $1 }).dropLast(0)
        let jsonData = Data(plain.dropLast()) // trailing NUL
        let json = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any]
        guard let keyString = json?["handshakeKey"] as? String, let handshakeKey = Data(base64Encoded: keyString) else { return }

        guard let consoleECDH = try? PSECDH() else { return }
        let pub = consoleECDH.localPublicKey()
        let sig = consoleECDH.signature(handshakeKey: handshakeKey)
        var bangPayload = Data()
        PSProtobuf.writeVarintField(1, 12, to: &bangPayload)
        PSProtobuf.writeVarintField(2, 1, to: &bangPayload)
        PSProtobuf.writeVarintField(3, 1, to: &bangPayload)
        PSProtobuf.writeVarintField(4, 1, to: &bangPayload)
        PSProtobuf.writeStringField(5, sessionID, to: &bangPayload)
        PSProtobuf.writeBytesField(8, pub, to: &bangPayload)
        PSProtobuf.writeBytesField(9, sig, to: &bangPayload)
        var bang = Data()
        PSProtobuf.writeVarintField(1, 1, to: &bang)
        PSProtobuf.writeBytesField(3, bangPayload, to: &bang)
        func sendData(_ protobuf: Data) {
            var payload = Data()
            var seq = UInt32(1).bigEndian; withUnsafeBytes(of: &seq) { payload.append(contentsOf: $0) }
            var channel = UInt16(1).bigEndian; withUnsafeBytes(of: &channel) { payload.append(contentsOf: $0) }
            payload.append(Data(count: 2))
            payload.append(0)
            payload.append(protobuf)
            send(packet(tag: localTag, chunkType: 0, payload: payload, flags: 1))
        }
        // Send STREAMINFO early with one 1080p profile and a 14-byte audio header.
        var resolution = Data()
        PSProtobuf.writeVarintField(1, 1920, to: &resolution)
        PSProtobuf.writeVarintField(2, 1080, to: &resolution)
        PSProtobuf.writeBytesField(3, Data([0, 0, 0, 1, 0x67, 0x64, 0x00, 0x1F]), to: &resolution)
        var streamInfoPayload = Data()
        PSProtobuf.writeBytesField(1, resolution, to: &streamInfoPayload)
        PSProtobuf.writeBytesField(2, Data(repeating: 0x11, count: 14), to: &streamInfoPayload)
        var streamInfo = Data()
        PSProtobuf.writeVarintField(1, 13, to: &streamInfo)
        PSProtobuf.writeBytesField(15, streamInfoPayload, to: &streamInfo)
        sendData(streamInfo)
        sendData(bang)

        // Keep draining so the client's encrypted ACK/controller messages fit in the buffer.
        while receive() != nil {
            if udpFD < 0 { break }
        }
    }


    private func acceptClient() -> Int32 {
        var client = sockaddr_storage()
        var clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        return withUnsafeMutablePointer(to: &client) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                accept(listenFD, $0, &clientLength)
            }
        }
    }

    private func readHeader(_ fd: Int32) -> Data {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 1024)
        while data.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = chunk.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count <= 0 { break }
            data.append(chunk, count: count)
        }
        return data
    }

    private func writeAll(_ fd: Int32, _ data: Data) {
        _ = data.withUnsafeBytes { raw in
            send(fd, raw.baseAddress, data.count, 0)
        }
    }

    private func serve() {
        let sessionFD = acceptClient()
        guard sessionFD >= 0 else { return }
        _ = readHeader(sessionFD)
        let response = "HTTP/1.1 200 OK\r\nRP-Nonce: \(nonce.base64EncodedString())\r\nConnection: close\r\n\r\n"
        writeAll(sessionFD, Data(response.utf8))
        close(sessionFD)

        let ctrlFD = acceptClient()
        guard ctrlFD >= 0 else { return }
        defer { close(ctrlFD) }
        let headerData = readHeader(ctrlFD)
        let text = String(data: headerData, encoding: .utf8) ?? ""
        var headers: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        do {
            guard text.hasPrefix("GET /sie/ps5/rp/sess/ctrl HTTP/1.1") else { return }
            let crypt = try PSAuthCrypt(nonce: nonce, hostKey: hostKey)
            func decrypted(_ key: String, counter: UInt64) throws -> Data {
                guard let value = headers[key], let raw = Data(base64Encoded: value) else {
                    throw POSIXError(.EINVAL)
                }
                return try crypt.decrypt(raw, counter: counter)
            }
            let auth = try decrypted("rp-auth", counter: 0)
            let did = try decrypted("rp-did", counter: 1)
            let osType = try decrypted("rp-ostype", counter: 2)
            let startBitrate = try decrypted("rp-startbitrate", counter: 3)
            let streamingType = try decrypted("rp-streamingtype", counter: 4)
            let valid = auth == registrationKey
                && did.count == 32
                && osType == Data("Win10.0.0\0".utf8)
                && startBitrate == Data(count: 4)
                && streamingType == Data([1, 0, 0, 0])
            ctrlValid.set(valid)
            guard valid else { return }

            let serverType = try crypt.encrypt(Data([2, 0, 0, 0] + [UInt8](repeating: 0, count: 12)), counter: 0)
            let sessionPayload = try crypt.encrypt(Data([0x4a]) + Data(sessionID.utf8), counter: 1)
            var packet = Data()
            var length = UInt32(sessionPayload.count).bigEndian
            var type: UInt16 = UInt16(0x33).bigEndian
            var reserved: UInt16 = 0
            withUnsafeBytes(of: &length) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: &type) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: &reserved) { packet.append(contentsOf: $0) }
            packet.append(sessionPayload)

            var ackLength = UInt32(0).bigEndian
            var ackType = UInt16(0x34).bigEndian
            var ackReserved: UInt16 = 0
            withUnsafeBytes(of: &ackLength) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: &ackType) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: &ackReserved) { packet.append(contentsOf: $0) }

            let http = "HTTP/1.1 200 OK\r\n"
                + "RP-Server-Type: \(serverType.base64EncodedString())\r\n"
                + "Content-Length: 0\r\n\r\n"
            var combined = Data(http.utf8)
            combined.append(packet)
            writeAll(ctrlFD, combined)
            Thread.sleep(forTimeInterval: 0.5)
        } catch {
            return
        }
    }
}

@Test func authCryptDerivesPS5Keys() throws {
    let nonce = Data((0..<16).map { UInt8($0) })
    let hostKey = Data((0..<16).map { UInt8(0x10 + $0) })
    let crypt = try PSAuthCrypt(nonce: nonce, hostKey: hostKey)
    #expect(crypt.ambassador.map { String(format: "%02x", $0) }.joined() == "ac7d50f394ea6588f0488f76e4170c8a")
    #expect(crypt.bright.map { String(format: "%02x", $0) }.joined() == "c91f3930c120e8d02bd53a46799b210b")

    let plaintext = Data("remote-play".utf8)
    let encrypted = try crypt.encrypt(plaintext, counter: 7)
    #expect(encrypted != plaintext)
    #expect(try crypt.decrypt(encrypted, counter: 7) == plaintext)
}

@Test func streamSessionCompletesSessionAndControlHandshake() async throws {
    let nonce = Data((0..<16).map { UInt8(0x20 + $0) })
    let hostKey = Data((0..<16).map { UInt8(0x40 + $0) })
    let registrationKey = Data((0..<16).map { UInt8(0x60 + $0) })
    let server = try MockPS5StreamServer(nonce: nonce, hostKey: hostKey, registrationKey: registrationKey)
    let accountID = PSNAccountID(userID: 12345)!
    let registered = PSRegisteredHost(
        serverMAC: "00:11:22:33:44:55",
        serverNickname: "PS5-Test",
        registrationKey: registrationKey,
        keyType: 2,
        hostKey: hostKey
    )
    let console = PSConsole(
        accountID: accountID,
        name: "PS5-Test",
        model: .playStation5,
        hostAddress: "127.0.0.1",
        registeredHost: registered
    )
    let session = try PSStreamSession(console: console, port: server.port)

    try await session.start()
    #expect(server.ctrlValid.get())
    #expect(server.udpCookieValid.get())
    #expect(session.phase == PSStreamPhase.waitingForFirstFrame)
    await session.stop()
    #expect(session.phase == .idle)
}
