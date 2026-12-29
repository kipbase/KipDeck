import Darwin
import Foundation

enum PSSocketError: Error, LocalizedError, Sendable {
    case system(String)
    case timeout
    case cancelled
    case unresolvedHost(String)
    case connectionClosed
    case responseTooLarge

    var errorDescription: String? {
        switch self {
        case .system(let message): return message
        case .timeout: return "The network operation timed out."
        case .cancelled: return "The network operation was cancelled."
        case .unresolvedHost(let host): return "Could not resolve host \(host)."
        case .connectionClosed: return "The remote end closed the connection."
        case .responseTooLarge: return "The response exceeded the allowed size."
        }
    }
}

struct PSSocketAddress {
    var storage: sockaddr_storage
    var length: socklen_t

    var family: sa_family_t {
        storage.ss_family
    }

    var port: UInt16 {
        get {
            switch family {
            case sa_family_t(AF_INET):
                return ipv4.sin_port.byteSwapped
            case sa_family_t(AF_INET6):
                return ipv6.sin6_port.byteSwapped
            default:
                return 0
            }
        }
        set {
            switch family {
            case sa_family_t(AF_INET):
                var address = ipv4
                address.sin_port = newValue.bigEndian
                ipv4 = address
            case sa_family_t(AF_INET6):
                var address = ipv6
                address.sin6_port = newValue.bigEndian
                ipv6 = address
            default:
                break
            }
        }
    }

    var ipv4: sockaddr_in {
        get {
            var value = sockaddr_in()
            withUnsafeMutableBytes(of: &value) { destination in
                withUnsafeBytes(of: storage) { source in
                    memcpy(destination.baseAddress, source.baseAddress, min(source.count, destination.count))
                }
            }
            return value
        }
        set {
            var storage = sockaddr_storage()
            withUnsafeMutableBytes(of: &storage) { destination in
                withUnsafeBytes(of: newValue) { source in
                    memcpy(destination.baseAddress, source.baseAddress, min(source.count, destination.count))
                }
            }
            self.storage = storage
        }
    }

    var ipv6: sockaddr_in6 {
        get {
            var value = sockaddr_in6()
            withUnsafeMutableBytes(of: &value) { destination in
                withUnsafeBytes(of: storage) { source in
                    memcpy(destination.baseAddress, source.baseAddress, min(source.count, destination.count))
                }
            }
            return value
        }
        set {
            var storage = sockaddr_storage()
            withUnsafeMutableBytes(of: &storage) { destination in
                withUnsafeBytes(of: newValue) { source in
                    memcpy(destination.baseAddress, source.baseAddress, min(source.count, destination.count))
                }
            }
            self.storage = storage
        }
    }

    var host: String {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = withUnsafePointer(to: storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getnameinfo(
                    sockaddrPointer,
                    length,
                    &buffer,
                    socklen_t(buffer.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
            }
        }
        guard result == 0 else { return "" }
        return String(cString: buffer)
    }
}

enum PSSocket {
    static func errorString() -> String {
        String(cString: strerror(errno))
    }

    static func resolve(host: String, port: UInt16, sockType: Int32) throws -> [PSSocketAddress] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = sockType
        hints.ai_protocol = sockType == SOCK_DGRAM ? IPPROTO_UDP : IPPROTO_TCP
        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &result)
        guard status == 0, let first = result else {
            throw PSSocketError.unresolvedHost(host)
        }
        defer { freeaddrinfo(first) }

        var addresses: [PSSocketAddress] = []
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let info = current {
            if let sockaddr = info.pointee.ai_addr, info.pointee.ai_addrlen <= MemoryLayout<sockaddr_storage>.size {
                let family = info.pointee.ai_family
                if family == AF_INET || family == AF_INET6 {
                    var storage = sockaddr_storage()
                    memcpy(&storage, sockaddr, Int(info.pointee.ai_addrlen))
                    addresses.append(PSSocketAddress(storage: storage, length: info.pointee.ai_addrlen))
                }
            }
            current = info.pointee.ai_next
        }
        // Prefer IPv4 on typical home LANs; keep IPv6 as fallback.
        addresses.sort { lhs, rhs in
            (lhs.family == sa_family_t(AF_INET)) && (rhs.family != sa_family_t(AF_INET))
        }
        guard !addresses.isEmpty else { throw PSSocketError.unresolvedHost(host) }
        return addresses
    }

    static func makeAddress(ipv4: in_addr, port: UInt16) -> PSSocketAddress {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = ipv4
        var storage = sockaddr_storage()
        withUnsafeBytes(of: address) { bytes in
            memcpy(&storage, bytes.baseAddress, bytes.count)
        }
        return PSSocketAddress(storage: storage, length: socklen_t(MemoryLayout<sockaddr_in>.size))
    }

    static func makeBroadcastAddress(port: UInt16) -> PSSocketAddress {
        makeAddress(ipv4: in_addr(s_addr: INADDR_BROADCAST), port: port)
    }

    static func setNonBlocking(_ fd: Int32, _ enabled: Bool) throws {
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0 else { throw PSSocketError.system(errorString()) }
        let updated = enabled ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK)
        guard fcntl(fd, F_SETFL, updated) == 0 else { throw PSSocketError.system(errorString()) }
    }

    static func wait(_ fd: Int32, events: Int16, timeoutMilliseconds: Int) throws {
        var entry = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let result = poll(&entry, 1, Int32(timeoutMilliseconds))
            if result > 0 {
                if entry.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 && entry.revents & events == 0 {
                    throw PSSocketError.connectionClosed
                }
                return
            }
            if result == 0 { throw PSSocketError.timeout }
            if errno == EINTR { continue }
            throw PSSocketError.system(errorString())
        }
    }

    static func connectTCP(address: PSSocketAddress, timeoutMilliseconds: Int) throws -> Int32 {
        let fd = socket(Int32(address.family), SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw PSSocketError.system(errorString()) }
        do {
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            try setNonBlocking(fd, true)

            let connectResult = withUnsafePointer(to: address.storage) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    Darwin.connect(fd, sockaddrPointer, address.length)
                }
            }
            if connectResult != 0 {
                guard errno == EINPROGRESS else { throw PSSocketError.system(errorString()) }
                try wait(fd, events: Int16(POLLOUT), timeoutMilliseconds: timeoutMilliseconds)
                var socketError: Int32 = 0
                var socketErrorLength = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &socketErrorLength) == 0 else {
                    throw PSSocketError.system(errorString())
                }
                guard socketError == 0 else {
                    throw PSSocketError.system(String(cString: strerror(socketError)))
                }
            }
            return fd
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    static func sendAll(_ fd: Int32, data: Data, timeoutMilliseconds: Int) throws {
        guard !data.isEmpty else { return }
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let sent = Darwin.send(fd, base + offset, data.count - offset, 0)
                if sent > 0 {
                    offset += sent
                    continue
                }
                if sent < 0 && errno == EINTR { continue }
                if sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    try wait(fd, events: Int16(POLLOUT), timeoutMilliseconds: timeoutMilliseconds)
                    continue
                }
                throw PSSocketError.system(errorString())
            }
        }
    }

    /// Reads until `delimiter` is found, returning the bytes through the delimiter and any bytes after it.
    static func receive(until delimiter: Data, fd: Int32, maxBytes: Int, timeoutMilliseconds: Int) throws -> (matched: Data, remainder: Data) {
        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while true {
            if let range = collected.range(of: delimiter) {
                let end = range.upperBound
                return (Data(collected[..<end]), Data(collected[end...]))
            }
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { throw PSSocketError.timeout }
            try wait(fd, events: Int16(POLLIN), timeoutMilliseconds: remaining)
            let received = chunk.withUnsafeMutableBytes { buffer in
                Darwin.recv(fd, buffer.baseAddress, buffer.count, 0)
            }
            if received > 0 {
                collected.append(chunk, count: received)
                if collected.count > maxBytes { throw PSSocketError.responseTooLarge }
                continue
            }
            if received == 0 { throw PSSocketError.connectionClosed }
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { continue }
            throw PSSocketError.system(errorString())
        }
    }

    static func receive(exactly count: Int, initial: Data = Data(), fd: Int32, timeoutMilliseconds: Int) throws -> Data {
        var collected = initial
        if collected.count >= count { return Data(collected.prefix(count)) }
        var chunk = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while collected.count < count {
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { throw PSSocketError.timeout }
            try wait(fd, events: Int16(POLLIN), timeoutMilliseconds: remaining)
            let wanted = min(chunk.count, count - collected.count)
            let received = chunk.withUnsafeMutableBytes { buffer in
                Darwin.recv(fd, buffer.baseAddress, wanted, 0)
            }
            if received > 0 {
                collected.append(chunk, count: received)
                continue
            }
            if received == 0 { throw PSSocketError.connectionClosed }
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { continue }
            throw PSSocketError.system(errorString())
        }
        return Data(collected.prefix(count))
    }

    static func receiveDatagram(fd: Int32, maxBytes: Int, timeoutMilliseconds: Int) throws -> (data: Data, sender: PSSocketAddress) {
        var chunk = [UInt8](repeating: 0, count: maxBytes)
        var senderStorage = sockaddr_storage()
        var senderLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let received = chunk.withUnsafeMutableBytes { buffer in
            withUnsafeMutablePointer(to: &senderStorage) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    Darwin.recvfrom(fd, buffer.baseAddress, buffer.count, 0, sockaddrPointer, &senderLength)
                }
            }
        }
        if received >= 0 {
            return (Data(chunk.prefix(received)), PSSocketAddress(storage: senderStorage, length: senderLength))
        }
        if errno == EAGAIN || errno == EWOULDBLOCK {
            try wait(fd, events: Int16(POLLIN), timeoutMilliseconds: timeoutMilliseconds)
            let retry = chunk.withUnsafeMutableBytes { buffer in
                withUnsafeMutablePointer(to: &senderStorage) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        Darwin.recvfrom(fd, buffer.baseAddress, buffer.count, 0, sockaddrPointer, &senderLength)
                    }
                }
            }
            if retry >= 0 {
                return (Data(chunk.prefix(retry)), PSSocketAddress(storage: senderStorage, length: senderLength))
            }
        }
        throw PSSocketError.system(errorString())
    }

    static func interfaceBroadcasts() -> [PSSocketAddress] {
        var addresses: [PSSocketAddress] = []
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return [] }
        defer { freeifaddrs(first) }
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let interface = current {
            defer { current = interface.pointee.ifa_next }
            guard let addr = interface.pointee.ifa_addr,
                  addr.pointee.sa_family == sa_family_t(AF_INET),
                  interface.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  interface.pointee.ifa_flags & UInt32(IFF_BROADCAST) != 0,
                  let broadcast = interface.pointee.ifa_dstaddr else {
                continue
            }
            var storage = sockaddr_storage()
            memcpy(&storage, broadcast, Int(MemoryLayout<sockaddr_in>.size))
            addresses.append(PSSocketAddress(storage: storage, length: socklen_t(MemoryLayout<sockaddr_in>.size)))
        }
        return addresses
    }
}