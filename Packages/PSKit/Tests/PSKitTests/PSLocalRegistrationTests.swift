import Foundation
import XCTest
@testable import PSKit

final class PSLocalRegistrationTests: XCTestCase {
    func testPS5RegistrationExchangesEncryptedCredentials() async throws {
        let pin: UInt32 = 12_345_678
        let accountID = try XCTUnwrap(PSNAccountID(userID: 123_456_789))
        let server = try MockPS5RegistrationServer(pin: pin)

        let result = try await server.start {
            let service = PSLocalRegistrationService(timeout: .seconds(3), port: server.port)
            return try await service.register(
                PSRegistrationRequest(
                    model: .playStation5,
                    host: "127.0.0.1",
                    pin: String(format: "%08u", pin),
                    psnAccountID: accountID
                )
            )
        }

        XCTAssertEqual(result.serverMAC, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(result.serverNickname, "Test PS5")
        XCTAssertEqual(
            result.registrationKey,
            Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        )
        XCTAssertEqual(
            result.hostKey,
            Data([0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF, 0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF])
        )
        XCTAssertEqual(result.keyType, 0)
        XCTAssertEqual(result.consolePin, 0)
        XCTAssertTrue(server.sawEncryptedAccountHeader)
    }

    func testRegistrationRejectsInvalidPIN() async {
        let accountID = PSNAccountID(userID: 123)!
        let service = PSLocalRegistrationService(timeout: .seconds(1), port: 19395)
        do {
            _ = try await service.register(
                PSRegistrationRequest(
                    model: .playStation5,
                    host: "127.0.0.1",
                    pin: "1234",
                    psnAccountID: accountID
                )
            )
            XCTFail("Expected invalidPIN")
        } catch let error as PSRegistrationError {
            XCTAssertEqual(error, .invalidPIN)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}