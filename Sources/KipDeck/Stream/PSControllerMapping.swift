import PSKit
import StreamKit

extension GamepadState {
    /// Maps a platform-neutral gamepad snapshot into the PS controller model.
    func psControllerState() -> PSControllerState {
        var buttons: PSControllerButtons = []

        if isPressed(.dpadUp) { buttons.insert(.up) }
        if isPressed(.dpadDown) { buttons.insert(.down) }
        if isPressed(.dpadLeft) { buttons.insert(.left) }
        if isPressed(.dpadRight) { buttons.insert(.right) }
        if isPressed(.a) { buttons.insert(.cross) }
        if isPressed(.b) { buttons.insert(.circle) }
        if isPressed(.x) { buttons.insert(.square) }
        if isPressed(.y) { buttons.insert(.triangle) }
        if isPressed(.leftShoulder) { buttons.insert(.l1) }
        if isPressed(.rightShoulder) { buttons.insert(.r1) }
        if isPressed(.leftThumb) { buttons.insert(.l3) }
        if isPressed(.rightThumb) { buttons.insert(.r3) }
        if isPressed(.menu) { buttons.insert(.options) }
        if isPressed(.view) { buttons.insert(.share) }
        if isPressed(.nexus) { buttons.insert(.ps) }

        let leftTrigger = max(0, min(1, leftTriggerValue))
        let rightTrigger = max(0, min(1, rightTriggerValue))
        if leftTrigger > 0.05 { buttons.insert(.l2) }
        if rightTrigger > 0.05 { buttons.insert(.r2) }

        let left = leftStickValue
        let right = rightStickValue

        return PSControllerState(
            buttons: buttons,
            leftStickX: left.x,
            // Apple's gamepad Y axis is positive up, PlayStation expects positive down.
            leftStickY: -left.y,
            rightStickX: right.x,
            rightStickY: -right.y,
            leftTrigger: leftTrigger,
            rightTrigger: rightTrigger
        )
    }
}
