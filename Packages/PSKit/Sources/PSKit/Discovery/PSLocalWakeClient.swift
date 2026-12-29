import Darwin
import Foundation

public enum PSWakeError: Error, LocalizedError, Sendable, Equatable {
    case missingHostAddress
    case missingRegistration
    case invalidRegistrationKey
    case sendFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingHostAddress:
            return "The console has no saved IP address."
        case .missingRegistration:
            return "The console is not paired for Remote Play."
        case .invalidRegistrationKey:
            return "The saved registration key cannot be used for wake-up."
        case .sendFailed(let reason):
            return "Could not send the wake-up packet: \(reason)"
        }
    }
}

/// Sends the PlayStation network wake-up ("WAKEUP") UDP packet to a paired console.
///
/// The credential is derived from the PS5-RegistKey returned during pairing:
/// the stored bytes are trimmed at the first NUL, read as ASCII hexadecimal
/// digits, and converted to an unsigned decimal number for `user-credential`.
public struct PSLocalWakeClient: Sendable {
    public let attempts: Int
    public let interval: Duration
    private let portOverride: UInt16?

    public init(
        attempts: Int = 3,
        interval: Duration = .milliseconds(180),
        port: UInt16? = nil
    ) {
        self.attempts = attempts
        self.interval = interval
        self.portOverride = port
    }

    public func wake(console: PSConsole) async throws {
        guard let rawHost = console.hostAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty else {
            throw PSWakeError.missingHostAddress
        }
        guard let registered = console.registeredHost else {
            throw PSWakeError.missingRegistration
        }

        let credential = try Self.wakeCredential(from: registered.registrationKey)
        let isPS5 = console.model == .playStation5
        let packet = PSDiscoveryProtocol.packet(
            model: isPS5 ? .playStation5 : .playStation4,
            command: .wakeup(userCredential: credential)
        )
        let port = portOverride ?? (isPS5 ? PSDiscoveryProtocol.ps5Port : PSDiscoveryProtocol.ps4Port)
        let attempts = max(1, attempts)
        let interval = self.interval

        try await Task.detached(priority: .userInitiated) {
            try await Self.send(
                packet: packet,
                host: rawHost,
                port: port,
                attempts: attempts,
                interval: interval
            )
        }.value
    }

    static func wakeCredential(from registrationKey: Data) throws -> UInt64 {
        let trimmed = registrationKey.prefix { $0 != 0 }
        guard let text = String(data: Data(trimmed), encoding: .utf8),
              !text.isEmpty,
              text.allSatisfy(\.isHexDigit),
              let credential = UInt64(text, radix: 16) else {
            throw PSWakeError.invalidRegistrationKey
        }
        return credential
    }

    private static func send(
        packet: Data,
        host: String,
        port: UInt16,
        attempts: Int,
        interval: Duration
    ) async throws {
        let addresses = try PSSocket.resolve(host: host, port: port, sockType: SOCK_DGRAM)
        guard let target = addresses.first(where: { $0.family == sa_family_t(AF_INET) }) ?? addresses.first else {
            throw PSWakeError.sendFailed(PSSocketError.unresolvedHost(host).localizedDescription)
        }

        let fd = socket(Int32(target.family), SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw PSWakeError.sendFailed(PSSocket.errorString())
        }
        defer { Darwin.close(fd) }

        var broadcast: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))

        // Match the discovery socket's local port range so the console accepts the packet.
        var bound = false
        for localPort in UInt16(9303)...UInt16(9319) {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = localPort.bigEndian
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
                throw PSWakeError.sendFailed(PSSocket.errorString())
            }
        }

        for attempt in 0..<attempts {
            try Task.checkCancellation()
            let sent = withUnsafePointer(to: target.storage) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    packet.withUnsafeBytes { bytes in
                        Darwin.sendto(fd, bytes.baseAddress, packet.count, 0, sockaddrPointer, target.length)
                    }
                }
            }
            guard sent == packet.count else {
                throw PSWakeError.sendFailed(PSSocket.errorString())
            }
            if attempt + 1 < attempts {
                try await Task.sleep(for: interval)
            }
        }
    }
}