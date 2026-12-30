//
//  GamepadStateReading.swift
//  StreamKit
//
//  Created by Jiawen Sun on 2026/11/12.
//

import GameController

extension GamepadState {
    init(reading gamepad: GCExtendedGamepad, motion: GCMotion? = nil) {
        let elements: [(GamepadButton, GCControllerButtonInput?)] = [
            (.a, gamepad.buttonA),
            (.b, gamepad.buttonB),
            (.x, gamepad.buttonX),
            (.y, gamepad.buttonY),
            (.leftShoulder, gamepad.leftShoulder),
            (.rightShoulder, gamepad.rightShoulder),
            (.leftThumb, gamepad.leftThumbstickButton),
            (.rightThumb, gamepad.rightThumbstickButton),
            (.menu, gamepad.buttonMenu),
            (.view, gamepad.buttonOptions),
            (.nexus, gamepad.buttonHome),
            (.dpadUp, gamepad.dpad.up),
            (.dpadDown, gamepad.dpad.down),
            (.dpadLeft, gamepad.dpad.left),
            (.dpadRight, gamepad.dpad.right),
        ]
        self.init(
            buttons: GamepadButtons(elements.filter { $0.1?.isPressed == true }.map(\.0)),
            leftStick: SIMD2(
                gamepad.leftThumbstick.xAxis.value,
                gamepad.leftThumbstick.yAxis.value
            ),
            rightStick: SIMD2(
                gamepad.rightThumbstick.xAxis.value,
                gamepad.rightThumbstick.yAxis.value
            ),
            leftTrigger: gamepad.leftTrigger.value,
            rightTrigger: gamepad.rightTrigger.value,
            touchpad: Self.touchpadState(for: gamepad),
            motion: Self.motionState(for: motion)
        )
    }

    init(reading profile: GCPhysicalInputProfile) {
        let buttonNames: [(GamepadButton, String)] = [
            (.a, GCInputButtonA),
            (.b, GCInputButtonB),
            (.x, GCInputButtonX),
            (.y, GCInputButtonY),
            (.leftShoulder, GCInputLeftShoulder),
            (.rightShoulder, GCInputRightShoulder),
            (.leftThumb, GCInputLeftThumbstickButton),
            (.rightThumb, GCInputRightThumbstickButton),
            (.menu, GCInputButtonMenu),
            (.view, GCInputButtonOptions),
            (.nexus, GCInputButtonHome),
        ]
        let pressed = buttonNames.filter { profile.buttons[$0.1]?.isPressed == true }.map(\.0)
        let dpad = profile.dpads[GCInputDirectionPad]
        let dpadButtons: [(GamepadButton, GCControllerButtonInput?)] = [
            (.dpadUp, dpad?.up),
            (.dpadDown, dpad?.down),
            (.dpadLeft, dpad?.left),
            (.dpadRight, dpad?.right),
        ]
        let pressedDirections = dpadButtons.filter { $0.1?.isPressed == true }.map(\.0)
        let left = profile.dpads[GCInputLeftThumbstick]
        let right = profile.dpads[GCInputRightThumbstick]
        self.init(
            buttons: GamepadButtons(pressed + pressedDirections),
            leftStick: SIMD2(left?.xAxis.value ?? 0, left?.yAxis.value ?? 0),
            rightStick: SIMD2(right?.xAxis.value ?? 0, right?.yAxis.value ?? 0),
            leftTrigger: profile.buttons[GCInputLeftTrigger]?.value ?? 0,
            rightTrigger: profile.buttons[GCInputRightTrigger]?.value ?? 0
        )
    }

    private static func touchpadState(for gamepad: GCExtendedGamepad) -> GamepadTouchpadState? {
        let button: GCControllerButtonInput?
        let primary: GCControllerDirectionPad?
        let secondary: GCControllerDirectionPad?

        if let dualSense = gamepad as? GCDualSenseGamepad {
            button = dualSense.touchpadButton
            primary = dualSense.touchpadPrimary
            secondary = dualSense.touchpadSecondary
        } else if let dualShock = gamepad as? GCDualShockGamepad {
            button = dualShock.touchpadButton
            primary = dualShock.touchpadPrimary
            secondary = dualShock.touchpadSecondary
        } else {
            return nil
        }

        let primaryPoint = touchPoint(from: primary)
        let secondaryPoint = touchPoint(from: secondary)
        let pressed = button?.isPressed == true
        guard primaryPoint != nil || secondaryPoint != nil || pressed else { return nil }

        return GamepadTouchpadState(
            primary: primaryPoint,
            secondary: secondaryPoint,
            buttonPressed: pressed
        )
    }

    /// GameController reports each touchpad finger as a normalized direction pad in
    /// -1...1 with (0, 0) used for "no contact". Convert to top-left-origin 0...1
    /// surface coordinates.
    private static func touchPoint(from dpad: GCControllerDirectionPad?) -> GamepadTouchPoint? {
        guard let dpad else { return nil }
        let x = dpad.xAxis.value
        let y = dpad.yAxis.value
        guard x != 0 || y != 0 else { return nil }

        return GamepadTouchPoint(
            x: min(1, max(0, (1 + x) * 0.5)),
            y: min(1, max(0, 1 - (1 + y) * 0.5))
        )
    }

    private static func motionState(for motion: GCMotion?) -> GamepadMotionState? {
        guard let motion, motion.sensorsActive else { return nil }
        let rotationRate = motion.rotationRate
        let acceleration = motion.acceleration
        return GamepadMotionState(
            rotationRate: SIMD3(
                Float(rotationRate.x),
                Float(rotationRate.y),
                Float(rotationRate.z)
            ),
            acceleration: SIMD3(
                Float(acceleration.x),
                Float(acceleration.y),
                Float(acceleration.z)
            )
        )
    }
}