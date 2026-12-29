import Darwin
import Foundation
@testable import PSKit

final class MockPS5RegistrationServer: @unchecked Sendable {
    let port: UInt16
    private let pin: UInt32
    private let udpFD: Int32
    private let tcpListenFD: Int32
    private(set) var sawEncryptedAccountHeader = false

    init(pin: UInt32) throws {
        self.pin = pin
        let udp = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard udp >= 0 else { throw POSIXError(.EIO) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindUDP = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(udp, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindUDP == 0 else { throw POSIXError(.EADDRINUSE) }

        var boundAddress = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(udp, $0, &length)
            }
        }
        let port = UInt16(bigEndian: boundAddress.sin_port)
        self.port = port
        self.udpFD = udp

        let tcp = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard tcp >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(tcp, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var listenAddress = sockaddr_in()
        listenAddress.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        listenAddress.sin_family = sa_family_t(AF_INET)
        listenAddress.sin_port = port.bigEndian
        listenAddress.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindTCP = withUnsafePointer(to: &listenAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(tcp, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindTCP == 0, Darwin.listen(tcp, 1) == 0 else {
            close(tcp)
            close(udp)
            throw POSIXError(.EADDRINUSE)
        }
        self.tcpListenFD = tcp
    }

    deinit {
        close(udpFD)
        close(tcpListenFD)
    }

    func start<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        let done = LockedBox(false)
        let serverError = LockedBox<Error?>(nil)

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            do {
                try self.serve()
            } catch {
                serverError.set(error)
            }
            done.set(true)
        }

        let result = try await body()
        for _ in 0..<500 {
            if done.get() { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        if let error = serverError.get() { throw error }
        return result
    }

    private func serve() throws {
        var sender = sockaddr_storage()
        var senderLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        var buffer = [UInt8](repeating: 0, count: 512)
        let received = buffer.withUnsafeMutableBytes { bytes in
            withUnsafeMutablePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(udpFD, bytes.baseAddress, bytes.count, 0, $0, &senderLength)
                }
            }
        }
        guard received == 5, Data(buffer.prefix(4)) == Data("SRC3".utf8) else {
            throw POSIXError(.EIO)
        }
        let response = Data("RES3".utf8)
        _ = response.withUnsafeBytes { bytes in
            withUnsafePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(udpFD, bytes.baseAddress, bytes.count, 0, $0, senderLength)
                }
            }
        }

        var clientAddress = sockaddr_storage()
        var clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let clientFD = withUnsafeMutablePointer(to: &clientAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                accept(tcpListenFD, $0, &clientLength)
            }
        }
        guard clientFD >= 0 else { throw POSIXError(.EIO) }
        defer { close(clientFD) }

        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let delimiter = Data("\r\n\r\n".utf8)
        while collected.range(of: delimiter) == nil {
            let count = recv(clientFD, &chunk, chunk.count, 0)
            guard count > 0 else { throw POSIXError(.ECONNRESET) }
            collected.append(contentsOf: chunk.prefix(count))
        }
        guard let headerRange = collected.range(of: delimiter) else { throw POSIXError(.EIO) }
        let headerText = String(decoding: collected[..<headerRange.lowerBound], as: UTF8.self)
        let contentLength = headerText
            .split(whereSeparator: \.isNewline)
            .first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)) }
            ?? 0
        guard contentLength > 0 else { throw POSIXError(.EIO) }

        var body = Data(collected[headerRange.upperBound...])
        while body.count < contentLength {
            let count = recv(clientFD, &chunk, chunk.count, 0)
            guard count > 0 else { throw POSIXError(.ECONNRESET) }
            body.append(contentsOf: chunk.prefix(count))
        }
        let payload = Data(body.prefix(contentLength))
        guard payload.count >= 0x1E0 else { throw POSIXError(.EIO) }

        // Recover the ambassador from the two aeropause halves embedded in the payload.
        var aeropause = [UInt8](repeating: 0, count: 16)
        for index in 0..<8 {
            aeropause[index] = payload[0x191 + index]
            aeropause[8 + index] = payload[0xC7 + index]
        }
        let key1Offset = Int(payload[0] >> 3)
        let key0Offset = Int(payload[0x18D] & 0x1F)
        var ambassador = [UInt8](repeating: 0, count: 16)
        for index in 0..<16 {
            let keyByte = PSRPCrypt.ps5Keys1[index * 0x20 + key1Offset]
            ambassador[index] = (aeropause[index] &- 0xD3 &- UInt8(index)) ^ keyByte
        }
        let crypt = try PSRPCrypt(
            ambassador: Data(ambassador),
            pin: pin,
            key0Offset: key0Offset,
            key1Offset: key1Offset
        )
        let inner = try crypt.decrypt(Data(payload[0x1E0...]), counter: 0)
        sawEncryptedAccountHeader = String(decoding: inner, as: UTF8.self).contains("Np-AccountId:")

        let payloadResponse = [
            "HTTP/1.1 200 OK",
            "PS5-Nickname: Test PS5",
            "PS5-RegistKey: 00112233445566778899AABBCCDDEEFF",
            "RP-KeyType: 0",
            "RP-Key: 0123456789ABCDEF0123456789ABCDEF",
            "PS5-Mac: AABBCCDDEEFF",
            "",
            ""
        ].joined(separator: "\r\n")
        let encrypted = try crypt.encrypt(Data(payloadResponse.utf8), counter: 0)
        let outerHeader = "HTTP/1.1 200 OK\r\nContent-Length: \(encrypted.count)\r\n\r\n"
        var responseData = Data(outerHeader.utf8)
        responseData.append(encrypted)
        try responseData.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let sent = send(clientFD, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                guard sent > 0 else { throw POSIXError(.EIO) }
                offset += sent
            }
        }
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()

    init(_ value: T) {
        self.value = value
    }

    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: T) {
        lock.lock()
        defer { lock.unlock() }
        value = newValue
    }
}