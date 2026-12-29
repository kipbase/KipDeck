import Darwin
import Foundation

/// LAN discovery for PlayStation consoles using the standard UDP `SRCH` broadcast.
public struct PSLocalDiscoveryClient: PSConsoleDiscovering, Sendable {
    public let timeout: Duration
    public let models: [PSConsoleModel]

    /// - Parameters:
    ///   - timeout: Default discovery window when callers do not provide one.
    ///   - models: Console families to probe. Defaults to PS5 only.
    public init(
        timeout: Duration = .seconds(3),
        models: [PSConsoleModel] = [.playStation5]
    ) {
        self.timeout = timeout
        self.models = models
    }

    public func discover(timeout: Duration) async throws -> [PSDiscoveredConsole] {
        let requestedModels = models
        let searchTimeout = timeout > .zero ? timeout : self.timeout
        return try await Task.detached(priority: .userInitiated) {
            try Self.performDiscovery(timeout: searchTimeout, models: requestedModels)
        }.value
    }

    private static func performDiscovery(timeout: Duration, models: [PSConsoleModel]) throws -> [PSDiscoveredConsole] {
        guard !models.isEmpty else { return [] }

        let components = timeout.components
        let timeoutSeconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
        guard timeoutSeconds > 0 else { return [] }
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw PSStreamError.connectionFailed("Unable to create discovery socket: \(PSSocket.errorString())")
        }
        defer { Darwin.close(fd) }

        do {
            var broadcast: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                throw PSSocketError.system("Failed to enable UDP broadcast: \(PSSocket.errorString())")
            }

            // The console expects the client to listen on 9303...9319, with an ephemeral fallback.
            var bound = false
            for port in UInt16(9303)...UInt16(9319) {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                address.sin_addr = in_addr(s_addr: INADDR_ANY)
                let result = withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if result == 0 {
                    bound = true
                    break
                }
            }
            if !bound {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = 0
                address.sin_addr = in_addr(s_addr: INADDR_ANY)
                let result = withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                guard result == 0 else {
                    throw PSSocketError.system("Failed to bind discovery socket: \(PSSocket.errorString())")
                }
            }
            try PSSocket.setNonBlocking(fd, true)

            var destinations: [PSSocketAddress] = []
            var seenDestinations = Set<String>()
            func addDestination(_ address: PSSocketAddress) {
                let key = "\(address.host):\(address.port)"
                guard !seenDestinations.contains(key) else { return }
                seenDestinations.insert(key)
                destinations.append(address)
            }

            for model in models {
                let port: UInt16 = model == .playStation5
                    ? PSDiscoveryProtocol.ps5Port
                    : PSDiscoveryProtocol.ps4Port
                addDestination(PSSocket.makeBroadcastAddress(port: port))
                for broadcastAddress in PSSocket.interfaceBroadcasts() {
                    var directed = broadcastAddress
                    directed.port = port
                    addDestination(directed)
                }
            }

            var results: [PSDiscoveredConsole] = []
            var seenConsoles = Set<String>()
            var nextSend = Date.distantPast
            while Date() < deadline {
                try Task.checkCancellation()
                let now = Date()
                if now >= nextSend {
                    for model in models {
                        let packet = PSDiscoveryProtocol.packet(model: model, command: .search)
                        for destination in destinations where destination.port == (model == .playStation5 ? PSDiscoveryProtocol.ps5Port : PSDiscoveryProtocol.ps4Port) {
                            _ = withUnsafePointer(to: destination.storage) { pointer in
                                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                                    Darwin.sendto(fd, [UInt8](packet), packet.count, 0, sockaddrPointer, destination.length)
                                }
                            }
                        }
                    }
                    nextSend = now.addingTimeInterval(0.5)
                }

                let pollTimeout = max(1, min(250, Int(deadline.timeIntervalSinceNow * 1000)))
                var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let pollResult = poll(&entry, 1, Int32(pollTimeout))
                if pollResult < 0 {
                    if errno == EINTR { continue }
                    throw PSSocketError.system("Discovery poll failed: \(PSSocket.errorString())")
                }
                guard pollResult > 0, entry.revents & Int16(POLLIN) != 0 else { continue }

                while true {
                    var buffer = [UInt8](repeating: 0, count: 512)
                    var storage = sockaddr_storage()
                    var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
                    let received = buffer.withUnsafeMutableBytes { bytes in
                        withUnsafeMutablePointer(to: &storage) { pointer in
                            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                                Darwin.recvfrom(fd, bytes.baseAddress, bytes.count, 0, sockaddrPointer, &length)
                            }
                        }
                    }
                    if received < 0 {
                        if errno == EINTR { continue }
                        if errno == EAGAIN || errno == EWOULDBLOCK { break }
                        throw PSSocketError.system("Discovery receive failed: \(PSSocket.errorString())")
                    }
                    guard received > 0 else { break }
                    let sender = PSSocketAddress(storage: storage, length: length)
                    let responseData = Data(buffer.prefix(received))
                    guard let response = PSDiscoveryResponse.parse(data: responseData, remoteAddress: sender.host) else {
                        continue
                    }
                    let console = response.discoveredConsole()
                    guard models.contains(console.model) else { continue }
                    let key = "\(console.model.rawValue)|\(console.hostAddress)"
                    guard !seenConsoles.contains(key) else { continue }
                    seenConsoles.insert(key)
                    results.append(console)
                }
            }

            return results.sorted { lhs, rhs in
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.hostAddress < rhs.hostAddress
            }
        } catch let error as PSSocketError {
            if case .cancelled = error { throw CancellationError() }
            throw PSStreamError.connectionFailed(error.localizedDescription)
        }
    }
}