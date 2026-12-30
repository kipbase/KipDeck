import Testing
@testable import StreamKit

struct DualSenseTriggerEffectMapperTests {
    @Test func offModesMapToOff() {
        #expect(DualSenseTriggerEffectMapper.command(for: .off) == .off)
        #expect(DualSenseTriggerEffectMapper.command(for: GamepadTriggerEffect(mode: 0x00, parameters: [])) == .off)
        #expect(DualSenseTriggerEffectMapper.command(for: GamepadTriggerEffect(mode: 0x11, parameters: [])) == .off)
    }

    @Test func feedbackMapsActiveZonesToPositionalStrengths() {
        let active: UInt16 = 0x000F
        var forceZones: UInt32 = 0
        for zone in 0..<4 {
            forceZones |= UInt32(3) << UInt32(zone * 3)
        }
        let parameters: [UInt8] = [
            UInt8(active & 0xff), UInt8(active >> 8),
            UInt8(forceZones & 0xff), UInt8((forceZones >> 8) & 0xff),
            UInt8((forceZones >> 16) & 0xff), UInt8((forceZones >> 24) & 0xff),
            0, 0, 0, 0,
        ]

        let command = DualSenseTriggerEffectMapper.command(
            for: GamepadTriggerEffect(mode: 0x21, parameters: parameters)
        )

        #expect(
            command == .feedback([0.5, 0.5, 0.5, 0.5, 0, 0, 0, 0, 0, 0])
        )
    }

    @Test func weaponMapsStartEndAndStrength() {
        let zones: UInt16 = (1 << 2) | (1 << 7)
        let parameters: [UInt8] = [UInt8(zones & 0xff), UInt8(zones >> 8), 7, 0, 0, 0, 0, 0, 0, 0]

        let command = DualSenseTriggerEffectMapper.command(
            for: GamepadTriggerEffect(mode: 0x25, parameters: parameters)
        )

        #expect(
            command == .weapon(start: 2.0 / 9, end: 7.0 / 9, strength: 1)
        )
    }

    @Test func vibrationMapsZonesAmplitudeAndFrequency() {
        let active: UInt16 = 0x0003
        let amplitudeZones: UInt32 = 7 | (7 << 3)
        let parameters: [UInt8] = [
            UInt8(active & 0xff), UInt8(active >> 8),
            UInt8(amplitudeZones & 0xff), UInt8((amplitudeZones >> 8) & 0xff),
            UInt8((amplitudeZones >> 16) & 0xff), UInt8((amplitudeZones >> 24) & 0xff),
            0, 0, 0, 128,
        ]

        let command = DualSenseTriggerEffectMapper.command(
            for: GamepadTriggerEffect(mode: 0x26, parameters: parameters)
        )

        #expect(
            command == .vibration([1, 1, 0, 0, 0, 0, 0, 0, 0, 0], frequency: 128.0 / 255)
        )
    }

    @Test func bowMapsToSlopeFeedback() {
        let zones: UInt16 = (1 << 2) | (1 << 5)
        // strength raw 3 -> 4/8; snap force raw 5 -> 6/8.
        let forcePair: UInt8 = 3 | (5 << 3)
        let parameters: [UInt8] = [UInt8(zones & 0xff), UInt8(zones >> 8), forcePair, 0, 0, 0, 0, 0, 0, 0]

        let command = DualSenseTriggerEffectMapper.command(
            for: GamepadTriggerEffect(mode: 0x22, parameters: parameters)
        )

        #expect(
            command == .slopeFeedback(
                start: 2.0 / 9,
                end: 5.0 / 9,
                startStrength: 0.5,
                endStrength: 0.75
            )
        )
    }

    @Test func gallopingApproximatesAsVibration() {
        let zones: UInt16 = (1 << 2) | (1 << 5)
        let parameters: [UInt8] = [UInt8(zones & 0xff), UInt8(zones >> 8), 0, 100, 0, 0, 0, 0, 0, 0]

        let command = DualSenseTriggerEffectMapper.command(
            for: GamepadTriggerEffect(mode: 0x23, parameters: parameters)
        )

        #expect(
            command == .vibration([0, 0, 0.5, 0.5, 0.5, 0.5, 0, 0, 0, 0], frequency: 100.0 / 255)
        )
    }

    @Test func machineApproximatesAsVibrationUsingStrongerAmplitude() {
        let zones: UInt16 = (1 << 2) | (1 << 5)
        let strengths: UInt8 = 7 | (3 << 3)
        let parameters: [UInt8] = [UInt8(zones & 0xff), UInt8(zones >> 8), strengths, 100, 2, 0, 0, 0, 0, 0]

        let command = DualSenseTriggerEffectMapper.command(
            for: GamepadTriggerEffect(mode: 0x27, parameters: parameters)
        )

        #expect(
            command == .vibration([0, 0, 1, 1, 1, 1, 0, 0, 0, 0], frequency: 100.0 / 255)
        )
    }

    @Test func effectNormalizesParameterLength() {
        let padded = GamepadTriggerEffect(mode: 0x21, parameters: [1, 2, 3])
        let truncated = GamepadTriggerEffect(mode: 0x21, parameters: Array(0..<12).map(UInt8.init))

        #expect(padded.parameters == [1, 2, 3, 0, 0, 0, 0, 0, 0, 0])
        #expect(truncated.parameters == Array(0..<10))
    }
}