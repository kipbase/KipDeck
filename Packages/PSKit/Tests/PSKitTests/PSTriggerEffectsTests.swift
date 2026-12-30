import Foundation
import Testing
@testable import PSKit

struct PSTriggerEffectsTests {
    @Test func parsesTakionTriggerEffectsPayload() throws {
        var bytes = [UInt8](repeating: 0, count: 25)
        bytes[0] = 0xaa
        bytes[1] = 0x25
        bytes[2] = 0x26
        for index in 0..<10 {
            bytes[5 + index] = UInt8(1 + index)
            bytes[15 + index] = UInt8(11 + index)
        }

        let effects = try #require(PSTriggerEffects(payload: Data(bytes)))

        #expect(effects.left.mode == 0x25)
        #expect(effects.left.parameters == Array(1...10))
        #expect(effects.right.mode == 0x26)
        #expect(effects.right.parameters == Array(11...20))
    }

    @Test func rejectsShortTriggerEffectsPayload() {
        #expect(PSTriggerEffects(payload: Data(repeating: 0, count: 24)) == nil)
    }

    @Test func offEffectUsesDualSenseOffMode() {
        #expect(PSTriggerEffects.off.left == PSTriggerEffect.off)
        #expect(PSTriggerEffect.off.mode == 0x05)
        #expect(PSTriggerEffect.off.parameters == Array(repeating: 0, count: 10))
    }

    @Test func triggerEffectNormalizesParameterLength() {
        let padded = PSTriggerEffect(mode: 0x21, parameters: [1, 2, 3])
        let truncated = PSTriggerEffect(mode: 0x21, parameters: Array(0..<12).map(UInt8.init))

        #expect(padded.parameters == [1, 2, 3, 0, 0, 0, 0, 0, 0, 0])
        #expect(truncated.parameters == Array(0..<10))
    }
}