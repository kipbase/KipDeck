import Foundation

/// PSN (hole-punching) registration, which pairs a PS5 without requiring the
/// console PIN or being on the same local network.
public protocol PSRemoteRegistrationServicing: Sendable {
    func register(account: PSNAccount, device: PSNRemoteDevice, consolePin: UInt32) async throws -> PSRegisteredHost
}

public struct PSRemoteRegistrationService: PSRemoteRegistrationServicing {
    public init() {}

    public func register(account: PSNAccount, device: PSNRemoteDevice, consolePin: UInt32 = 0) async throws -> PSRegisteredHost {
        try await Task.detached(priority: .userInitiated) {
            try await Self.perform(account: account, device: device, consolePin: consolePin)
        }.value
    }

    private static func perform(account: PSNAccount, device: PSNRemoteDevice, consolePin: UInt32) async throws -> PSRegisteredHost {
        guard let deviceID = account.deviceUniqueID, deviceID.count == 64 else {
            throw PSHolePunchError.invalidAccount
        }
        let session: PSHolePunchSession
        do {
            session = try PSHolePunchSession(
                accessToken: account.tokens.accessToken,
                accountID: account.id,
                consoleDUID: device.duid
            )
        } catch {
            throw error
        }
        defer { session.close() }
        let connection = try await session.connect()
        let rudp = PSRUDPClient(fd: connection.fd)
        defer { rudp.close() }

        let ambassador = PSRegistrationProtocol.randomAmbassador()
        let payloadResult = try PSRegistrationProtocol.makePSNPayload(
            accountID: connection.accountID,
            customData1: connection.customData1,
            data1: connection.data1,
            data2: connection.data2,
            ambassador: ambassador
        )
        let header = PSRegistrationProtocol.requestHeader(
            hostHeader: connection.localIP,
            payloadLength: payloadResult.payload.count
        )
        var requestData = header
        requestData.append(payloadResult.payload)

        let responseData: Data
        do {
            responseData = try rudp.exchangeHTTP(requestData)
        } catch {
            throw PSRegistrationError.connectionFailed(error.localizedDescription)
        }
        guard let split = PSRegistrationProtocol.splitHTTPResponse(responseData),
              let head = PSRegistrationProtocol.parseHTTPResponseHead(split.head) else {
            throw PSRegistrationError.invalidResponse("PSN 注册响应缺少 HTTP 头。")
        }
        var body = split.body
        if let lengthString = head.headers["content-length"], let length = Int(lengthString), length <= body.count {
            body = Data(body.prefix(length))
        }
        return try PSRegistrationProtocol.parseResponse(
            statusCode: head.statusCode,
            headers: head.headers,
            body: body,
            crypt: payloadResult.crypt,
            consolePin: consolePin
        )
    }
}
