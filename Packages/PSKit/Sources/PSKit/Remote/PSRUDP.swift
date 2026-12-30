import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Minimal Swift implementation of SCE RUDP, the reliable UDP framing used by
/// PlayStation's "Remote Play over Internet" control channel.
final class PSRUDPMessage: @unchecked Sendable {
    var subtype: UInt8
    var type: UInt16
    var data: Data
    var remoteCounter: UInt16
    var submessage: PSRUDPMessage?

    init(subtype: UInt8, type: UInt16, data: Data, remoteCounter: UInt16, submessage: PSRUDPMessage?) {
        self.subtype = subtype
        self.type = type
        self.data = data
        self.remoteCounter = remoteCounter
        self.submessage = submessage
    }

    var payload: Data {
        guard data.count > 2 else { return Data() }
        return data.dropFirst(2)
    }
}

enum PSRUDPError: Error, LocalizedError, Equatable {
    case invalidPacket
    case timeout
    case disconnected
    case unexpectedMessage(expected: UInt16, actual: UInt8)
    case tooSmall
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidPacket: "RUDP 数据包格式无效"
        case .timeout: "RUDP 响应超时"
        case .disconnected: "RUDP 连接已断开"
        case .unexpectedMessage: "收到意外的 RUDP 消息"
        case .tooSmall: "RUDP 响应过短"
        case .network(let detail): "RUDP 网络错误：\(detail)"
        }
    }
}

/// Blocking RUDP client operating on an already-connected UDP socket.
final class PSRUDPClient {
    enum PacketType: UInt16 {
        case initRequest = 0x8030
        case initResponse = 0xD000
        case cookieRequest = 0x9030
        case cookieResponse = 0xA030
        case sessionMessage = 0x2030
        case ack = 0x2430
        case ctrlMessage = 0x0230
        case finish = 0xC000
    }

    private static let constant: UInt32 = 0x244F244F
    let fd: Int32
    private var counter: UInt16
    private var headerValue: UInt32
    private var closed = false

    init(fd: Int32) {
        self.fd = fd
        self.counter = UInt16.random(in: 0x1FF...0x5E00)
        self.headerValue = UInt32.random(in: 0...UInt32.max) &+ 0x8000
    }

    func close() {
        guard !closed else { return }
        closed = true
        Darwin.close(fd)
    }

    // MARK: - Packet encoding

    private func nextCounter() -> UInt16 {
        let value = counter
        counter &+= 1
        return value
    }

    private func serialize(type: UInt16, data: Data, submessage: Data? = nil) -> Data {
        let headerSize = 8 + data.count
        let size = UInt16(0xC000 | (headerSize & 0x0FFF))
        var out = Data(capacity: headerSize + (submessage?.count ?? 0))
        out.appendBE(size)
        out.appendBE(Self.constant)
        out.appendBE(type)
        out.append(data)
        if let submessage { out.append(submessage) }
        return out
    }

    private func sendInitMessage() throws {
        let local = nextCounter()
        var data = Data()
        data.appendBE(local)
        data.append(contentsOf: [0x0B, 0x01, 0x01, 0x00, 0x01, 0x00])
        data.appendBE(headerValue)
        data.append(contentsOf: [0x05, 0x82])
        try sendRaw(serialize(type: PacketType.initRequest.rawValue, data: data))
    }

    private func sendCookieMessage(_ response: Data) throws {
        let local = nextCounter()
        var data = Data()
        data.appendBE(local)
        data.append(contentsOf: [0x0B, 0x01, 0x01, 0x00, 0x01, 0x00])
        data.appendBE(headerValue)
        data.append(contentsOf: [0x05, 0x82])
        data.append(response)
        try sendRaw(serialize(type: PacketType.cookieRequest.rawValue, data: data))
    }

    private func sendSessionMessage(_ payload: Data, remoteCounter: UInt16) throws {
        let local = nextCounter()
        var subdata = Data()
        subdata.appendBE(local)
        subdata.append(payload)
        let sub = serialize(type: PacketType.ctrlMessage.rawValue, data: subdata)

        var outer = Data()
        outer.appendBE(local)
        outer.appendBE(remoteCounter)
        try sendRaw(serialize(type: PacketType.sessionMessage.rawValue, data: outer, submessage: sub))
    }

    private func sendAckMessage(remoteCounter: UInt16) throws {
        var data = Data()
        data.appendBE(counter)
        data.appendBE(remoteCounter)
        data.append(contentsOf: [0x00, 0x92])
        try sendRaw(serialize(type: PacketType.ack.rawValue, data: data))
    }

    private func sendRaw(_ data: Data) throws {
        guard !closed else { throw PSRUDPError.disconnected }
        var sent = 0
        try data.withUnsafeBytes { raw in
            while sent < data.count {
                let n = Darwin.send(fd, raw.baseAddress!.advanced(by: sent), data.count - sent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw PSRUDPError.network(String(cString: strerror(errno)))
                }
                sent += n
            }
        }
    }

    // MARK: - Packet decoding

    static func parse(_ raw: Data, original: Data? = nil) throws -> PSRUDPMessage {
        guard raw.count >= 8 else { throw PSRUDPError.invalidPacket }
        let source = original ?? raw
        let bytes = [UInt8](raw)
        let rawSize = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        let type = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
        let length = Int(rawSize & 0x0FFF)
        let available = raw.count - 8
        let dataCount = length > 8 ? min(length - 8, available) : 0
        let data = Data(bytes[8..<(8 + dataCount)])
        var remoteCounter: UInt16 = 0
        if data.count >= 2 {
            remoteCounter = (UInt16(bytes[8]) << 8 | UInt16(bytes[9])) &+ 1
        }
        let remaining = available - dataCount
        var sub: PSRUDPMessage?
        if remaining >= 8 {
            sub = try parse(Data(bytes[(8 + dataCount)...]), original: source)
        }
        return PSRUDPMessage(subtype: bytes[6], type: type, data: data, remoteCounter: remoteCounter, submessage: sub)
    }

    private func receiveRaw(timeoutMs: Int32) throws -> Data {
        guard !closed else { throw PSRUDPError.disconnected }
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, timeoutMs)) * 1_000_000
        while true {
            let remaining = DispatchTime.now().uptimeNanoseconds
            let waitMs = remaining >= deadline ? 0 : Int32(min(1000, (deadline - remaining) / 1_000_000))
            let r = poll(&pfd, 1, waitMs)
            if r < 0 {
                if errno == EINTR { continue }
                throw PSRUDPError.network(String(cString: strerror(errno)))
            }
            if r == 0 {
                if DispatchTime.now().uptimeNanoseconds >= deadline { throw PSRUDPError.timeout }
                continue
            }
            var buffer = [UInt8](repeating: 0, count: 2048)
            let n = Darwin.recv(fd, &buffer, buffer.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                throw PSRUDPError.network(String(cString: strerror(errno)))
            }
            if n <= 8 { throw PSRUDPError.invalidPacket }
            return Data(buffer[0..<n])
        }
    }

    private func receiveMatching(_ recvType: PacketType, minimumData: Int, timeoutMs: Int32 = 1000) throws -> PSRUDPMessage {
        let raw = try receiveRaw(timeoutMs: timeoutMs)
        var message = try Self.parse(raw)
        while true {
            let matches: Bool
            switch recvType {
            case .initResponse:
                matches = message.subtype == 0xD0
            case .cookieResponse:
                matches = message.subtype == 0xA0
            case .ctrlMessage:
                matches = (message.subtype & 0x0F) == 0x2 || (message.subtype & 0x0F) == 0x6
            case .finish:
                matches = message.subtype == 0xC0
            default:
                matches = message.type == recvType.rawValue
            }
            if matches { break }
            if let sub = message.submessage {
                message = sub
                continue
            }
            throw PSRUDPError.unexpectedMessage(expected: recvType.rawValue, actual: message.subtype)
        }
        guard message.data.count >= minimumData else { throw PSRUDPError.tooSmall }
        return message
    }

    private func sendReceive(data: Data, remoteCounter: UInt16, sendType: PacketType, recvType: PacketType, minimumData: Int, tries: Int = 3) throws -> PSRUDPMessage {
        var lastError: Error = PSRUDPError.timeout
        for _ in 0..<tries {
            do {
                switch sendType {
                case .initRequest:
                    try sendInitMessage()
                case .cookieRequest:
                    try sendCookieMessage(data)
                case .sessionMessage:
                    try sendSessionMessage(data, remoteCounter: remoteCounter)
                case .ack:
                    try sendAckMessage(remoteCounter: remoteCounter)
                default:
                    throw PSRUDPError.invalidPacket
                }
                do {
                    return try receiveMatching(recvType, minimumData: minimumData, timeoutMs: 1000)
                } catch PSRUDPError.timeout {
                    lastError = PSRUDPError.timeout
                    continue
                } catch PSRUDPError.unexpectedMessage {
                    lastError = PSRUDPError.timeout
                    continue
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - High level exchange

    /// Performs INIT, COOKIE and the HTTP registration exchange over SESSION/CTRL
    /// messages. Returns the complete HTTP response (headers + body).
    func exchangeHTTP(_ requestData: Data, timeoutPerAttemptMs: Int32 = 1000) throws -> Data {
        let initResponse = try sendReceive(
            data: Data(), remoteCounter: 0,
            sendType: .initRequest, recvType: .initResponse,
            minimumData: 8
        )
        let cookiePayload = initResponse.data.dropFirst(8)
        let cookieResponse = try sendReceive(
            data: Data(cookiePayload), remoteCounter: 0,
            sendType: .cookieRequest, recvType: .cookieResponse,
            minimumData: 2
        )
        var remoteCounter = cookieResponse.remoteCounter
        let response = try sendReceive(
            data: requestData, remoteCounter: remoteCounter,
            sendType: .sessionMessage, recvType: .ctrlMessage,
            minimumData: 2
        )
        remoteCounter = response.remoteCounter
        let body = response.payload

        // Best-effort FINISH handshake; registration data is already complete.
        _ = try? sendReceive(
            data: Data(), remoteCounter: remoteCounter,
            sendType: .ack, recvType: .finish,
            minimumData: 0, tries: 2
        )
        return body
    }
}

private extension Data {
    mutating func appendBE(_ value: UInt16) {
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }

    mutating func appendBE(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }
}
