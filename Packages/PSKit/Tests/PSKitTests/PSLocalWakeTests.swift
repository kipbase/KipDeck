import Darwin
import Foundation
import XCTest
@testable import PSKit

final class PSLocalWakeTests: XCTestCase {
    func testWakeCredentialUsesPlayStationDoubleHexEncoding() throws {
        let key = Data("0011223344556677".utf8)
        let expected = try XCTUnwrap(UInt64("0011223344556677", radix: 16))
        XCTAssertEqual(try PSLocalWakeClient.wakeCredential(from: key), expected)
        XCTAssertThrowsError(try PSLocalWakeClient.wakeCredential(from: Data(repeating: 0x11, count: 16)))
    }

    func testWakeSendsUDPPacketWithCredential() async throws {
        let serverFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        XCTAssertGreaterThanOrEqual(serverFD, 0)
        defer { Darwin.close(serverFD) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFD, $0, addressLength)
            }
        }
        XCTAssertEqual(bindResult, 0)
        XCTAssertEqual(
            withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.getsockname(serverFD, $0, &addressLength)
                }
            },
            0
        )
        let port = address.sin_port.byteSwapped

        let accountID = try XCTUnwrap(PSNAccountID(userID: 123))
        let registered = PSRegisteredHost(
            serverMAC: "AA:BB:CC:DD:EE:FF",
            serverNickname: "Test PS5",
            registrationKey: Data("0011223344556677".utf8),
            keyType: 0,
            hostKey: Data(repeating: 0x22, count: 16)
        )
        let console = PSConsole(
            id: "wake-test",
            accountID: accountID,
            name: "Test PS5",
            model: .playStation5,
            hostAddress: "127.0.0.1",
            macAddress: registered.serverMAC,
            registeredHost: registered
        )

        let client = PSLocalWakeClient(attempts: 1, interval: .zero, port: port)
        try await client.wake(console: console)

        var entry = pollfd(fd: serverFD, events: Int16(POLLIN), revents: 0)
        XCTAssertEqual(poll(&entry, 1, 2000), 1)

        var buffer = [UInt8](repeating: 0, count: 512)
        let received = buffer.withUnsafeMutableBytes { bytes in
            Darwin.recv(serverFD, bytes.baseAddress, bytes.count, 0)
        }
        XCTAssertGreaterThan(received, 0)

        let text = String(decoding: buffer.prefix(received), as: UTF8.self)
        let expectedCredential = try XCTUnwrap(UInt64("0011223344556677", radix: 16))
        XCTAssertTrue(text.hasPrefix("WAKEUP * HTTP/1.1"))
        XCTAssertTrue(text.contains("user-credential:\(expectedCredential)"))
        XCTAssertTrue(text.contains("device-discovery-protocol-version:00030010"))
    }
}