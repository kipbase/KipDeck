import Foundation
import GameController

/// Translates PS5 DualSense raw trigger-effect bytes into Apple's high-level
/// `GCDualSenseAdaptiveTrigger` commands.
///
/// The PS5 protocol (and Chiaki) carries the same mode/parameter layout that is
/// sent to a DualSense over HID. Apple's GameController API exposes the official
/// Feedback, Weapon, Vibration and Slope Feedback effects instead of raw HID
/// passthrough, so each raw mode is decoded here and applied through the closest
/// supported API. Unofficial modes (Bow/Galloping/Machine) fall back to a safe
/// approximation or off so a controller can never be left in a stuck state.
enum DualSenseTriggerEffectCommand: Equatable, Sendable {
    case off
    case feedback([Float]) // 10 positional strengths in 0...1
    case weapon(start: Float, end: Float, strength: Float)
    case vibration([Float], frequency: Float) // 10 positional amplitudes in 0...1
    case slopeFeedback(start: Float, end: Float, startStrength: Float, endStrength: Float)
}

enum DualSenseTriggerEffectMapper {
    static func command(for effect: GamepadTriggerEffect) -> DualSenseTriggerEffectCommand {
        let p = effect.parameters
        switch effect.mode {
        case 0x00, 0x05:
            return .off
        case 0x21:
            return feedback(p)
        case 0x25:
            return weapon(p)
        case 0x26:
            return vibration(p)
        case 0x22:
            return bow(p)
        case 0x23:
            return galloping(p)
        case 0x27:
            return machine(p)
        default:
            return .off
        }
    }

    static func apply(_ effects: GamepadTriggerEffects, to gamepad: GCDualSenseGamepad) {
        apply(effects.left, to: gamepad.leftTrigger)
        apply(effects.right, to: gamepad.rightTrigger)
    }

    private static func apply(_ effect: GamepadTriggerEffect, to trigger: GCDualSenseAdaptiveTrigger) {
        switch command(for: effect) {
        case .off:
            trigger.setModeOff()
        case .feedback(let strengths):
            let values = tuple(strengths)
            trigger.setModeFeedback(
                resistiveStrengths: GCDualSenseAdaptiveTrigger.PositionalResistiveStrengths(values: values)
            )
        case .weapon(let start, let end, let strength):
            trigger.setModeWeaponWithStartPosition(
                start,
                endPosition: end,
                resistiveStrength: strength
            )
        case .vibration(let amplitudes, let frequency):
            let values = tuple(amplitudes)
            trigger.setModeVibration(
                amplitudes: GCDualSenseAdaptiveTrigger.PositionalAmplitudes(values: values),
                frequency: frequency
            )
        case .slopeFeedback(let start, let end, let startStrength, let endStrength):
            trigger.setModeSlopeFeedback(
                startPosition: start,
                endPosition: end,
                startStrength: startStrength,
                endStrength: endStrength
            )
        }
    }

    // MARK: - Raw mode decoding

    private static func feedback(_ p: [UInt8]) -> DualSenseTriggerEffectCommand {
        let activeZones = UInt16(p[0]) | (UInt16(p[1]) << 8)
        let forceZones = UInt32(p[2])
            | (UInt32(p[3]) << 8)
            | (UInt32(p[4]) << 16)
            | (UInt32(p[5]) << 24)
        var strengths = [Float](repeating: 0, count: 10)
        for zone in 0..<10 where activeZones & (1 << zone) != 0 {
            let rawStrength = Int((forceZones >> UInt32(zone * 3)) & 0x7) + 1
            strengths[zone] = Float(rawStrength) / 8
        }
        return strengths.contains { $0 > 0 } ? .feedback(strengths) : .off
    }

    private static func weapon(_ p: [UInt8]) -> DualSenseTriggerEffectCommand {
        let zones = activeZones(p)
        guard let first = zones.first, let last = zones.last, last > first else { return .off }
        // Apple's GameController raw layout reserves zones 2...8 for Weapon.
        let start = min(7, max(2, first))
        let end = min(8, max(start + 1, last))
        let strength = Float(Int(p[2] & 0x07) + 1) / 8
        return .weapon(start: Float(start) / 9, end: Float(end) / 9, strength: strength)
    }

    private static func vibration(_ p: [UInt8]) -> DualSenseTriggerEffectCommand {
        let active = UInt16(p[0]) | (UInt16(p[1]) << 8)
        let frequency = p[9]
        let amplitudeZones = UInt32(p[2])
            | (UInt32(p[3]) << 8)
            | (UInt32(p[4]) << 16)
            | (UInt32(p[5]) << 24)
        guard frequency > 0 else { return .off }
        var amplitudes = [Float](repeating: 0, count: 10)
        for zone in 0..<10 where active & (1 << zone) != 0 {
            let rawAmplitude = Int((amplitudeZones >> UInt32(zone * 3)) & 0x7) + 1
            amplitudes[zone] = Float(rawAmplitude) / 8
        }
        guard amplitudes.contains(where: { $0 > 0 }) else { return .off }
        return .vibration(amplitudes, frequency: Float(frequency) / 255)
    }

    private static func bow(_ p: [UInt8]) -> DualSenseTriggerEffectCommand {
        let zones = activeZones(p)
        guard let first = zones.first, let last = zones.last, last > first else { return .off }
        let forcePair = p[2]
        let strength = Float(Int(forcePair & 0x07) + 1) / 8
        let snapForce = Float(Int((forcePair >> 3) & 0x07) + 1) / 8
        return .slopeFeedback(
            start: Float(first) / 9,
            end: Float(last) / 9,
            startStrength: strength,
            endStrength: snapForce
        )
    }

    /// Galloping has no direct Apple API counterpart. Approximate it with a
    /// constant trigger vibration over the requested zone at the same frequency.
    private static func galloping(_ p: [UInt8]) -> DualSenseTriggerEffectCommand {
        let zones = activeZones(p)
        guard let first = zones.first, let last = zones.last, last > first, p[3] > 0 else { return .off }
        var amplitudes = [Float](repeating: 0, count: 10)
        for zone in first...last {
            amplitudes[zone] = 0.5
        }
        return .vibration(amplitudes, frequency: Float(p[3]) / 255)
    }

    /// Machine oscillates between two amplitudes. Approximate it with the
    /// stronger amplitude at the requested frequency across the active zones.
    private static func machine(_ p: [UInt8]) -> DualSenseTriggerEffectCommand {
        let zones = activeZones(p)
        guard let first = zones.first, let last = zones.last, last > first, p[3] > 0 else { return .off }
        let amplitude = max(Int(p[2] & 0x07), Int((p[2] >> 3) & 0x07))
        guard amplitude > 0 else { return .off }
        var amplitudes = [Float](repeating: 0, count: 10)
        for zone in first...last {
            amplitudes[zone] = Float(amplitude) / 7
        }
        return .vibration(amplitudes, frequency: Float(p[3]) / 255)
    }

    private static func activeZones(_ p: [UInt8]) -> [Int] {
        let mask = UInt16(p[0]) | (UInt16(p[1]) << 8)
        return (0..<10).filter { mask & (1 << $0) != 0 }
    }

    private static func tuple(_ values: [Float]) -> (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) {
        let padded = values + repeatElement(0, count: max(0, 10 - values.count))
        return (
            clamp(padded[0]), clamp(padded[1]), clamp(padded[2]), clamp(padded[3]), clamp(padded[4]),
            clamp(padded[5]), clamp(padded[6]), clamp(padded[7]), clamp(padded[8]), clamp(padded[9])
        )
    }

    private static func clamp(_ value: Float) -> Float {
        min(1, max(0, value))
    }
}