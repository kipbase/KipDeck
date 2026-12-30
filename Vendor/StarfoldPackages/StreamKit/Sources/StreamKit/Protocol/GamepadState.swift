//
//  GamepadState.swift
//  StreamKit
//
//  Created by Jiawen Sun on 2026/11/12.
//

public struct GamepadState: Equatable, Sendable {
    var buttons: GamepadButtons
    var leftStick: SIMD2<Float>
    var rightStick: SIMD2<Float>
    var leftTrigger: Float
    var rightTrigger: Float
    var mergedPhysicality: GamepadPhysicality?
    public var touchpad: GamepadTouchpadState?
    public var motion: GamepadMotionState?

    init(
        buttons: GamepadButtons = [],
        leftStick: SIMD2<Float> = .zero,
        rightStick: SIMD2<Float> = .zero,
        leftTrigger: Float = 0,
        rightTrigger: Float = 0,
        touchpad: GamepadTouchpadState? = nil,
        motion: GamepadMotionState? = nil
    ) {
        self.buttons = buttons
        self.leftStick = leftStick
        self.rightStick = rightStick
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
        self.touchpad = touchpad
        self.motion = motion
    }

    public func isPressed(_ button: GamepadButton) -> Bool {
        buttons.contains(button)
    }

    public var leftStickValue: SIMD2<Float> { leftStick }
    public var rightStickValue: SIMD2<Float> { rightStick }
    public var leftTriggerValue: Float { leftTrigger }
    public var rightTriggerValue: Float { rightTrigger }
}
