import XCTest
@testable import PSKit

final class PSNAuthTests: XCTestCase {
    func testAuthorizationURLContainsExpectedParameters() throws {
        let url = PSNAuthConfiguration.remotePlay.makeAuthorizationURL(deviceUniqueID: "abc123")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(components.host, "auth.api.sonyentertainmentnetwork.com")
        XCTAssertEqual(items["response_type"], "code")
        XCTAssertEqual(items["client_id"], PSNAuthConfiguration.remotePlay.clientID)
        XCTAssertEqual(items["redirect_uri"], "https://remoteplay.dl.playstation.net/remoteplay/redirect")
        XCTAssertEqual(items["duid"], "abc123")
        XCTAssertEqual(items["scope"], PSNAuthConfiguration.remotePlay.scopeString)
    }

    func testAccountIDEncodesUserIDAsLittleEndianBase64() throws {
        let accountID = try XCTUnwrap(PSNAccountID(userID: 123_456_789))
        XCTAssertEqual(accountID.base64, "Fc1bBwAAAAA=")
        XCTAssertEqual(accountID.userID, 123_456_789)

        let decoded = try XCTUnwrap(PSNAccountID(base64: "Fc1bBwAAAAA="))
        XCTAssertEqual(decoded, accountID)
        XCTAssertNil(PSNAccountID(base64: "not-base64"))
        XCTAssertNil(PSNAccountID(base64: Data(repeating: 0, count: 7).base64EncodedString()))
    }

    func testRedirectParserAcceptsFullURLAndCodeFragment() throws {
        let url = "https://remoteplay.dl.playstation.net/remoteplay/redirect?code=abc123&state=xyz"
        XCTAssertEqual(try PSNRedirectParser.parseCode(from: url), "abc123")
        XCTAssertEqual(try PSNRedirectParser.parseCode(from: "code=abc123&state=xyz"), "abc123")
        XCTAssertEqual(
            try PSNRedirectParser.parseCode(from: "https://remoteplay.dl.playstation.net/remoteplay/redirect?code=abc%2B123"),
            "abc+123"
        )
    }

    func testRedirectParserRejectsWrongURL() {
        XCTAssertThrowsError(try PSNRedirectParser.parseCode(from: "https://example.com/redirect?code=abc")) { error in
            XCTAssertEqual(error as? PSNRedirectParseError, .unexpectedRedirect)
        }
        XCTAssertThrowsError(try PSNRedirectParser.parseCode(from: "https://remoteplay.dl.playstation.net/remoteplay/redirect?state=abc")) { error in
            XCTAssertEqual(error as? PSNRedirectParseError, .missingCode)
        }
        XCTAssertThrowsError(try PSNRedirectParser.parseCode(from: "   ")) { error in
            XCTAssertEqual(error as? PSNRedirectParseError, .emptyInput)
        }
    }

    func testSignInExchangesCodeAndFetchesAccountID() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let tokenJSON = """
        {
          "access_token": "access-token",
          "refresh_token": "refresh-token",
          "token_type": "Bearer",
          "scope": "psn:clientapp",
          "expires_in": 3600
        }
        """
        let userJSON = #"{"user_id":"123456789"}"#
        let transport = MockTransport(responses: [
            PSHTTPResponse(data: Data(tokenJSON.utf8), statusCode: 200),
            PSHTTPResponse(data: Data(userJSON.utf8), statusCode: 200)
        ])
        let client = PSNAuthClient(transport: transport)
        let result = try await client.signIn(
            redirectInput: "https://remoteplay.dl.playstation.net/remoteplay/redirect?code=test-code",
            deviceUniqueID: "device-id",
            now: now
        )

        XCTAssertEqual(result.accountID.base64, "Fc1bBwAAAAA=")
        XCTAssertEqual(result.userID, 123_456_789)
        XCTAssertEqual(result.tokens.accessToken, "access-token")
        XCTAssertEqual(result.tokens.refreshToken, "refresh-token")
        XCTAssertEqual(result.tokens.expiresAt, now.addingTimeInterval(3600))

        let requests = await transport.recordedRequests()
        XCTAssertEqual(requests.count, 2)

        let tokenRequest = try XCTUnwrap(requests.first)
        XCTAssertEqual(tokenRequest.httpMethod, "POST")
        XCTAssertEqual(tokenRequest.url?.absoluteString, "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token")
        XCTAssertTrue(tokenRequest.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
        let body = String(data: try XCTUnwrap(tokenRequest.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("grant_type=authorization_code"))
        XCTAssertTrue(body.contains("code=test-code"))
        XCTAssertTrue(body.contains("redirect_uri=https%3A%2F%2Fremoteplay.dl.playstation.net%2Fremoteplay%2Fredirect"))

        let infoRequest = try XCTUnwrap(requests.last)
        XCTAssertEqual(infoRequest.httpMethod, "GET")
        XCTAssertEqual(infoRequest.url?.absoluteString, "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token/access-token")
    }

    func testRefreshKeepsPreviousRefreshTokenWhenResponseOmitsIt() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let response = #"{"access_token":"new-access","expires_in":7200,"token_type":"Bearer"}"#
        let transport = MockTransport(responses: [
            PSHTTPResponse(data: Data(response.utf8), statusCode: 200)
        ])
        let client = PSNAuthClient(transport: transport)
        let current = PSNTokenSet(
            accessToken: "old-access",
            refreshToken: "old-refresh",
            obtainedAt: now.addingTimeInterval(-3600),
            expiresAt: now.addingTimeInterval(-10)
        )

        let refreshed = try await client.refresh(current, now: now)
        XCTAssertEqual(refreshed.accessToken, "new-access")
        XCTAssertEqual(refreshed.refreshToken, "old-refresh")
        XCTAssertEqual(refreshed.expiresAt, now.addingTimeInterval(7200))

        let requests = await transport.recordedRequests()
        let body = String(data: try XCTUnwrap(requests.first?.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("grant_type=refresh_token"))
        XCTAssertTrue(body.contains("refresh_token=old-refresh"))
    }

    func testRefreshRequiresExistingRefreshToken() async {
        let client = PSNAuthClient(transport: MockTransport(responses: []))
        let tokens = PSNTokenSet(accessToken: "access", obtainedAt: .now, expiresAt: .now.addingTimeInterval(3600))
        do {
            _ = try await client.refresh(tokens)
            XCTFail("Expected missingField error")
        } catch let error as PSNAuthError {
            XCTAssertEqual(error, .missingField("refresh_token"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTokenExpiryUsesLeeway() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let token = PSNTokenSet(
            accessToken: "a",
            obtainedAt: now,
            expiresAt: now.addingTimeInterval(120)
        )
        XCTAssertFalse(token.isExpired(at: now, leeway: 60))
        XCTAssertTrue(token.isExpired(at: now.addingTimeInterval(60), leeway: 60))
    }
}

private actor MockTransport: PSHTTPTransport {
    private var responses: [PSHTTPResponse]
    private var requests: [URLRequest] = []

    init(responses: [PSHTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> PSHTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else {
            throw MockTransportError.missingResponse
        }
        return responses.removeFirst()
    }

    func recordedRequests() -> [URLRequest] {
        requests
    }
}

private enum MockTransportError: Error {
    case missingResponse
}