import Darwin
import Foundation

/// Performs PlayStation 5 local-network Remote Play registration (PIN pairing).
///
/// The flow mirrors the console's own protocol:
/// 1. Send `SRC3` over UDP to port 9295 and wait for `RES3` from the console.
/// 2. Open a TCP connection to the responding console and send the encrypted
///    registration payload.
/// 3. Decrypt the response and return the long-lived host credentials.
public struct PSLocalRegistrationService: PSRegistrationServicing, Sendable {
    public let timeout: Duration
    /// Registration always uses UDP/TCP port 9295 in production; exposed for tests.
    public let port: UInt16

    public init(timeout: Duration = .seconds(5), port: UInt16 = 9295) {
        self.timeout = timeout
        self.port = port
    }

    public func register(_ request: PSRegistrationRequest) async throws -> PSRegisteredHost {
        guard request.model == .playStation5 else {
            throw PSRegistrationError.unsupportedModel(request.model)
        }
        let trimmedPIN = request.pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPIN.count == 8, trimmedPIN.allSatisfy(\.isNumber), let pin = UInt32(trimmedPIN) else {
            throw PSRegistrationError.invalidPIN
        }

        let consolePin: UInt32
        if let rawConsolePIN = request.consolePin?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawConsolePIN.isEmpty {
            guard rawConsolePIN.count == 4,
                  rawConsolePIN.allSatisfy(\.isNumber),
                  let parsed = UInt32(rawConsolePIN) else {
                throw PSRegistrationError.invalidConsolePIN
            }
            consolePin = parsed
        } else {
            consolePin = 0
        }

        let timeoutSeconds = Self.seconds(from: timeout)
        let port = self.port

        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try Self.performRegistration(
                request: request,
                pin: pin,
                consolePin: consolePin,
                timeoutSeconds: timeoutSeconds,
                port: port
            )
        }.value
    }

    private static func performRegistration(
        request: PSRegistrationRequest,
        pin: UInt32,
        consolePin: UInt32,
        timeoutSeconds: Double,
        port: UInt16
    ) throws -> PSRegisteredHost {
        let timeoutMilliseconds = max(500, Int(timeoutSeconds * 1000))

        do {
            let consoleAddress = try searchForConsole(
                host: request.host,
                port: port,
                timeoutSeconds: timeoutSeconds
            )

            // PS4 consoles need a short delay before accepting the TCP request.
            Thread.sleep(forTimeInterval: 0.1)
            try Task.checkCancellation()

            let payloadResult = try PSRegistrationProtocol.makePayload(
                accountID: request.psnAccountID,
                pin: pin
            )
            let header = PSRegistrationProtocol.requestHeader(
                hostHeader: "10.0.2.15",
                payloadLength: payloadResult.payload.count
            )

            let socket = try PSSocket.connectTCP(
                address: consoleAddress,
                timeoutMilliseconds: timeoutMilliseconds
            )
            defer { Darwin.close(socket) }

            var requestData = header
            requestData.append(payloadResult.payload)
            try PSSocket.sendAll(socket, data: requestData, timeoutMilliseconds: timeoutMilliseconds)

            let (headerData, remainder) = try PSSocket.receive(
                until: Data("\r\n\r\n".utf8),
                fd: socket,
                maxBytes: 16 * 1024,
                timeoutMilliseconds: timeoutMilliseconds
            )
            guard let parsedHeader = PSRegistrationProtocol.parseHTTPResponseHead(headerData) else {
                throw PSRegistrationError.invalidResponse("The console returned an invalid HTTP header.")
            }
            if parsedHeader.statusCode != 200 {
                let reason = parsedHeader.headers["rp-application-reason"].map(PSRegistrationProtocol.describeReason)
                throw PSRegistrationError.serverRejected(code: parsedHeader.statusCode, reason: reason)
            }
            guard let lengthValue = parsedHeader.headers["content-length"],
                  let contentLength = Int(lengthValue),
                  contentLength > 0,
                  contentLength <= 1024 * 1024 else {
                throw PSRegistrationError.invalidResponse("The console response is missing Content-Length.")
            }

            let body = try PSSocket.receive(
                exactly: contentLength,
                initial: remainder,
                fd: socket,
                timeoutMilliseconds: timeoutMilliseconds
            )
            return try PSRegistrationProtocol.parseResponse(
                statusCode: parsedHeader.statusCode,
                headers: parsedHeader.headers,
                body: body,
                crypt: payloadResult.crypt,
                consolePin: consolePin
            )
        } catch let error as PSRegistrationError {
            throw error
        } catch let error as PSSocketError {
            switch error {
            case .timeout:
                throw PSRegistrationError.timedOut
            case .unresolvedHost(let host):
                throw PSRegistrationError.searchFailed("Could not resolve host \(host).")
            case .cancelled:
                throw PSRegistrationError.cancelled
            default:
                throw PSRegistrationError.connectionFailed(error.localizedDescription)
            }
        } catch is CancellationError {
            throw PSRegistrationError.cancelled
        } catch {
            throw PSRegistrationError.connectionFailed(error.localizedDescription)
        }
    }

    /// Sends `SRC3` and waits for a `RES3` response. Works for both a specific
    /// console IP (manual entry / routed LAN) and a broadcast address.
    private static func searchForConsole(
        host: String,
        port: UInt16,
        timeoutSeconds: Double
    ) throws -> PSSocketAddress {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            throw PSRegistrationError.searchFailed("The console IP address is empty.")
        }

        let addresses = try PSSocket.resolve(host: trimmedHost, port: port, sockType: SOCK_DGRAM)
        guard let target = addresses.first(where: { $0.family == sa_family_t(AF_INET) }) else {
            throw PSRegistrationError.searchFailed("An IPv4 address is required for local registration.")
        }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw PSSocketError.system(PSSocket.errorString())
        }
        defer { Darwin.close(fd) }

        var broadcast: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw PSSocketError.system(PSSocket.errorString())
        }
        try PSSocket.setNonBlocking(fd, true)

        let packet = [UInt8](PSDiscoveryProtocol.registrationSearchPacket(model: .playStation5))
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var nextSend = Date.distantPast
        var buffer = [UInt8](repeating: 0, count: 512)

        while Date() < deadline {
            try Task.checkCancellation()
            let now = Date()
            if now >= nextSend {
                _ = withUnsafePointer(to: target.storage) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        Darwin.sendto(fd, packet, packet.count, 0, sockaddrPointer, target.length)
                    }
                }
                nextSend = now.addingTimeInterval(0.5)
            }

            var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollResult = poll(&entry, 1, 100)
            if pollResult < 0 {
                if errno == EINTR { continue }
                throw PSSocketError.system(PSSocket.errorString())
            }
            guard pollResult > 0, entry.revents & Int16(POLLIN) != 0 else { continue }

            var senderStorage = sockaddr_storage()
            var senderLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let received = buffer.withUnsafeMutableBytes { bytes in
                withUnsafeMutablePointer(to: &senderStorage) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        Darwin.recvfrom(fd, bytes.baseAddress, bytes.count, 0, sockaddrPointer, &senderLength)
                    }
                }
            }
            guard received >= 4 else { continue }
            let prefix = Data(buffer.prefix(4))
            let expectedPrefix = Data(
                PSDiscoveryProtocol.registrationSearchResponsePrefix(model: .playStation5).utf8
            )
            guard prefix == expectedPrefix else {
                continue
            }
            return PSSocketAddress(storage: senderStorage, length: senderLength)
        }

        throw PSRegistrationError.searchFailed("No registration response from the console.")
    }

    private static func seconds(from duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}