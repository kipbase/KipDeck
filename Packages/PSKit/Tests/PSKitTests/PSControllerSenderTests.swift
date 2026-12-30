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

    @Test func feedbackPayloadEncodesMotionAndOrientation() {
        let state = PSControllerState(
            motion: PSMotionState(
                gyroX: -30,
                gyroY: 0,
                gyroZ: 30,
                accelX: -5,
                accelY: 0,
                accelZ: 5,
                orientationX: 0,
                orientationY: 0,
                orientationZ: 0,
                orientationW: 1
            )
        )
        let payload = PSTakionTransport.feedbackPayload(for: state)

        #expect(Array(payload[0x01...0x06]) == [0x00, 0x00, 0xff, 0x7f, 0xff, 0xff])
        #expect(Array(payload[0x07...0x0c]) == [0x00, 0x00, 0xff, 0x7f, 0xff, 0xff])
        #expect(Array(payload[0x0d...0x10]) == [0xfe, 0xf7, 0xef, 0x1f])
    }

    @Test func touchpadEventsEncodePointerAndCoordinates() {
        #expect(
            PSControllerSender.touchpadEvent(down: true, pointerID: 3, x: 100, y: 200)
                == Data([0xd0, 0x03, 0x06, 0x40, 0xc8])
        )
        #expect(
            PSControllerSender.touchpadEvent(down: false, pointerID: 0x83, x: 1_919, y: 1_079)
                == Data([0xc0, 0x03, 0x77, 0xf4, 0x37])
        )
    }

    @Test func orientationTrackerStartsAtIdentity() {
        var tracker = PSMotionOrientationTracker()
        var orientation = PSMotionOrientation.identity
        for sample in 0..<60 {
            orientation = tracker.update(
                gyroX: 0,
                gyroY: 0,
                gyroZ: 0,
                accelX: 0,
                accelY: 1,
                accelZ: 0,
                at: Double(sample) / 60
            )
        }
        #expect(abs(orientation.x) < 0.01)
        #expect(abs(orientation.y) < 0.01)
        #expect(abs(orientation.z) < 0.01)
        #expect(abs(orientation.w - 1) < 0.01)
    }
}
