import Foundation
#if canImport(Darwin)
import Darwin
#endif

struct PSStunServer: Sendable, Hashable {
    let host: String
    let port: UInt16

    static let builtIn: [PSStunServer] = [
        PSStunServer(host: "stun.moonlight-stream.org", port: 3478),
        PSStunServer(host: "stun.l.google.com", port: 19302),
        PSStunServer(host: "stun.l.google.com", port: 19305),
        PSStunServer(host: "stun1.l.google.com", port: 19302),
        PSStunServer(host: "stun1.l.google.com", port: 19305),
        PSStunServer(host: "stun2.l.google.com", port: 19302),
        PSStunServer(host: "stun2.l.google.com", port: 19305),
        PSStunServer(host: "stun3.l.google.com", port: 19302),
        PSStunServer(host: "stun3.l.google.com", port: 19305),
        PSStunServer(host: "stun4.l.google.com", port: 19302),
        PSStunServer(host: "stun4.l.google.com", port: 19305)
    ]
}

struct PSStunMapping: Sendable, Equatable {
    let address: String
    let port: UInt16
}

/// Pure Swift STUN Binding client used for PSN hole punching.
enum PSStunClient {
    private static let magicCookie: UInt32 = 0x2112A442

    static func query(server: PSStunServer, socket: Int32, timeoutMs: Int32 = 2500) throws -> PSStunMapping {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_family = AF_INET
        var resolved: UnsafeMutablePointer<addrinfo>?
        let portString = String(server.port)
        guard getaddrinfo(server.host, portString, &hints, &resolved) == 0, let first = resolved else {
            throw PSRUDPError.network("无法解析 STUN 服务器 \(server.host)")
        }
        defer { freeaddrinfo(resolved) }

        var request = Data(count: 20)
        request[0] = 0x00; request[1] = 0x01 // Binding Request
        request[4] = 0x21; request[5] = 0x12; request[6] = 0xA4; request[7] = 0x42
        let transaction = Data((0..<12).map { _ in UInt8.random(in: 0...255) })
        request.replaceSubrange(8..<20, with: transaction)

        let sent: Int = request.withUnsafeBytes { raw in
            Darwin.sendto(socket, raw.baseAddress, request.count, 0, first.pointee.ai_addr, first.pointee.ai_addrlen)
        }
        guard sent == request.count else {
            throw PSRUDPError.network(String(cString: strerror(errno)))
        }

        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, timeoutMs)) * 1_000_000
        var buffer = [UInt8](repeating: 0, count: 512)
        while DispatchTime.now().uptimeNanoseconds < deadline {
            var pfd = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            let waitMs = Int32(min(250, max(1, (deadline - DispatchTime.now().uptimeNanoseconds) / 1_000_000)))
            let ready = poll(&pfd, 1, waitMs)
            if ready < 0 {
                if errno == EINTR { continue }
                throw PSRUDPError.network(String(cString: strerror(errno)))
            }
            if ready == 0 { continue }
            let received = Darwin.recvfrom(socket, &buffer, buffer.count, 0, nil, nil)
            guard received >= 20 else { continue }
            if buffer[0] == 0x01, buffer[1] == 0x01,
               buffer[4] == 0x21, buffer[5] == 0x12, buffer[6] == 0xA4, buffer[7] == 0x42,
               Data(buffer[8..<20]) == transaction,
               let mapping = parseMapping(buffer: buffer, count: received, transaction: transaction) {
                return mapping
            }
        }
        throw PSRUDPError.timeout
    }

    static func parseMapping(buffer: [UInt8], count: Int, transaction: Data) -> PSStunMapping? {
        var position = 20
        while position + 4 <= count {
            let type = UInt16(buffer[position]) << 8 | UInt16(buffer[position + 1])
            let length = Int(UInt16(buffer[position + 2]) << 8 | UInt16(buffer[position + 3]))
            let valueStart = position + 4
            guard valueStart + length <= count else { return nil }
            if (type == 0x0001 || type == 0x0020), length >= 8, buffer[valueStart + 1] == 0x01 {
                let xored = type == 0x0020
                var port = UInt16(buffer[valueStart + 2]) << 8 | UInt16(buffer[valueStart + 3])
                var address = (UInt32(buffer[valueStart + 4]) << 24) | (UInt32(buffer[valueStart + 5]) << 16)
                    | (UInt32(buffer[valueStart + 6]) << 8) | UInt32(buffer[valueStart + 7])
                if xored {
                    port ^= UInt16((magicCookie >> 16) & 0xFFFF)
                    address ^= magicCookie
                }
                var addr = in_addr(s_addr: address.bigEndian)
                var output = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &addr, &output, socklen_t(INET_ADDRSTRLEN))
                return PSStunMapping(address: String(cString: output), port: port)
            }
            position = valueStart + ((length + 3) & ~3)
        }
        return nil
    }

    /// Runs several STUN queries on the same UDP socket to estimate the NAT
    /// port allocation increment. Mirrors Chiaki-ng's allocation test in a
    /// simplified form: the returned port is the predicted next mapping.
    static func discover(socket: Int32, servers: [PSStunServer] = PSStunServer.builtIn) -> (mapping: PSStunMapping, increment: Int32)? {
        var responses: [PSStunMapping] = []
        let deadline = Date().addingTimeInterval(6)
        for server in servers.prefix(8) where responses.count < 4 && Date() < deadline {
            if let mapping = try? query(server: server, socket: socket, timeoutMs: 1500) {
                responses.append(mapping)
            }
        }
        guard let first = responses.first else { return nil }
        if responses.count == 1 {
            return (first, 0)
        }
        let same = responses.filter { $0.address == first.address }
        guard same.count >= 2 else {
            return (responses.last!, 0)
        }
        var increment: Int32 = 0
        if same.count >= 2 {
            let delta = Int32(same[1].port) - Int32(same[0].port)
            if same.count >= 3 {
                let delta2 = Int32(same[2].port) - Int32(same[1].port)
                increment = delta2 == delta ? delta : (delta != 0 ? delta : delta2)
            } else {
                increment = delta
            }
        }
        let last = same.last!
        let predicted: Int32
        if same.count == 1 {
            predicted = Int32(last.port) + increment
        } else if same.count == responses.count {
            predicted = Int32(last.port) + increment
        } else {
            predicted = Int32(last.port) + increment
        }
        let wrapped = ((predicted - 1024) % 64511 + 64511) % 64511 + 1024
        return (PSStunMapping(address: last.address, port: UInt16(wrapped)), increment)
    }
}

enum PSNetworkAddress {
    /// Returns the first active non-loopback IPv4 address (Wi-Fi/Ethernet).
    static func localIPv4() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let start = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        var fallback: String?
        var current: UnsafeMutablePointer<ifaddrs>? = start
        while let ptr = current {
            defer { current = ptr.pointee.ifa_next }
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let sin = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self)
            var mutable = sin.pointee.sin_addr
            inet_ntop(AF_INET, &mutable, &host, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: host)
            if !ip.hasPrefix("169.254."), ip != "0.0.0.0" {
                let name = String(cString: ptr.pointee.ifa_name)
                if name == "en0" || name == "en1" { return ip }
                if fallback == nil { fallback = ip }
            }
        }
        return fallback
    }

    static func localUDPPort(socket: Int32) -> UInt16? {
        var addr = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(socket, sa, &length)
            }
        }
        guard result == 0 else { return nil }
        return UInt16(bigEndian: addr.sin_port)
    }
}
