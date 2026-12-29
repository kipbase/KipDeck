import Foundation
import XCTest
@testable import PSKit

final class PSNRemoteDeviceTests: XCTestCase {
    func testParseRemoteDevicesFiltersEnablesAndNormalizesDUID() throws {
        let json = """
        {
          "clients": [
            {
              "duid": "AABBCCDDEEFF00112233445566778899AABBCCDDEEFF00112233445566778899",
              "device": {
                "name": "Living Room PS5",
                "enabledFeatures": ["remotePlay", "cloudStreaming"]
              }
            },
            {
              "duid": "11223344556677889900AABBCCDDEEFF11223344556677889900AABBCCDDEEFF",
              "device": {
                "name": "Bedroom PS5",
                "enabledFeatures": ["cloudStreaming"]
              }
            }
          ]
        }
        """
        let devices = try PSNAuthClient.parseRemoteDevices(data: Data(json.utf8))
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices[0].duid, devices[0].duid.lowercased())
        XCTAssertEqual(devices[0].name, "Living Room PS5")
        XCTAssertTrue(devices[0].remotePlayEnabled)
        XCTAssertEqual(devices[1].name, "Bedroom PS5")
        XCTAssertFalse(devices[1].remotePlayEnabled)
    }
}