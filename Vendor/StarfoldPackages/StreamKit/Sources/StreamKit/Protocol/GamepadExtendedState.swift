//
//  GamepadExtendedState.swift
//  StreamKit
//

import Foundation

/// A normalized touchpad contact in top-left-origin surface coordinates (0...1).
public struct GamepadTouchPoint: Equatable, Sendable {
    public var x: Float
    public var y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

/// Touchpad surface state reported by controllers such as DualSense and DualShock 4.
public struct GamepadTouchpadState: Equatable, Sendable {
    public var primary: GamepadTouchPoint?
    public var secondary: GamepadTouchPoint?
    public var buttonPressed: Bool

    public init(
        primary: GamepadTouchPoint? = nil,
        secondary: GamepadTouchPoint? = nil,
        buttonPressed: Bool = false
    ) {
        self.primary = primary
        self.secondary = secondary
        self.buttonPressed = buttonPressed
    }
}

/// Motion sensor sample in Apple's GameController reference frame.
/// Rotation rate is in radians per second; acceleration is in multiples of G.
public struct GamepadMotionState: Equatable, Sendable {
    public var rotationRate: SIMD3<Float>
    public var acceleration: SIMD3<Float>

    public init(rotationRate: SIMD3<Float>, acceleration: SIMD3<Float>) {
        self.rotationRate = rotationRate
        self.acceleration = acceleration
    }
}