import Foundation

/// Raw DualSense adaptive-trigger effect payload delivered by PS5 Remote Play.
///
/// `mode` is the DualSense trigger-effect mode byte and `parameters` contains
/// the following 10 parameter bytes. StreamKit translates these raw values to
/// Apple's GameController adaptive-trigger API.
public struct GamepadTriggerEffect: Sendable, Equatable {
    public var mode: UInt8
    public var parameters: [UInt8]

    public init(mode: UInt8, parameters: [UInt8]) {
        self.mode = mode
        if parameters.count == 10 {
            self.parameters = parameters
        } else {
            var normalized = Array(parameters.prefix(10))
            if normalized.count < 10 {
                normalized.append(contentsOf: repeatElement(0, count: 10 - normalized.count))
            }
            self.parameters = normalized
        }
    }

    /// DualSense's official "no effect" mode.
    public static let off = GamepadTriggerEffect(mode: 0x05, parameters: Array(repeating: 0, count: 10))
}

/// Left and right adaptive-trigger effects.
public struct GamepadTriggerEffects: Sendable, Equatable {
    public var left: GamepadTriggerEffect
    public var right: GamepadTriggerEffect

    public init(left: GamepadTriggerEffect, right: GamepadTriggerEffect) {
        self.left = left
        self.right = right
    }

    public static let off = GamepadTriggerEffects(left: .off, right: .off)
}