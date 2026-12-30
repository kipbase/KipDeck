import Foundation
import Testing
@testable import PSKit

@Test func controlChannelDualSenseFeatureMessagesMatchChiaki() {
    #expect(PSControlChannel.MessageType.enableDualSenseFeatures.rawValue == 0x13)
    #expect(PSControlChannel.MessageType.dualSenseControl.rawValue == 0x11)
    #expect(PSControlChannel.MessageType.gotoBed.rawValue == 0x50)
    #expect(PSControlChannel.dualSenseEnablePayload == Data([0x00, 0x40, 0x00]))
    #expect(PSControlChannel.dualSenseConnectPayload == Data([
        0xa0, 0xab, 0x51, 0xbd, 0xd1, 0x7e, 0x00, 0x00,
        0xff, 0xff, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00
    ]))
}