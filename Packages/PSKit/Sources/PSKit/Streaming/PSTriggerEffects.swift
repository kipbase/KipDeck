import Foundation

/// A single DualSense trigger effect as sent by the PS5.
///
/// `mode` is the DualSense raw trigger-effect mode byte and `parameters` are
/// the 10 parameter bytes that follow it in the HID trigger-effect report.
/// Keeping the raw bytes in PSKit lets the app translate them to Apple's
/// GameController adaptive-trigger API without adding a C dependency.
public struct PSTriggerEffect: Sendable, Equatable {
    public let mode: UInt8
    public let parameters: [UInt8]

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
    public static let off = PSTriggerEffect(mode: 0x05, parameters: Array(repeating: 0, count: 10))
}

/// Left and right adaptive-trigger effects delivered together by the PS5.
public struct PSTriggerEffects: Sendable, Equatable {
    public let left: PSTriggerEffect
    public let right: PSTriggerEffect

    public init(left: PSTriggerEffect, right: PSTriggerEffect) {
        self.left = left
        self.right = right
    }

    /// Parses a Takion DATA payload with data type 11 (TRIGGER_EFFECTS).
    ///
    /// Layout (Chiaki `stream_connection_takion_data_trigger_effects`):
    /// byte 1 = left mode, byte 2 = right mode, bytes 5..<15 = left
    /// parameters, bytes 15..<25 = right parameters.
    public init?(payload: Data) {
        guard payload.count >= 25 else { return nil }
        let bytes = [UInt8](payload)
        left = PSTriggerEffect(mode: bytes[1], parameters: Array(bytes[5..<15]))
        right = PSTriggerEffect(mode: bytes[2], parameters: Array(bytes[15..<25]))
    }

    /// Sends the DualSense "off" effect to both triggers.
    public static let off = PSTriggerEffects(left: .off, right: .off)
}