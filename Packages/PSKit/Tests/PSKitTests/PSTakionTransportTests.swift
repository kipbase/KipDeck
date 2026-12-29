import Darwin
import Foundation
import Testing
@testable import PSKit

private final class MockTakionServer: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    let cookieValid = LockedBox(false)
    let remoteTag: UInt32 = 0x11223344
    private let cookie = Data((0..<32).map { UInt8(0xA0 + $0) })

    init() throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw POSIXError(.EIO) }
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
        guard bound == 0 else {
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
        self.fd = fd
        self.port = UInt16(bigEndian: actual.sin_port)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            serve()
        }
    }

    deinit {
        close(fd)
    }

    private func serve() {
        var client = sockaddr_storage()
        var clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        var buffer = [UInt8](repeating: 0, count: 2048)

        func receive() -> ([UInt8], Int)? {
            clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let count = withUnsafeMutablePointer(to: &client) { clientPointer in
                clientPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    buffer.withUnsafeMutableBytes { bytes in
                        recvfrom(fd, bytes.baseAddress, bytes.count, 0, sockaddrPointer, &clientLength)
                    }
                }
            }
            guard count > 0 else { return nil }
            return (Array(buffer[0..<count]), count)
        }

        func send(_ data: Data) {
            _ = withUnsafePointer(to: &client) { clientPointer in
                clientPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    data.withUnsafeBytes { raw in
                        sendto(fd, raw.baseAddress, data.count, 0, sockaddrPointer, clientLength)
                    }
                }
            }
        }

        guard let (initPacket, _) = receive(), initPacket.count >= 33 else { return }
        guard initPacket[0] == 0, initPacket[13] == 1 else { return }
        let initPayload = Array(initPacket[17...])
        let localTag = readUInt32BE(initPayload, 0)
        guard readUInt32BE(initPayload, 4) == PSTakionTransport.aRWND,
              readUInt16BE(initPayload, 8) == PSTakionTransport.outboundStreams,
              readUInt16BE(initPayload, 10) == PSTakionTransport.inboundStreams,
              readUInt32BE(initPayload, 12) == localTag else { return }
        guard readUInt32BE(initPacket, 1) == 0 else { return }

        var ackPayload = Data()
        ackPayload.append(u32BE(remoteTag))
        ackPayload.append(u32BE(0x18000))
        ackPayload.append(u16BE(0x64))
        ackPayload.append(u16BE(0x64))
        ackPayload.append(u32BE(remoteTag))
        ackPayload.append(cookie)
        send(makePacket(tag: localTag, chunkType: 2, payload: ackPayload))

        guard let (cookiePacket, _) = receive(), cookiePacket.count == 1 + 16 + 32 else { return }
        let payload = Array(cookiePacket[17...])
        cookieValid.set(cookiePacket[13] == 0xa && Data(payload) == cookie)
        send(makePacket(tag: localTag, chunkType: 0xb, payload: Data()))
    }

    private func makePacket(tag: UInt32, chunkType: UInt8, payload: Data) -> Data {
        var packet = Data([0])
        packet.append(u32BE(tag))
        packet.append(Data(count: 4))
        packet.append(u32BE(0))
        packet.append(chunkType)
        packet.append(0)
        packet.append(u16BE(UInt16(payload.count + 4)))
        packet.append(payload)
        return packet
    }
}

private func u32BE(_ value: UInt32) -> Data {
    var v = value.bigEndian
    return withUnsafeBytes(of: &v) { Data($0) }
}

private func u16BE(_ value: UInt16) -> Data {
    var v = value.bigEndian
    return withUnsafeBytes(of: &v) { Data($0) }
}

private func readUInt32BE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
    (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
        | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
}

private func readUInt16BE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
    (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
}

@Test func takionTransportCompletesUDPHandshake() throws {
    let server = try MockTakionServer()
    let transport = try PSTakionTransport(host: "127.0.0.1", port: server.port)
    defer { transport.close() }

    try transport.handshake(timeoutMilliseconds: 1_000)

    #expect(transport.tagRemote == server.remoteTag)
    #expect(server.cookieValid.get())
}
