import XCTest
@testable import PSKit

final class PSStorageTests: XCTestCase {
    func testInMemoryAccountStoreRoundTrip() throws {
        let store = InMemoryPSAccountStore()
        let accountID = try XCTUnwrap(PSNAccountID(userID: 42))
        let account = PSNAccount(
            id: accountID,
            onlineID: "KipPlayer",
            tokens: PSNTokenSet(accessToken: "a", refreshToken: "r", obtainedAt: .now, expiresAt: .now.addingTimeInterval(3600)),
            deviceUniqueID: "device"
        )

        try store.save(account)
        XCTAssertEqual(try store.loadAccounts().count, 1)
        XCTAssertEqual(try store.loadAccount(id: accountID)?.displayName, "KipPlayer")

        try store.remove(id: accountID)
        XCTAssertTrue(try store.loadAccounts().isEmpty)
    }

    func testConsoleStoreFiltersByAccountAndPreservesCredentials() throws {
        let accountA = try XCTUnwrap(PSNAccountID(userID: 1))
        let accountB = try XCTUnwrap(PSNAccountID(userID: 2))
        let registered = PSRegisteredHost(
            serverMAC: "AA:BB:CC:DD:EE:FF",
            serverNickname: "Living Room PS5",
            registrationKey: Data(repeating: 0x11, count: 16),
            keyType: 0,
            hostKey: Data(repeating: 0x22, count: 16),
            consolePin: 1234,
            rpVersion: "10000000"
        )
        let console = PSConsole(
            id: "console-a",
            accountID: accountA,
            name: "Living Room PS5",
            model: .playStation5,
            registeredHost: registered
        )
        let otherConsole = PSConsole(id: "console-b", accountID: accountB, name: "Bedroom PS5")
        let store = InMemoryPSConsoleStore(consoles: [console, otherConsole])

        let consolesForA = try store.loadConsoles(accountID: accountA)
        XCTAssertEqual(consolesForA.map(\.id), ["console-a"])
        XCTAssertTrue(try XCTUnwrap(consolesForA.first?.registeredHost).hasExpectedKeyLengths)
        XCTAssertEqual(try store.loadConsole(id: "console-b")?.name, "Bedroom PS5")

        let encoded = try JSONEncoder().encode(console)
        let decoded = try JSONDecoder().decode(PSConsole.self, from: encoded)
        XCTAssertEqual(decoded, console)
    }

    func testControllerStateRoundTrip() throws {
        let state = PSControllerState(
            buttons: [.up, .cross, .r2],
            leftStickX: 0.5,
            leftStickY: -0.25,
            rightTrigger: 0.9
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(PSControllerState.self, from: data)
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.buttons, [.up, .cross, .r2])
    }

    func testKeychainStoreLoadAllReadsEachItemSeparately() throws {
        let store = PSKeychainStore<String>(service: "com.kipbase.KipDeck.pskit.tests.\(UUID().uuidString)")
        defer {
            try? store.delete(id: "a")
            try? store.delete(id: "b")
        }

        try store.save("alpha", id: "a")
        try store.save("beta", id: "b")

        XCTAssertEqual(try Set(store.loadAll()), Set(["alpha", "beta"]))
    }
}