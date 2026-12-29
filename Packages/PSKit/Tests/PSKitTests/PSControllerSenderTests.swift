import Foundation
import Testing
@testable import PSKit

struct PSControllerSenderTests {
    @Test func feedbackPayloadOverlaysStickAxes() {
        let state = PSControllerState(
            leftStickX: 0.5,
            leftStickY: -1,
            rightStickX: -0.5,
            rightStickY: 1
        )
        let payload = PSTakionTransport.feedbackPayload(for: state)

        #expect(payload.count == 28)

        func stickValue(at offset: Int) -> Int16 {
            Int16(bitPattern: (UInt16(payload[offset]) << 8) | UInt16(payload[offset + 1]))
        }

        #expect(stickValue(at: 0x11) == 16_384)
        #expect(stickValue(at: 0x13) == -32_767)
        #expect(stickValue(at: 0x15) == -16_384)
        #expect(stickValue(at: 0x17) == 32_767)
        // Neutral motion/trailer bytes stay untouched.
        #expect(payload[0x0] == 0xa0)
        #expect(Array(payload[0x19...0x1b]) == [0x00, 0x00, 0x01])
    }

    @Test func buttonEventsUsePSHistoryCodes() {
        #expect(PSControllerSender.buttonEvent(.cross, pressed: true) == Data([0x80, 0x88, 0xff]))
        #expect(PSControllerSender.buttonEvent(.cross, pressed: false) == Data([0x80, 0x88, 0x00]))
        #expect(PSControllerSender.buttonEvent(.up, pressed: true) == Data([0x80, 0x80, 0xff]))
        #expect(PSControllerSender.buttonEvent(.l3, pressed: true) == Data([0x80, 0xaf]))
        #expect(PSControllerSender.buttonEvent(.options, pressed: false) == Data([0x80, 0x8c]))
        #expect(PSControllerSender.triggerByte(0) == 0)
        #expect(PSControllerSender.triggerByte(1) == 255)
    }
}
