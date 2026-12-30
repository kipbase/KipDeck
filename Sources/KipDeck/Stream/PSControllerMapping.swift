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
        if touchpad?.buttonPressed == true { buttons.insert(.touchpad) }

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
            rightTrigger: rightTrigger,
            primaryTouch: touchpad?.primary.map(Self.psTouchPoint),
            secondaryTouch: touchpad?.secondary.map(Self.psTouchPoint),
            motion: Self.psMotion(motion)
        )
    }

    /// DualSense touchpad surface is 1919 x 1079; GamepadState carries 0...1
    /// coordinates with a top-left origin.
    private static func psTouchPoint(_ point: GamepadTouchPoint) -> PSTouchPoint {
        let x = min(1, max(0, point.x.isFinite ? point.x : 0))
        let y = min(1, max(0, point.y.isFinite ? point.y : 0))
        return PSTouchPoint(
            x: UInt16((x * 1_919).rounded()),
            y: UInt16((y * 1_079).rounded())
        )
    }

    /// GameController's motion frame differs from the PS5 controller frame.
    /// Convert axes the same way SDL does on macOS before sending to the console.
    private static func psMotion(_ motion: GamepadMotionState?) -> PSMotionState {
        guard let motion else { return .neutral }
        func finite(_ value: Float) -> Float {
            value.isFinite ? value : 0
        }
        return PSMotionState(
            gyroX: finite(motion.rotationRate.x),
            gyroY: finite(motion.rotationRate.z),
            gyroZ: -finite(motion.rotationRate.y),
            accelX: -finite(motion.acceleration.x),
            accelY: -finite(motion.acceleration.y),
            accelZ: -finite(motion.acceleration.z)
        )
    }
}
