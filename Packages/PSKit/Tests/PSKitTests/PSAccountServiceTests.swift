import XCTest
@testable import PSKit

final class PSAccountServiceTests: XCTestCase {
    func testSignInPersistsAccountAndRefreshUpdatesTokens() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let signInToken = #"{"access_token":"a1","refresh_token":"r1","expires_in":3600,"token_type":"Bearer"}"#
        let user = #"{"user_id":"123456789"}"#
        let profile = #"{"profile":{"onlineId":"SkyRunner_PS","avatarUrls":[{"size":"M","url":"https://example.com/avatar-m.png"},{"size":"L","url":"https://example.com/avatar-l.png"}]}}"#
        let refreshToken = #"{"access_token":"a2","refresh_token":"r2","expires_in":3600,"token_type":"Bearer"}"#
        let transport = MockServiceTransport(responses: [
            PSHTTPResponse(data: Data(signInToken.utf8), statusCode: 200),
            PSHTTPResponse(data: Data(user.utf8), statusCode: 200),
            PSHTTPResponse(data: Data(profile.utf8), statusCode: 200),
            PSHTTPResponse(data: Data(refreshToken.utf8), statusCode: 200)
        ])
        let accountStore = InMemoryPSAccountStore()
        let consoleStore = InMemoryPSConsoleStore()
        let service = PSAccountService(
            authClient: PSNAuthClient(transport: transport),
            accountStore: accountStore,
            consoleStore: consoleStore
        )

        let account = try await service.signIn(
            redirectInput: "https://remoteplay.dl.playstation.net/remoteplay/redirect?code=code-1",
            deviceUniqueID: "duid-1",
            now: now
        )
        XCTAssertEqual(account.id.base64, "Fc1bBwAAAAA=")
        XCTAssertEqual(account.tokens.accessToken, "a1")
        XCTAssertEqual(account.deviceUniqueID, "duid-1")
        XCTAssertEqual(account.onlineID, "SkyRunner_PS")
        XCTAssertEqual(account.avatarURL?.absoluteString, "https://example.com/avatar-l.png")
        let accountsAfterSignIn = try await service.accounts()
        XCTAssertEqual(accountsAfterSignIn.count, 1)

        // Still fresh: no HTTP request is made.
        let fresh = try await service.refreshAccount(id: account.id, now: now.addingTimeInterval(30))
        XCTAssertEqual(fresh.tokens.accessToken, "a1")
        let countAfterFresh = await transport.requestCount()
        XCTAssertEqual(countAfterFresh, 3)

        // Force refresh consumes the fourth mock response.
        let refreshed = try await service.refreshAccount(id: account.id, now: now.addingTimeInterval(3600), force: true)
        XCTAssertEqual(refreshed.tokens.accessToken, "a2")
        XCTAssertEqual(refreshed.tokens.refreshToken, "r2")
        let storedAccount = try await service.account(id: account.id)
        XCTAssertEqual(storedAccount?.tokens.accessToken, "a2")
        let countAfterRefresh = await transport.requestCount()
        XCTAssertEqual(countAfterRefresh, 4)

        try await service.removeAccount(id: account.id)
        let accountsAfterRemove = try await service.accounts()
        XCTAssertTrue(accountsAfterRemove.isEmpty)
    }

    func testAuthenticateDoesNotPersistUntilSaved() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let signInToken = #"{"access_token":"a1","refresh_token":"r1","expires_in":3600,"token_type":"Bearer"}"#
        let user = #"{"user_id":"123456789"}"#
        let profile = #"{"profile":{"onlineId":"SkyRunner_PS"}}"#
        let transport = MockServiceTransport(responses: [
            PSHTTPResponse(data: Data(signInToken.utf8), statusCode: 200),
            PSHTTPResponse(data: Data(user.utf8), statusCode: 200),
            PSHTTPResponse(data: Data(profile.utf8), statusCode: 200)
        ])
        let service = PSAccountService(
            authClient: PSNAuthClient(transport: transport),
            accountStore: InMemoryPSAccountStore(),
            consoleStore: InMemoryPSConsoleStore()
        )

        let account = try await service.authenticate(
            redirectInput: "https://remoteplay.dl.playstation.net/remoteplay/redirect?code=code-1",
            deviceUniqueID: "duid-1",
            now: now
        )
        let accountsBeforeSave = try await service.accounts()
        XCTAssertTrue(accountsBeforeSave.isEmpty)

        try await service.saveAccount(account)
        let accountsAfterSave = try await service.accounts()
        XCTAssertEqual(accountsAfterSave.map(\.id), [account.id])
    }

    func testDeviceIdentifierUsesSonyRemotePlayFormat() {
        let duid = PSNDeviceIdentifier.generate()
        XCTAssertEqual(duid.count, 48)
        XCTAssertTrue(duid.hasPrefix("0000000700410080"))
        XCTAssertTrue(duid.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        XCTAssertNotEqual(duid, PSNDeviceIdentifier.generate())
    }
}

private actor MockServiceTransport: PSHTTPTransport {
    private var responses: [PSHTTPResponse]
    private var requests: [URLRequest] = []

    init(responses: [PSHTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> PSHTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw MockServiceError.missingResponse }
        return responses.removeFirst()
    }

    func requestCount() -> Int {
        requests.count
    }
}

private enum MockServiceError: Error {
    case missingResponse
}